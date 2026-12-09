//! Node `mask_compare`: subscribes `~/input/target` and `~/input/reference`
//! (vision_interfaces/msg/SegmentationResult), publishes `~/output/result`
//! (vision_interfaces/msg/MaskComparisonArray). Topic names, each port's
//! QoS, `metrics.*` and `pairing` are mandatory parameters: their values
//! come from config/mask_compare.param.yaml (or a later layer), never from
//! code.
//!
//! Comparing the inputs comes in later cycles; for now the node only holds
//! its endpoints.

use std::process::ExitCode;
use std::sync::Arc;

use mask_compare_core::{CompareConfig, Metrics, Pairing};
use mask_compare_ros::rclrs::*;
use ros_env::vision_interfaces::msg::{MaskComparisonArray, SegmentationResult};

const NODE_NAME: &str = "mask_compare";
const METRIC_PARAMS: [&str; 3] = [
    "metrics.centroid",
    "metrics.boundary",
    "metrics.non_overlap",
];
const PAIRING_PARAM: &str = "pairing";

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
    let target = mask_compare_ros::topics::input(&node, "target")?;
    let reference = mask_compare_ros::topics::input(&node, "reference")?;
    let result = mask_compare_ros::topics::output(&node, "result")?;
    let target_qos = mask_compare_ros::qos::input(&node, "target")?;
    let reference_qos = mask_compare_ros::qos::input(&node, "reference")?;
    let result_qos = mask_compare_ros::qos::output(&node, "result")?;
    let (_config, _config_params) = compare_config(&node)?;

    let _publisher =
        node.create_publisher::<MaskComparisonArray>(result.as_str().qos(result_qos.profile()))?;
    let _target_sub = node.create_subscription(
        target.as_str().qos(target_qos.profile()),
        |_msg: SegmentationResult| {},
    )?;
    let _reference_sub = node.create_subscription(
        reference.as_str().qos(reference_qos.profile()),
        |_msg: SegmentationResult| {},
    )?;

    // SIGINT / SIGTERM halt the spin, so the ready file is deleted below.
    mask_compare_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}

/// The declared comparison parameters; kept alive with the node.
struct ConfigParams {
    _metrics: Vec<MandatoryParameter<bool>>,
    _pairing: MandatoryParameter<Arc<str>>,
}

/// Comparison settings from `metrics.*` and `pairing`; every error names
/// the parameter. All metrics off is an error.
fn compare_config(node: &Node) -> Result<(CompareConfig, ConfigParams), String> {
    let mut metrics = Vec::with_capacity(METRIC_PARAMS.len());
    for name in METRIC_PARAMS {
        let param = node
            .declare_parameter::<bool>(name)
            .mandatory()
            .map_err(|e| format!("parameter '{name}': {e}"))?;
        metrics.push(param);
    }
    let selected = Metrics {
        centroid: metrics[0].get(),
        boundary: metrics[1].get(),
        non_overlap: metrics[2].get(),
    };
    if !(selected.centroid || selected.boundary || selected.non_overlap) {
        return Err(format!(
            "no metric selected: at least one of {} must be true",
            METRIC_PARAMS.join(", ")
        ));
    }
    let pairing_param = node
        .declare_parameter::<Arc<str>>(PAIRING_PARAM)
        .mandatory()
        .map_err(|e| format!("parameter '{PAIRING_PARAM}': {e}"))?;
    let pairing = match &*pairing_param.get() {
        "all_pairs" => Pairing::AllPairs,
        "best_confidence" => Pairing::BestConfidence,
        v => {
            return Err(format!(
                "parameter '{PAIRING_PARAM}': invalid value '{v}' (expected all_pairs | best_confidence)"
            ))
        }
    };
    let config = CompareConfig {
        metrics: selected,
        pairing,
    };
    let params = ConfigParams {
        _metrics: metrics,
        _pairing: pairing_param,
    };
    Ok((config, params))
}
