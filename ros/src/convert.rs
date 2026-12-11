use std::fmt;

use mask_compare_core::{Comparison, Instance as CoreInstance, Mask, MaskSet};
use ros_env::geometry_msgs::msg::Point as PointMsg;
use ros_env::sensor_msgs::msg::Image;
use ros_env::vision_interfaces::msg::{MaskComparison, SegmentationResult};

const MONO8: &str = "mono8";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum InputPort {
    Target,
    Reference,
}

impl fmt::Display for InputPort {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            InputPort::Target => "target",
            InputPort::Reference => "reference",
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MaskConvertError {
    Encoding { encoding: String },
    Step { step: u32, width: u32 },
    DataLength { expected: u64, actual: u64 },
}

impl fmt::Display for MaskConvertError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            MaskConvertError::Encoding { encoding } if encoding.is_empty() => {
                write!(f, "encoding is empty, not {MONO8}")
            }
            MaskConvertError::Encoding { encoding } => {
                write!(f, "encoding {encoding} is not {MONO8}")
            }
            MaskConvertError::Step { step, width } => {
                write!(f, "step {step} is smaller than width {width}")
            }
            MaskConvertError::DataLength { expected, actual } => write!(
                f,
                "data has {actual} bytes, expected {expected} (step * height)"
            ),
        }
    }
}

impl std::error::Error for MaskConvertError {}

pub fn image_to_mask(image: &Image) -> Result<Mask, MaskConvertError> {
    if image.encoding != MONO8 {
        return Err(MaskConvertError::Encoding {
            encoding: image.encoding.clone(),
        });
    }
    let (width, height, step) = (image.width, image.height, image.step);
    if step < width {
        return Err(MaskConvertError::Step { step, width });
    }
    let expected = u64::from(step) * u64::from(height);
    let actual = image.data.len() as u64;
    if actual != expected {
        return Err(MaskConvertError::DataLength { expected, actual });
    }
    let (step, width) = (step as usize, width as usize);
    let pixels: Vec<u8> = if step == width {
        image.data.clone()
    } else {
        image
            .data
            .chunks_exact(step)
            .flat_map(|row| &row[..width])
            .copied()
            .collect()
    };
    Mask::from_mono8(image.width, image.height, &pixels)
        .map_err(|_| MaskConvertError::DataLength { expected, actual })
}

#[derive(Debug, Clone, PartialEq)]
pub struct Skipped {
    pub side: InputPort,
    pub instance_id: u32,
    pub reason: MaskConvertError,
}

impl fmt::Display for Skipped {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(
            f,
            "{} instance {}: {}",
            self.side, self.instance_id, self.reason
        )
    }
}

pub fn to_mask_set(side: InputPort, msg: &SegmentationResult) -> (MaskSet, Vec<Skipped>) {
    let mut instances = Vec::with_capacity(msg.instances.len());
    let mut skipped = Vec::new();
    for inst in &msg.instances {
        match image_to_mask(&inst.mask) {
            Ok(mask) => instances.push(CoreInstance {
                id: inst.instance_id,
                confidence: inst.confidence,
                mask,
            }),
            Err(reason) => skipped.push(Skipped {
                side,
                instance_id: inst.instance_id,
                reason,
            }),
        }
    }
    let set = MaskSet {
        label: msg.prompt_name.clone(),
        instances,
    };
    (set, skipped)
}

pub fn to_mask_comparison(
    c: &Comparison,
    prompt_name_a: &str,
    prompt_name_b: &str,
) -> MaskComparison {
    let point = |x: f64, y: f64| PointMsg { x, y, z: 0.0 };
    let (centroid_a, centroid_b, dx, dy, distance) = match &c.centroid {
        Some(d) => (
            point(d.a.x, d.a.y),
            point(d.b.x, d.b.y),
            d.dx,
            d.dy,
            d.distance,
        ),
        None => (
            point(f64::NAN, f64::NAN),
            point(f64::NAN, f64::NAN),
            f64::NAN,
            f64::NAN,
            f64::NAN,
        ),
    };
    let (hausdorff, gap) = match &c.boundary {
        Some(b) => (b.hausdorff, b.gap),
        None => (f64::NAN, f64::NAN),
    };
    MaskComparison {
        prompt_name_a: prompt_name_a.to_string(),
        instance_id_a: c.a_id,
        prompt_name_b: prompt_name_b.to_string(),
        instance_id_b: c.b_id,
        centroid_a,
        centroid_b,
        centroid_dx: dx,
        centroid_dy: dy,
        centroid_distance: distance,
        boundary_hausdorff: hausdorff,
        boundary_gap: gap,
        non_overlap_pixels: c.non_overlap_pixels.map_or(-1, to_i64),
        overlap_pixels: c.overlap_pixels.map_or(-1, to_i64),
        a_pixels: to_i64(c.a_pixels),
        b_pixels: to_i64(c.b_pixels),
    }
}

fn to_i64(v: u64) -> i64 {
    i64::try_from(v).unwrap_or(i64::MAX)
}
