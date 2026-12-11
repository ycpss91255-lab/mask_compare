mod boundary;
mod compare;
mod config;
mod error;
mod mask;

pub use compare::{compare, BoundaryDistance, CentroidDelta, Comparison, Instance, MaskSet, Point};
pub use config::{CompareConfig, Metrics, Pairing};
pub use error::{CompareError, Side};
pub use mask::{Mask, MaskError};
