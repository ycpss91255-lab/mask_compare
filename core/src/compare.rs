//! Inputs, results and the `compare` entry point.

use crate::boundary::boundary_distance;
use crate::{CompareConfig, CompareError, Mask, Metrics, Pairing, Side};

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

/// Boundary comparison; both measures are computed together.
#[derive(Debug, Clone, PartialEq)]
pub struct BoundaryDistance {
    /// Symmetric Hausdorff distance (pixels) between the two boundary pixel
    /// sets; 0 iff the boundary sets are identical.
    pub hausdorff: f64,
    /// Min distance (pixels) between any A and any B foreground pixel: 0 iff
    /// the objects overlap (so also when nested), 1 when side by side.
    pub gap: f64,
}

/// Result for one (A object, B object) pair. `None` = metric not selected.
#[derive(Debug, Clone, PartialEq)]
pub struct Comparison {
    pub a_id: u32,
    pub b_id: u32,
    pub centroid: Option<CentroidDelta>,
    pub boundary: Option<BoundaryDistance>,
    pub non_overlap_pixels: Option<u64>,
    /// |A AND B|; `Some` iff the non_overlap metric is selected.
    pub overlap_pixels: Option<u64>,
    /// Foreground pixel count of the A object (always filled).
    pub a_pixels: u64,
    /// Foreground pixel count of the B object (always filled).
    pub b_pixels: u64,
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
    let objs_a = objects(a);
    let objs_b = objects(b);
    match (objs_a.is_empty(), objs_b.is_empty()) {
        (true, true) => return Err(no_objects(Side::Both, &[a, b])),
        (true, false) => return Err(no_objects(Side::A, &[a])),
        (false, true) => return Err(no_objects(Side::B, &[b])),
        (false, false) => {}
    }
    if cfg.metrics.non_overlap {
        check_sizes(&objs_a, &objs_b)?;
    }
    Ok(pairs(&objs_a, &objs_b, &cfg.pairing)
        .into_iter()
        .map(|(ia, ib)| compare_pair(ia, ib, &cfg.metrics))
        .collect())
}

/// The (A, B) object pairs to compare, in output order. Both slices are non-empty.
fn pairs<'a>(
    objs_a: &[&'a Instance],
    objs_b: &[&'a Instance],
    pairing: &Pairing,
) -> Vec<(&'a Instance, &'a Instance)> {
    match pairing {
        Pairing::AllPairs => objs_a
            .iter()
            .flat_map(|&ia| objs_b.iter().map(move |&ib| (ia, ib)))
            .collect(),
        Pairing::BestConfidence => vec![(best_confidence(objs_a), best_confidence(objs_b))],
    }
}

/// Pixel-wise metrics need equal sizes. Checks every A object against every B
/// object (not only the chosen pair), so the result does not depend on pairing.
fn check_sizes(objs_a: &[&Instance], objs_b: &[&Instance]) -> Result<(), CompareError> {
    for ia in objs_a {
        for ib in objs_b {
            let (sa, sb) = (ia.mask.size(), ib.mask.size());
            if sa != sb {
                return Err(CompareError::SizeMismatch { a: sa, b: sb });
            }
        }
    }
    Ok(())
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
    let (a_pixels, b_pixels) = (a.mask.pixel_count(), b.mask.pixel_count());
    // One pixel-wise pass; |A XOR B| = |A| + |B| - 2 |A AND B|.
    let overlap = metrics.non_overlap.then(|| a.mask.overlap(&b.mask));
    Comparison {
        a_id: a.id,
        b_id: b.id,
        centroid: metrics.centroid.then(|| centroid_delta(&a.mask, &b.mask)),
        boundary: metrics
            .boundary
            .then(|| boundary_distance(&a.mask, &b.mask)),
        non_overlap_pixels: overlap.map(|both| a_pixels + b_pixels - 2 * both),
        overlap_pixels: overlap,
        a_pixels,
        b_pixels,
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
