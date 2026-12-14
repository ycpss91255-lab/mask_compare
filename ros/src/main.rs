use std::num::NonZeroUsize;
use std::process::ExitCode;
use std::sync::{Arc, Mutex, MutexGuard};

use log::{error, warn};
use mask_compare_core::CompareConfig;
use mask_compare_ros::config::{METRIC_PARAMS, PAIRING_PARAM};
use mask_compare_ros::convert::{InputPort, Skipped};
use mask_compare_ros::handle::{handle, skipped_detail, Outcome};
use mask_compare_ros::pairing::{PairEvent, Pairer, Push};
use mask_compare_ros::rclrs::*;
use pipeline_scheduler_step::params::PARAM_INPUT_BUFFER;
use pipeline_scheduler_step::ros::{ContinuousStart, OutputPort, StepNode, StepRequest};
use ros_env::vision_interfaces::msg::{MaskComparisonArray, SegmentationResult};

const NODE_NAME: &str = "mask_compare";
const TARGET: &str = "target";
const REFERENCE: &str = "reference";
const RESULT: &str = "result";

type Output = Arc<OutputPort<MaskComparisonArray>>;
type SharedPairer = Arc<Mutex<Pairer<SegmentationResult>>>;

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("{NODE_NAME}: {e}");
            ExitCode::FAILURE
        }
    }
}

fn run() -> Result<(), Box<dyn std::error::Error>> {
    let context = Context::default_from_env()?;
    let mut executor = context.create_basic_executor();
    let node = executor.create_node(
        NODE_NAME.arguments(mask_compare_ros::params::cli_param_args(std::env::args())),
    )?;
    mask_compare_ros::logging::install(&node)?;
    let mut readiness = mask_compare_ros::ready::Readiness::begin(&node)?;

    let target = mask_compare_ros::topics::input(&node, TARGET)?;
    let reference = mask_compare_ros::topics::input(&node, REFERENCE)?;
    let result = mask_compare_ros::topics::output(&node, RESULT)?;
    let target_qos = mask_compare_ros::qos::input(&node, TARGET)?;
    let reference_qos = mask_compare_ros::qos::input(&node, REFERENCE)?;
    let result_qos = mask_compare_ros::qos::output(&node, RESULT)?;
    let (config, _config_params) = compare_config(&node)?;
    let config = Arc::new(config);

    let step = StepNode::new(&node)?;
    let capacity = NonZeroUsize::new(step.input_buffer())
        .ok_or_else(|| format!("parameter '{PARAM_INPUT_BUFFER}': not an integer >= 1"))?;
    let pairer: SharedPairer = Arc::new(Mutex::new(Pairer::new(capacity)));

    let output: Output = Arc::new(step.output::<MaskComparisonArray>(
        RESULT,
        result.as_str(),
        result_qos.profile(),
    )?);
    for (side, port, topic, qos) in [
        (InputPort::Target, TARGET, &target, &target_qos),
        (InputPort::Reference, REFERENCE, &reference, &reference_qos),
    ] {
        let (pairer, output, config) = (pairer.clone(), output.clone(), config.clone());
        step.paired_input::<SegmentationResult, _, _>(
            port,
            topic.as_str(),
            qos.profile(),
            |msg: &SegmentationResult| msg.header.request_id.clone(),
            move |msg: SegmentationResult| continuous_input(side, msg, &pairer, &output, &config),
        )?;
    }

    {
        let (output, config) = (output.clone(), config.clone());
        step.on_command(move |req: StepRequest| once(req, &output, &config));
    }
    {
        let (on_start, on_stop) = (pairer.clone(), pairer.clone());
        step.on_continuous(
            move |_run: ContinuousStart| lock(&on_start).start(),
            move |_request_id: &str| lock(&on_stop).stop(),
        );
    }

    mask_compare_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}

fn once(req: StepRequest, output: &Output, config: &CompareConfig) {
    let (target, reference) = match (
        req.input::<SegmentationResult>(TARGET),
        req.input::<SegmentationResult>(REFERENCE),
    ) {
        (Some(target), Some(reference)) => (target, reference),
        (None, Some(_)) => {
            req.failed(&format!("input '{TARGET}' missing"));
            return;
        }
        (Some(_), None) => {
            req.failed(&format!("input '{REFERENCE}' missing"));
            return;
        }
        (None, None) => {
            req.failed(&format!("inputs '{TARGET}' and '{REFERENCE}' missing"));
            return;
        }
    };
    match handle(&target, &reference, config) {
        Outcome::Publish { msg, skipped } => {
            warn_skipped(&skipped);
            if let Err(e) = output.publish(msg) {
                req.failed(&format!("output '{RESULT}': publish failed: {e}"));
            } else if skipped.is_empty() {
                req.done();
            } else {
                req.done_with(&skipped_detail(&skipped));
            }
        }
        Outcome::Failed { detail, skipped } => {
            warn_skipped(&skipped);
            req.failed(&detail);
        }
    }
}

fn continuous_input(
    side: InputPort,
    msg: SegmentationResult,
    pairer: &SharedPairer,
    output: &Output,
    config: &CompareConfig,
) {
    let request_id = msg.header.request_id.clone();
    let push = lock(pairer).push(side, &request_id, msg);
    let (target, reference, events) = match push {
        Push::Ignored => return,
        Push::Waiting { events } => {
            warn_events(&events);
            return;
        }
        Push::Ready {
            target,
            reference,
            events,
            ..
        } => (target, reference, events),
    };
    warn_events(&events);
    match handle(&target, &reference, config) {
        Outcome::Publish { msg, skipped } => {
            warn_skipped(&skipped);
            if let Err(e) = output.publish(msg) {
                warn!("request {request_id}: output '{RESULT}': publish failed: {e}");
            }
        }
        Outcome::Failed { detail, skipped } => {
            warn_skipped(&skipped);
            error!("request {request_id}: not published: {detail}");
        }
    }
}

fn warn_events(events: &[PairEvent]) {
    for e in events {
        match e {
            PairEvent::Replaced { side, request_id } => warn!(
                "input {side}: request {request_id} again, the newer input replaces the older"
            ),
            PairEvent::Evicted { side, request_id } => {
                warn!("input {side}: buffer full, dropped the oldest request {request_id}")
            }
        }
    }
}

fn warn_skipped(skipped: &[Skipped]) {
    for s in skipped {
        warn!("skipped {s}");
    }
}

fn lock(pairer: &SharedPairer) -> MutexGuard<'_, Pairer<SegmentationResult>> {
    pairer.lock().unwrap_or_else(|e| e.into_inner())
}

struct ConfigParams {
    _metrics: Vec<MandatoryParameter<bool>>,
    _pairing: MandatoryParameter<Arc<str>>,
}

fn compare_config(node: &Node) -> Result<(CompareConfig, ConfigParams), String> {
    let mut metrics = Vec::with_capacity(METRIC_PARAMS.len());
    for name in METRIC_PARAMS {
        let param = node
            .declare_parameter::<bool>(name)
            .mandatory()
            .map_err(|e| format!("parameter '{name}': {e}"))?;
        metrics.push(param);
    }
    let pairing = node
        .declare_parameter::<Arc<str>>(PAIRING_PARAM)
        .mandatory()
        .map_err(|e| format!("parameter '{PAIRING_PARAM}': {e}"))?;
    let config = mask_compare_ros::config::compare_config(
        metrics[0].get(),
        metrics[1].get(),
        metrics[2].get(),
        &pairing.get(),
    )?;
    let params = ConfigParams {
        _metrics: metrics,
        _pairing: pairing,
    };
    Ok((config, params))
}
