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
    NoObjects { side: Side, labels: Vec<String> },
    /// A and B masks differ in `(width, height)`.
    SizeMismatch { a: (u32, u32), b: (u32, u32) },
    /// All `Metrics` flags are false.
    NoMetricSelected,
}

impl std::fmt::Display for CompareError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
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
    let objs_a: Vec<&Instance> = objects(a);
    let objs_b: Vec<&Instance> = objects(b);
    match (objs_a.is_empty(), objs_b.is_empty()) {
        (true, true) => return Err(no_objects(Side::Both, &[a, b])),
        (true, false) => return Err(no_objects(Side::A, &[a])),
        (false, true) => return Err(no_objects(Side::B, &[b])),
        (false, false) => {}
    }
    if cfg.metrics.non_overlap {
        for ia in &objs_a {
            for ib in &objs_b {
                if ia.mask.size() != ib.mask.size() {
                    return Err(CompareError::SizeMismatch {
                        a: ia.mask.size(),
                        b: ib.mask.size(),
                    });
                }
            }
        }
    }
    let out = match cfg.pairing {
        Pairing::AllPairs => objs_a
            .iter()
            .flat_map(|ia| objs_b.iter().map(|ib| compare_pair(ia, ib, &cfg.metrics)))
            .collect(),
        Pairing::BestConfidence => vec![compare_pair(
            best_confidence(&objs_a),
            best_confidence(&objs_b),
            &cfg.metrics,
        )],
    };
    Ok(out)
}

/// Instances with at least one foreground pixel (0-pixel instances are not objects).
fn objects(set: &MaskSet) -> Vec<&Instance> {
    set.instances
        .iter()
        .filter(|i| i.mask.pixel_count() > 0)
        .collect()
}

fn no_objects(side: Side, sets: &[&MaskSet]) -> CompareError {
    CompareError::NoObjects {
        side,
        labels: sets.iter().map(|s| s.label.clone()).collect(),
    }
}

/// Highest confidence; NaN ranks lowest; ties -> first in input order.
/// `objs` must be non-empty.
fn best_confidence<'a>(objs: &[&'a Instance]) -> &'a Instance {
    let mut best = objs[0];
    for &i in &objs[1..] {
        let better = if best.confidence.is_nan() {
            !i.confidence.is_nan()
        } else {
            i.confidence > best.confidence
        };
        if better {
            best = i;
        }
    }
    best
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
