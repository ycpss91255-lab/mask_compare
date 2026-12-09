//! ROS 2 adapter around `mask_compare_core`, built on rclrs. Needs a sourced ROS
//! environment (ROS_DISTRO, AMENT_PREFIX_PATH) to build.

pub use mask_compare_core;
pub use rclrs;

pub mod config;
pub mod convert;
pub mod handle;
pub mod logging;
pub mod pairing;
pub mod params;
pub mod qos;
pub mod ready;
pub mod shutdown;
pub mod topics;
