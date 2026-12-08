//! Behaviour selection (D38). No `Default` anywhere: defaults live only in
//! `config/<node>.param.yaml` (D46, D50); the documented default (README) is
//! all metrics on, pairing = `AllPairs`.

/// Which measurements to compute; an unselected one is `None` in the output.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Metrics {
    /// Centroid delta (`Comparison::centroid`).
    pub centroid: bool,
    /// Boundary Hausdorff and gap (`Comparison::boundary`).
    pub boundary: bool,
    /// Non-overlap pixel count (`Comparison::non_overlap_pixels`).
    pub non_overlap: bool,
}

impl Metrics {
    /// At least one metric selected; all off is `CompareError::NoMetricSelected`.
    pub(crate) fn any(&self) -> bool {
        self.centroid || self.boundary || self.non_overlap
    }
}

/// How objects are paired when a side has more than one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Pairing {
    /// One comparison: the highest-confidence object on each side.
    BestConfidence,
    /// Every A object x every B object; A in input order, B inner, in input order.
    AllPairs,
}

/// Comparison settings. No `Default` (D50).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CompareConfig {
    pub metrics: Metrics,
    pub pairing: Pairing,
}
