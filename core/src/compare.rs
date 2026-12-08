//! Inputs, results and the `compare` entry point.

use crate::{CompareConfig, Mask, Metrics, Pairing};

/// One detected object.
#[derive(Debug, Clone, PartialEq)]
pub struct Instance {
    /// vision_interfaces `instance_id` (unique within one `SegmentationResult`).
    pub id: u32,
    pub confidence: f32,
    pub mask: Mask,
}

/// One side's detections. `label` = prompt_name ("A"/"B") today; later it
/// could be an image/frame label for the "same object in two images" case.
#[derive(Debug, Clone, PartialEq)]
pub struct MaskSet {
    pub label: String,
    pub instances: Vec<Instance>,
}

/// Which side an error refers to.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Side {
    A,
    B,
    Both,
}

/// Image point in pixels: x = column, y = row (y grows downward).
#[derive(Debug, Clone, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

/// Centroid comparison. Absolute centroids are kept for the visualizer
/// (visualizer#1 draws both centroids and the line between them).
#[derive(Debug, Clone, PartialEq)]
pub struct CentroidDelta {
    pub a: Point,
    pub b: Point,
    /// [暫定] `b.x - a.x`.
    pub dx: f64,
    /// [暫定] `b.y - a.y`; > 0 means B is below A.
    pub dy: f64,
    /// `hypot(dx, dy)`.
    pub distance: f64,
}

/// Result for one (A object, B object) pair. `None` = metric not selected.
#[derive(Debug, Clone, PartialEq)]
pub struct Comparison {
    pub a_id: u32,
    pub b_id: u32,
    pub centroid: Option<CentroidDelta>,
    pub boundary_distance: Option<f64>,
    pub non_overlap_pixels: Option<u64>,
}

/// Why a comparison failed (the ROS layer reports FAILED).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CompareError {
    /// No object (after dropping 0-pixel instances) on `side`.
    NoObjects { side: Side },
    /// A and B masks differ in `(width, height)`.
    SizeMismatch { a: (u32, u32), b: (u32, u32) },
    /// All `Metrics` flags are false.
    NoMetricSelected,
}

/// Compare the objects of `a` and `b` as configured by `cfg`.
///
/// Returns one `Comparison` per pair chosen by `cfg.pairing`.
pub fn compare(
    a: &MaskSet,
    b: &MaskSet,
    cfg: &CompareConfig,
) -> Result<Vec<Comparison>, CompareError> {
    // Check order (contract): NoMetricSelected -> NoObjects -> SizeMismatch.
    if !cfg.metrics.any() {
        return Err(CompareError::NoMetricSelected);
    }
    if cfg.pairing != Pairing::AllPairs {
        todo!("BestConfidence: driven by a later test")
    }
    let mut out = Vec::new();
    for ia in &a.instances {
        for ib in &b.instances {
            out.push(compare_pair(ia, ib, &cfg.metrics));
        }
    }
    Ok(out)
}

fn compare_pair(a: &Instance, b: &Instance, metrics: &Metrics) -> Comparison {
    if metrics.boundary {
        todo!("boundary: driven by a later test")
    }
    Comparison {
        a_id: a.id,
        b_id: b.id,
        centroid: metrics.centroid.then(|| centroid_delta(&a.mask, &b.mask)),
        boundary_distance: None,
        non_overlap_pixels: metrics.non_overlap.then(|| a.mask.non_overlap(&b.mask)),
    }
}

/// Needs no common mask size, so it also works across two images.
/// [暫定] sign: dx = cx(B) - cx(A), dy = cy(B) - cy(A).
fn centroid_delta(a: &Mask, b: &Mask) -> CentroidDelta {
    let (pa, pb) = (a.centroid(), b.centroid());
    let (dx, dy) = (pb.x - pa.x, pb.y - pa.y);
    CentroidDelta {
        a: pa,
        b: pb,
        dx,
        dy,
        distance: dx.hypot(dy),
    }
}
