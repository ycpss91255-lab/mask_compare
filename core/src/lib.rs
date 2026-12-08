//! mask_compare core: 2D pixel comparison of two segmentation masks.
//! Pure Rust, no dependencies, no ROS (D9).
//!
//! Conventions: x = column, y = row, origin top-left, pixel center at the
//! integer index, y grows downward.

mod compare;
mod config;
mod mask;

pub use compare::{
    compare, CentroidDelta, CompareError, Comparison, Instance, MaskSet, Point, Side,
};
pub use config::{CompareConfig, Metrics, Pairing};
pub use mask::{Mask, MaskError};
