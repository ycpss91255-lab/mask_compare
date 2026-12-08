//! Error reported when a comparison cannot be made (the ROS layer reports FAILED).

use std::fmt;

/// Which side an error refers to.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Side {
    A,
    B,
    Both,
}

/// Why a comparison failed (the ROS layer reports FAILED).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CompareError {
    /// No object (after dropping 0-pixel instances) on `side`.
    /// `labels` = `MaskSet.label` of the empty side(s), A before B.
    NoObjects { side: Side, labels: Vec<String> },
    /// An A and a B object differ in `(width, height)`; only checked when
    /// `non_overlap` is selected.
    SizeMismatch { a: (u32, u32), b: (u32, u32) },
    /// All `Metrics` flags are false.
    NoMetricSelected,
}

impl fmt::Display for CompareError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            CompareError::NoObjects { side, labels } => {
                let side = match side {
                    Side::A => "side A",
                    Side::B => "side B",
                    Side::Both => "both sides",
                };
                let labels: Vec<String> = labels.iter().map(|l| format!("{l:?}")).collect();
                write!(f, "no object on {side} (label {})", labels.join(", "))
            }
            CompareError::SizeMismatch { a, b } => write!(
                f,
                "mask size mismatch: A is {}x{}, B is {}x{} (width x height)",
                a.0, a.1, b.0, b.1
            ),
            CompareError::NoMetricSelected => write!(f, "no metric selected"),
        }
    }
}

impl std::error::Error for CompareError {}
