use std::fmt;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Side {
    A,
    B,
    Both,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CompareError {
    NoObjects { side: Side, labels: Vec<String> },
    SizeMismatch { a: (u32, u32), b: (u32, u32) },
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
