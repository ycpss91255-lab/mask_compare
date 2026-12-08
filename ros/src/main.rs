//! Node `mask_compare`: subscribes `~/input/target` and `~/input/reference`
//! (vision_interfaces/msg/SegmentationResult), publishes `~/output/result`
//! (vision_interfaces/msg/MaskComparisonArray). Topic names and each port's
//! QoS are mandatory parameters: their values come from
//! config/mask_compare.param.yaml (or a later layer), never from code.
//!
//! Comparing the inputs comes in later cycles; for now the node only holds
//! its endpoints.

use std::process::ExitCode;

use mask_compare_ros::rclrs::*;
use ros_env::vision_interfaces::msg::{MaskComparisonArray, SegmentationResult};

const NODE_NAME: &str = "mask_compare";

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
