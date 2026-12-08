//! mask_compare core: pure Rust, no ROS (D9).

/// Binary mask, row-major, x = column, y = row, origin top-left.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Mask {
    width: u32,
    height: u32,
    data: Vec<bool>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MaskError {
    DataLength { expected: usize, actual: usize },
}

impl Mask {
    /// Any nonzero byte = foreground (vision_interfaces Instance.mask is mono8 0/255).
    pub fn from_mono8(width: u32, height: u32, data: &[u8]) -> Result<Mask, MaskError> {
        if data.len() != width as usize * height as usize {
            todo!("DataLength error path: driven by a later test")
        }
        Ok(Mask {
            width,
            height,
            data: data.iter().map(|&v| v != 0).collect(),
        })
    }

    pub fn width(&self) -> u32 {
        self.width
    }

    pub fn height(&self) -> u32 {
        self.height
    }

    /// Number of foreground pixels.
    pub fn pixel_count(&self) -> u64 {
        self.data.iter().filter(|&&v| v).count() as u64
    }

    fn centroid(&self) -> Point {
        let (mut sx, mut sy, mut n) = (0.0, 0.0, 0.0);
        for (i, _) in self.data.iter().enumerate().filter(|(_, &v)| v) {
            sx += (i % self.width as usize) as f64;
            sy += (i / self.width as usize) as f64;
            n += 1.0;
        }
        Point {
            x: sx / n,
            y: sy / n,
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Instance {
    pub id: u32,
    pub confidence: f32,
    pub mask: Mask,
}

/// One side's detections. `label` = prompt_name ("A"/"B") today.
#[derive(Debug, Clone, PartialEq)]
pub struct MaskSet {
    pub label: String,
    pub instances: Vec<Instance>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Side {
    A,
    B,
    Both,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Metrics {
    pub centroid: bool,
    pub boundary: bool,
    pub non_overlap: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Pairing {
    BestConfidence,
    AllPairs,
}

/// No `Default` (D50: defaults live only in config/<node>.param.yaml).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CompareConfig {
    pub metrics: Metrics,
    pub pairing: Pairing,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

/// Absolute centroids are kept for the visualizer.
#[derive(Debug, Clone, PartialEq)]
pub struct CentroidDelta {
    pub a: Point,
    pub b: Point,
    pub dx: f64,
    pub dy: f64,
    pub distance: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Comparison {
    pub a_id: u32,
    pub b_id: u32,
    pub centroid: Option<CentroidDelta>,
    pub boundary_distance: Option<f64>,
    pub non_overlap_pixels: Option<u64>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CompareError {
    NoObjects { side: Side },
    SizeMismatch { a: (u32, u32), b: (u32, u32) },
    NoMetricSelected,
}

pub fn compare(
    a: &MaskSet,
    b: &MaskSet,
    cfg: &CompareConfig,
) -> Result<Vec<Comparison>, CompareError> {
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
    if metrics.boundary || metrics.non_overlap {
        todo!("boundary / non_overlap: driven by later tests")
    }
    Comparison {
        a_id: a.id,
        b_id: b.id,
        centroid: metrics.centroid.then(|| centroid_delta(&a.mask, &b.mask)),
        boundary_distance: None,
        non_overlap_pixels: None,
    }
}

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
