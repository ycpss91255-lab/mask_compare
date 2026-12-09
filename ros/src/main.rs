//! Node `mask_compare`: compares the target (A) and reference (B)
//! SegmentationResult of each request and publishes one
//! MaskComparisonArray per request on `~/output/result`. Inputs
//! `~/input/target` and `~/input/reference`. Topic names, each port's QoS,
//! `metrics.*`, `pairing` and `scheduler.*` are mandatory parameters: their
//! values come from config/mask_compare.param.yaml (or a later layer),
//! never from code.
//!
//! The node runs under the pipeline scheduler through
//! pipeline_scheduler_step ([`StepNode`], which reads `scheduler.*`):
//! - ONCE: the package pairs target and reference by `header.request_id`
//!   and calls the handler; the node compares (mask_compare_ros::handle),
//!   publishes and reports DONE, DONE with the skipped instances, or
//!   FAILED (nothing published).
//! - CONTINUOUS: the package does not pair; the node pairs by request_id
//!   itself (mask_compare_ros::pairing) between start and stop, compares
//!   and publishes every pair; failures are only logged.
//!
//! Skipped instances, replaced inputs and dropped request_ids are logged as
//! warnings.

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
    // `-p` beats both param files (repo < deployment < -p).
    let node = executor.create_node(
        NODE_NAME.arguments(mask_compare_ros::params::cli_param_args(std::env::args())),
    )?;
    // The core's `log` records go to this node's ROS logger (rosout).
    mask_compare_ros::logging::install(&node)?;
    // An old ready file goes now; a new one only once initialisation is done.
    let mut readiness = mask_compare_ros::ready::Readiness::begin(&node)?;

    // Every handle stays alive until spin returns: rclrs undeclares a
    // parameter when its handle is dropped.
    let target = mask_compare_ros::topics::input(&node, TARGET)?;
    let reference = mask_compare_ros::topics::input(&node, REFERENCE)?;
    let result = mask_compare_ros::topics::output(&node, RESULT)?;
    let target_qos = mask_compare_ros::qos::input(&node, TARGET)?;
    let reference_qos = mask_compare_ros::qos::input(&node, REFERENCE)?;
    let result_qos = mask_compare_ros::qos::output(&node, RESULT)?;
    let (config, _config_params) = compare_config(&node)?;
    let config = Arc::new(config);

    // Declares and checks scheduler.*; subscribes the scheduler's
    // step_command / wiring and publishes its step_status.
    let step = StepNode::new(&node)?;
    // The CONTINUOUS pairer keeps as many request_ids per port as the
    // package does in ONCE mode (scheduler.input_buffer, >= 1: checked by
    // StepNode::new, which declared it; read here without declaring again).
    // Interim: StepNode does not expose the value (a getter is requested
    // upstream), so it is read through use_undeclared_parameters(). Side
    // effect: that call turns on rclrs' allow_undeclared for this node, so
    // it then also accepts parameters it never declared (e.g. a
    // `ros2 param set` of an unknown name). Replace it with the getter once
    // pipeline_scheduler_step has one.
    let capacity = node
        .use_undeclared_parameters()
        .get::<i64>(PARAM_INPUT_BUFFER)
        .and_then(|v| usize::try_from(v).ok())
        .and_then(NonZeroUsize::new)
        .ok_or_else(|| format!("parameter '{PARAM_INPUT_BUFFER}': not an integer >= 1"))?;
    let pairer: SharedPairer = Arc::new(Mutex::new(Pairer::new(capacity)));

    // Data ports through the package, so Wiring announcements can move them.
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
            // Every input, ONCE or not; only a running CONTINUOUS keeps it.
            move |msg: SegmentationResult| {
                continuous_input(side.clone(), msg, &pairer, &output, &config)
            },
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

    // SIGINT / SIGTERM halt the spin, so the ready file is deleted below.
    mask_compare_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}

/// ONCE: the package calls this once both inputs of the request are here.
fn once(req: StepRequest, output: &Output, config: &CompareConfig) {
    let (Some(target), Some(reference)) = (
        req.input::<SegmentationResult>(TARGET),
        req.input::<SegmentationResult>(REFERENCE),
    ) else {
        req.failed("input 'target' or 'reference' missing although paired");
        return;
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

/// CONTINUOUS: pair by request_id, compare and publish; failures are only
/// logged (no status report).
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

/// The pairer, also after a panic in another holder (its state stays usable).
fn lock(pairer: &SharedPairer) -> MutexGuard<'_, Pairer<SegmentationResult>> {
    pairer.lock().unwrap_or_else(|e| e.into_inner())
}

/// The declared comparison parameters; kept alive with the node.
struct ConfigParams {
    _metrics: Vec<MandatoryParameter<bool>>,
    _pairing: MandatoryParameter<Arc<str>>,
}

/// Declares `metrics.*` and `pairing` (mandatory) and builds the comparison
/// settings from their values (mask_compare_ros::config); every error names
/// the parameter.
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
