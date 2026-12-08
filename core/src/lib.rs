//! mask_compare core: 2D pixel comparison of two segmentation masks.
//! Pure Rust, no dependencies, no ROS (D9).
//!
//! Conventions: x = column, y = row, origin top-left, pixel center at the
//! integer index, y grows downward.

mod boundary;
mod compare;
mod config;
mod error;
mod mask;

pub use compare::{compare, BoundaryDistance, CentroidDelta, Comparison, Instance, MaskSet, Point};
pub use config::{CompareConfig, Metrics, Pairing};
pub use error::{CompareError, Side};
pub use mask::{Mask, MaskError};
