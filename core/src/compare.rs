use crate::boundary::boundary_distance;
use crate::{CompareConfig, CompareError, Mask, Metrics, Pairing, Side};

#[derive(Debug, Clone, PartialEq)]
pub struct Instance {
    pub id: u32,
    pub confidence: f32,
    pub mask: Mask,
}

#[derive(Debug, Clone, PartialEq)]
pub struct MaskSet {
    pub label: String,
    pub instances: Vec<Instance>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct CentroidDelta {
    pub a: Point,
    pub b: Point,
    pub dx: f64,
    pub dy: f64,
    pub distance: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct BoundaryDistance {
    pub hausdorff: f64,
    pub gap: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Comparison {
    pub a_id: u32,
    pub b_id: u32,
    pub centroid: Option<CentroidDelta>,
    pub boundary: Option<BoundaryDistance>,
    pub non_overlap_pixels: Option<u64>,
    pub overlap_pixels: Option<u64>,
    pub a_pixels: u64,
    pub b_pixels: u64,
}

pub fn compare(
    a: &MaskSet,
    b: &MaskSet,
    cfg: &CompareConfig,
) -> Result<Vec<Comparison>, CompareError> {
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
