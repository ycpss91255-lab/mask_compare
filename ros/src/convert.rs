//! Conversion between the ROS messages (vision_interfaces v0.1.x) and the
//! core types. Pure functions: no node, no logging.
//!
//! - [`image_to_mask`]: an instance mask (sensor_msgs/Image, mono8) to a
//!   core [`Mask`]; rows are `step` bytes, of which the first `width` are
//!   pixels; any nonzero pixel byte is foreground.
//! - [`to_mask_set`]: a SegmentationResult to a core [`MaskSet`]; an
//!   instance whose mask is invalid is left out and listed as [`Skipped`].
//! - [`to_mask_comparison`]: a core [`Comparison`] to a MaskComparison; a
//!   metric that was not computed becomes NaN (float64) or -1 (int64).

use std::fmt;

use mask_compare_core::{Comparison, Instance as CoreInstance, Mask, MaskSet};
use ros_env::geometry_msgs::msg::Point as PointMsg;
use ros_env::sensor_msgs::msg::Image;
use ros_env::vision_interfaces::msg::{MaskComparison, SegmentationResult};

/// The only mask encoding accepted.
const MONO8: &str = "mono8";

/// Which input a SegmentationResult came from.
#[derive(Debug, Clone, PartialEq, Eq)]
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

/// Why one instance mask could not be used.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MaskConvertError {
    /// `encoding` is not "mono8" (the given encoding, verbatim).
    Encoding { encoding: String },
    /// `step` (bytes per row) is smaller than `width`.
    Step { step: u32, width: u32 },
    /// `data.len()` is not `step * height`.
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

/// sensor_msgs/Image (mono8) -> core Mask. Each row is `step` bytes, of
/// which the first `width` are pixels (the rest is padding, ignored); any
/// nonzero pixel byte is foreground. Never panics.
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
    // u64: step * height of two u32 cannot overflow it.
    let expected = u64::from(step) * u64::from(height);
    let actual = image.data.len() as u64;
    if actual != expected {
        return Err(MaskConvertError::DataLength { expected, actual });
    }
    // The length matched, so step, width and height fit the data in memory.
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

/// One instance left out of the comparison because its mask is invalid.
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

/// SegmentationResult -> core MaskSet (label = prompt_name; id, confidence
/// and order of the instances kept). An instance whose mask is invalid is
/// left out and listed in the `Vec<Skipped>` instead (a valid mask with no
/// foreground pixel is kept: the core decides it is not an object).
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
                side: side.clone(),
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

/// core Comparison -> MaskComparison. A metric that was not computed
/// (None) becomes NaN (float64) or -1 (int64); centroid z is always 0;
/// a_pixels / b_pixels are always set.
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

/// A pixel count as int64 (saturating; a count never gets near the limit).
fn to_i64(v: u64) -> i64 {
    i64::try_from(v).unwrap_or(i64::MAX)
}
