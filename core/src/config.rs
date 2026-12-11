#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Metrics {
    pub centroid: bool,
    pub boundary: bool,
    pub non_overlap: bool,
}

impl Metrics {
    pub(crate) fn any(&self) -> bool {
        self.centroid || self.boundary || self.non_overlap
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Pairing {
    BestConfidence,
    AllPairs,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CompareConfig {
    pub metrics: Metrics,
    pub pairing: Pairing,
}
