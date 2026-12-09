//! mask_compare #1, ROS layer, cycle 4: conversion between the ROS messages
//! (vision_interfaces v0.1.x) and the core types. Pure functions, no node.
//!
//! Interface under test (module `mask_compare_ros::convert`):
//!
//! ```ignore
//! /// Which input a SegmentationResult came from. Display: "target" / "reference".
//! pub enum InputPort { Target, Reference }
//!
//! /// Why one instance mask could not be used.
//! pub enum MaskConvertError {
//!     /// `encoding` is not "mono8" (the given encoding, verbatim).
//!     Encoding { encoding: String },
//!     /// `step` (bytes per row) is smaller than `width`.
//!     Step { step: u32, width: u32 },
//!     /// `data.len()` is not `step * height`.
//!     DataLength { expected: u64, actual: u64 },
//! }   // Debug, Clone, PartialEq, Eq; Display + std::error::Error
//!
//! /// sensor_msgs/Image (mono8) -> core Mask. Each row is `step` bytes, of
//! /// which the first `width` are pixels (the rest is padding, ignored);
//! /// any nonzero pixel byte is foreground. Never panics.
//! pub fn image_to_mask(image: &Image) -> Result<Mask, MaskConvertError>;
//!
//! /// One instance left out of the comparison because its mask is invalid.
//! pub struct Skipped { pub side: InputPort, pub instance_id: u32, pub reason: MaskConvertError }
//! // Debug, Clone, PartialEq; Display names the side, the instance_id and
//! // the reason, e.g. "target instance 3: encoding rgb8 is not mono8".
//!
//! /// SegmentationResult -> core MaskSet (label = prompt_name; id, confidence
//! /// and order of the instances kept). An instance whose mask is invalid is
//! /// left out and listed in the Vec<Skipped> instead (a valid mask with no
//! /// foreground pixel is kept: the core decides it is not an object).
//! pub fn to_mask_set(side: InputPort, msg: &SegmentationResult) -> (MaskSet, Vec<Skipped>);
//!
//! /// core Comparison -> MaskComparison. A metric that was not computed
//! /// (None) becomes NaN (float64) or -1 (int64); centroid z is always 0;
//! /// a_pixels / b_pixels are always set.
//! pub fn to_mask_comparison(c: &Comparison, prompt_name_a: &str, prompt_name_b: &str) -> MaskComparison;
//! ```
//!
//! `Image` and `Point` are only reached through vision_interfaces messages
//! (an `Instance`'s `mask`, `MaskComparison` fields), so the tests name no
//! other interface package.

use mask_compare_core::{BoundaryDistance, CentroidDelta, Comparison, Mask, Point};
use mask_compare_ros::convert::{
    image_to_mask, to_mask_comparison, to_mask_set, InputPort, MaskConvertError, Skipped,
};
use ros_env::vision_interfaces::msg::{Instance, SegmentationResult};

// --- helpers -----------------------------------------------------------------

/// An Instance (id 0, confidence 0) whose mask is the given image. Images
/// stay inside an Instance so the sensor_msgs/Image type is never named.
fn image(encoding: &str, width: u32, height: u32, step: u32, data: Vec<u8>) -> Instance {
    let mut mask = Instance::default().mask;
    mask.encoding = encoding.to_string();
    mask.width = width;
    mask.height = height;
    mask.step = step;
    mask.data = data;
    Instance {
        mask,
        ..Default::default()
    }
}

fn mono8(width: u32, height: u32, data: Vec<u8>) -> Instance {
    image("mono8", width, height, width, data)
}

/// The image instance with its instance_id and confidence set.
fn instance(id: u32, confidence: f32, mut with_mask: Instance) -> Instance {
    with_mask.instance_id = id;
    with_mask.confidence = confidence;
    with_mask
}

fn seg(prompt_name: &str, instances: Vec<Instance>) -> SegmentationResult {
    SegmentationResult {
        prompt_name: prompt_name.to_string(),
        instances,
        ..Default::default()
    }
}

/// A valid 2x2 mono8 mask with one foreground pixel.
fn one_pixel() -> Instance {
    mono8(2, 2, vec![0, 255, 0, 0])
}

fn ids(set: &mask_compare_core::MaskSet) -> Vec<u32> {
    set.instances.iter().map(|i| i.id).collect()
}

// --- image_to_mask ---------------------------------------------------------------

#[test]
fn mono8_without_padding_becomes_the_same_mask() {
    let data = vec![0, 255, 0, 255, 0, 0];
    let got = image_to_mask(&mono8(3, 2, data.clone()).mask).expect("valid mono8");
    assert_eq!(got, Mask::from_mono8(3, 2, &data).unwrap());
    assert_eq!((got.width(), got.height(), got.pixel_count()), (3, 2, 2));
}

#[test]
fn any_nonzero_byte_is_foreground() {
    let got = image_to_mask(&mono8(4, 1, vec![0, 1, 128, 255]).mask).expect("valid mono8");
    assert_eq!(got.pixel_count(), 3);
}

#[test]
fn row_padding_from_step_is_ignored_even_when_nonzero() {
    // width 3, step 5: two padding bytes per row, set to nonzero on purpose.
    let data = vec![
        0, 7, 0, /* pad */ 9, 9, //
        255, 0, 128, /* pad */ 9, 9,
    ];
    let got = image_to_mask(&image("mono8", 3, 2, 5, data).mask).expect("valid padded mono8");
    let want = Mask::from_mono8(3, 2, &[0, 7, 0, 255, 0, 128]).unwrap();
    assert_eq!(got, want);
    assert_eq!(got.pixel_count(), 3);
}

#[test]
fn zero_by_zero_image_is_a_valid_empty_mask() {
    let got = image_to_mask(&mono8(0, 0, vec![]).mask).expect("0x0 is valid");
    assert_eq!((got.width(), got.height(), got.pixel_count()), (0, 0, 0));
}

#[test]
fn an_encoding_other_than_mono8_is_rejected_and_named() {
    for enc in ["rgb8", "8UC1", "mono16", "MONO8", ""] {
        let err = image_to_mask(&image(enc, 2, 1, 2, vec![0, 255]).mask).expect_err(enc);
        assert_eq!(
            err,
            MaskConvertError::Encoding {
                encoding: enc.to_string()
            }
        );
        if !enc.is_empty() {
            assert!(err.to_string().contains(enc), "{err} does not name {enc}");
        }
        assert!(
            err.to_string().contains("mono8"),
            "{err} does not say mono8 is wanted"
        );
    }
}

#[test]
fn step_smaller_than_width_is_rejected() {
    let err = image_to_mask(&image("mono8", 3, 2, 2, vec![0; 6]).mask).expect_err("step < width");
    assert_eq!(err, MaskConvertError::Step { step: 2, width: 3 });
    assert!(err.to_string().contains("step"), "{err}");
}

#[test]
fn data_shorter_than_step_times_height_is_rejected() {
    let err = image_to_mask(&image("mono8", 2, 3, 4, vec![0; 11]).mask).expect_err("short data");
    assert_eq!(
        err,
        MaskConvertError::DataLength {
            expected: 12,
            actual: 11
        }
    );
    assert!(
        err.to_string().contains("12") && err.to_string().contains("11"),
        "{err}"
    );
}

#[test]
fn data_longer_than_step_times_height_is_rejected() {
    let err = image_to_mask(&mono8(2, 2, vec![0; 5]).mask).expect_err("long data");
    assert_eq!(
        err,
        MaskConvertError::DataLength {
            expected: 4,
            actual: 5
        }
    );
}

#[test]
fn huge_declared_size_with_little_data_is_an_error_not_a_panic() {
    let err = image_to_mask(&image("mono8", u32::MAX, u32::MAX, u32::MAX, vec![1, 2, 3]).mask)
        .expect_err("cannot hold that much data");
    assert!(
        matches!(err, MaskConvertError::DataLength { actual: 3, .. }),
        "{err:?}"
    );
}

// --- to_mask_set -------------------------------------------------------------------

#[test]
fn input_ports_display_as_target_and_reference() {
    assert_eq!(InputPort::Target.to_string(), "target");
    assert_eq!(InputPort::Reference.to_string(), "reference");
}

#[test]
fn valid_result_keeps_label_ids_confidences_and_order_and_skips_nothing() {
    let msg = seg(
        "A",
        vec![
            instance(7, 0.9, one_pixel()),
            instance(2, 0.25, mono8(2, 2, vec![255, 255, 0, 0])),
            instance(5, 0.5, one_pixel()),
        ],
    );
    let (set, skipped) = to_mask_set(InputPort::Target, &msg);
    assert!(skipped.is_empty(), "{skipped:?}");
    assert_eq!(set.label, "A");
    assert_eq!(ids(&set), vec![7, 2, 5]);
    let conf: Vec<f32> = set.instances.iter().map(|i| i.confidence).collect();
    assert_eq!(conf, vec![0.9, 0.25, 0.5]);
    assert_eq!(set.instances[1].mask.pixel_count(), 2);
}

#[test]
fn an_invalid_encoding_skips_only_that_instance_and_lists_it() {
    let msg = seg(
        "A",
        vec![
            instance(0, 0.9, one_pixel()),
            instance(1, 0.8, image("rgb8", 2, 2, 6, vec![0; 12])),
            instance(2, 0.7, one_pixel()),
        ],
    );
    let (set, skipped) = to_mask_set(InputPort::Target, &msg);
    assert_eq!(ids(&set), vec![0, 2]);
    assert_eq!(
        skipped,
        vec![Skipped {
            side: InputPort::Target,
            instance_id: 1,
            reason: MaskConvertError::Encoding {
                encoding: "rgb8".to_string()
            },
        }]
    );
    let text = skipped[0].to_string();
    for want in ["target", "1", "rgb8"] {
        assert!(text.contains(want), "{text:?} does not contain {want:?}");
    }
}

#[test]
fn a_wrong_data_length_skips_that_instance_on_the_reference_side() {
    let msg = seg(
        "B",
        vec![
            instance(4, 0.6, mono8(2, 2, vec![0, 255, 0])),
            instance(9, 0.4, one_pixel()),
        ],
    );
    let (set, skipped) = to_mask_set(InputPort::Reference, &msg);
    assert_eq!(set.label, "B");
    assert_eq!(ids(&set), vec![9]);
    assert_eq!(skipped.len(), 1, "{skipped:?}");
    assert_eq!(skipped[0].side, InputPort::Reference);
    assert_eq!(skipped[0].instance_id, 4);
    assert_eq!(
        skipped[0].reason,
        MaskConvertError::DataLength {
            expected: 4,
            actual: 3
        }
    );
    let text = skipped[0].to_string();
    assert!(text.contains("reference") && text.contains('4'), "{text:?}");
}

#[test]
fn all_instances_invalid_gives_an_empty_set_and_every_one_listed_in_order() {
    let msg = seg(
        "B",
        vec![
            instance(3, 0.9, image("bgr8", 1, 1, 3, vec![0, 0, 0])),
            instance(1, 0.8, image("mono8", 2, 1, 1, vec![0, 0])),
            instance(8, 0.7, mono8(1, 1, vec![])),
        ],
    );
    let (set, skipped) = to_mask_set(InputPort::Reference, &msg);
    assert!(set.instances.is_empty());
    assert_eq!(set.label, "B");
    let got: Vec<(u32, bool)> = skipped
        .iter()
        .map(|s| (s.instance_id, s.side == InputPort::Reference))
        .collect();
    assert_eq!(got, vec![(3, true), (1, true), (8, true)]);
    assert!(matches!(
        skipped[0].reason,
        MaskConvertError::Encoding { .. }
    ));
    assert!(matches!(skipped[1].reason, MaskConvertError::Step { .. }));
    assert!(matches!(
        skipped[2].reason,
        MaskConvertError::DataLength { .. }
    ));
}

#[test]
fn a_valid_mask_without_foreground_is_kept_not_skipped() {
    let msg = seg(
        "A",
        vec![
            instance(0, 0.9, mono8(2, 2, vec![0; 4])),
            instance(1, 0.8, one_pixel()),
        ],
    );
    let (set, skipped) = to_mask_set(InputPort::Target, &msg);
    assert!(skipped.is_empty(), "{skipped:?}");
    assert_eq!(ids(&set), vec![0, 1]);
    assert_eq!(set.instances[0].mask.pixel_count(), 0);
}

#[test]
fn no_instances_gives_an_empty_set_and_no_skips() {
    let (set, skipped) = to_mask_set(InputPort::Target, &seg("A", vec![]));
    assert!(set.instances.is_empty());
    assert!(skipped.is_empty());
    assert_eq!(set.label, "A");
}

// --- to_mask_comparison ---------------------------------------------------------------

fn full_comparison() -> Comparison {
    Comparison {
        a_id: 3,
        b_id: 11,
        centroid: Some(CentroidDelta {
            a: Point { x: 1.5, y: 2.0 },
            b: Point { x: 4.5, y: 6.0 },
            dx: 3.0,
            dy: 4.0,
            distance: 5.0,
        }),
        boundary: Some(BoundaryDistance {
            hausdorff: 2.5,
            gap: 1.0,
        }),
        non_overlap_pixels: Some(7),
        overlap_pixels: Some(2),
        a_pixels: 5,
        b_pixels: 6,
    }
}

#[test]
fn every_field_is_copied_when_all_metrics_were_computed() {
    let m = to_mask_comparison(&full_comparison(), "A", "B");
    assert_eq!((m.prompt_name_a.as_str(), m.instance_id_a), ("A", 3));
    assert_eq!((m.prompt_name_b.as_str(), m.instance_id_b), ("B", 11));
    assert_eq!(
        (m.centroid_a.x, m.centroid_a.y, m.centroid_a.z),
        (1.5, 2.0, 0.0)
    );
    assert_eq!(
        (m.centroid_b.x, m.centroid_b.y, m.centroid_b.z),
        (4.5, 6.0, 0.0)
    );
    assert_eq!(
        (m.centroid_dx, m.centroid_dy, m.centroid_distance),
        (3.0, 4.0, 5.0)
    );
    assert_eq!((m.boundary_hausdorff, m.boundary_gap), (2.5, 1.0));
    assert_eq!((m.non_overlap_pixels, m.overlap_pixels), (7, 2));
    assert_eq!((m.a_pixels, m.b_pixels), (5, 6));
}

#[test]
fn centroid_not_computed_gives_nan_with_z_zero() {
    let mut c = full_comparison();
    c.centroid = None;
    let m = to_mask_comparison(&c, "A", "B");
    for (name, v) in [
        ("centroid_a.x", m.centroid_a.x),
        ("centroid_a.y", m.centroid_a.y),
        ("centroid_b.x", m.centroid_b.x),
        ("centroid_b.y", m.centroid_b.y),
        ("centroid_dx", m.centroid_dx),
        ("centroid_dy", m.centroid_dy),
        ("centroid_distance", m.centroid_distance),
    ] {
        assert!(v.is_nan(), "{name} = {v}, want NaN");
    }
    assert_eq!((m.centroid_a.z, m.centroid_b.z), (0.0, 0.0));
    // The other metrics are untouched.
    assert_eq!((m.boundary_hausdorff, m.overlap_pixels), (2.5, 2));
}

#[test]
fn boundary_not_computed_gives_nan() {
    let mut c = full_comparison();
    c.boundary = None;
    let m = to_mask_comparison(&c, "A", "B");
    assert!(m.boundary_hausdorff.is_nan(), "{}", m.boundary_hausdorff);
    assert!(m.boundary_gap.is_nan(), "{}", m.boundary_gap);
    assert_eq!(m.centroid_distance, 5.0);
}

#[test]
fn overlap_not_computed_gives_minus_one_and_pixel_counts_stay() {
    let mut c = full_comparison();
    c.non_overlap_pixels = None;
    c.overlap_pixels = None;
    let m = to_mask_comparison(&c, "A", "B");
    assert_eq!((m.non_overlap_pixels, m.overlap_pixels), (-1, -1));
    assert_eq!((m.a_pixels, m.b_pixels), (5, 6));
}

#[test]
fn nothing_but_pixel_counts_computed() {
    let c = Comparison {
        a_id: 0,
        b_id: 0,
        centroid: None,
        boundary: None,
        non_overlap_pixels: None,
        overlap_pixels: None,
        a_pixels: 1,
        b_pixels: 4_000_000,
    };
    let m = to_mask_comparison(&c, "left", "right");
    assert_eq!(
        (m.prompt_name_a.as_str(), m.prompt_name_b.as_str()),
        ("left", "right")
    );
    assert!(m.centroid_dx.is_nan() && m.boundary_gap.is_nan());
    assert_eq!((m.non_overlap_pixels, m.overlap_pixels), (-1, -1));
    assert_eq!((m.a_pixels, m.b_pixels), (1, 4_000_000));
}
