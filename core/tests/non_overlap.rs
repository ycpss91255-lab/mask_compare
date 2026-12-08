//! TDD cycle 2: non_overlap_pixels known answers + metric selection.
//!
//! Non-overlap pixels = |A XOR B| = |A| + |B| - 2 * |A ∩ B|.
//! Rectangles are inclusive: x0..=x1, y0..=y1 -> (x1-x0+1) * (y1-y0+1) pixels.

use mask_compare_core::{
    compare, CompareConfig, CompareError, Comparison, Instance, Mask, MaskSet, Metrics, Pairing,
};

const W: u32 = 10;
const H: u32 = 10;

/// Build mono8 (0/255) data of a `width` x `height` image with an inclusive
/// foreground rectangle x0..=x1, y0..=y1.
fn rect_mono8(width: u32, height: u32, x0: u32, x1: u32, y0: u32, y1: u32) -> Vec<u8> {
    assert!(x0 <= x1 && x1 < width, "rect x out of bounds");
    assert!(y0 <= y1 && y1 < height, "rect y out of bounds");
    let mut data = vec![0u8; (width * height) as usize];
    for y in y0..=y1 {
        for x in x0..=x1 {
            data[(y * width + x) as usize] = 255;
        }
    }
    data
}

/// One-object MaskSet with a rectangle in a W x H image.
fn rect_set(label: &str, id: u32, x0: u32, x1: u32, y0: u32, y1: u32) -> MaskSet {
    let mask = Mask::from_mono8(W, H, &rect_mono8(W, H, x0, x1, y0, y1)).expect("valid mono8 data");
    MaskSet {
        label: label.to_string(),
        instances: vec![Instance {
            id,
            confidence: 0.9,
            mask,
        }],
    }
}

fn cfg(centroid: bool, boundary: bool, non_overlap: bool) -> CompareConfig {
    CompareConfig {
        metrics: Metrics {
            centroid,
            boundary,
            non_overlap,
        },
        pairing: Pairing::AllPairs,
    }
}

fn single(a: &MaskSet, b: &MaskSet, cfg: &CompareConfig) -> Comparison {
    let out: Vec<Comparison> = compare(a, b, cfg).expect("two non-empty same-size masks");
    assert_eq!(out.len(), 1, "one object per side -> exactly one comparison");
    out.into_iter().next().unwrap()
}

fn non_overlap(a: &MaskSet, b: &MaskSet) -> Option<u64> {
    single(a, b, &cfg(false, false, true)).non_overlap_pixels
}

// ---- known answers ------------------------------------------------------

/// A: x 0..=1, y 0..=1 -> 2*2 = 4 px
/// B: x 5..=7, y 5..=6 -> 3*2 = 6 px
/// no shared pixel -> 4 + 6 - 0 = 10
#[test]
fn disjoint_rectangles() {
    let a = rect_set("A", 1, 0, 1, 0, 1);
    let b = rect_set("B", 2, 5, 7, 5, 6);
    assert_eq!(non_overlap(&a, &b), Some(10));
}

/// A: x 0..=3, y 0..=3 -> 4*4 = 16 px
/// B: x 2..=5, y 2..=5 -> 4*4 = 16 px
/// A ∩ B: x 2..=3, y 2..=3 -> 2*2 = 4 px
/// 16 + 16 - 2*4 = 24
#[test]
fn partially_overlapping_rectangles() {
    let a = rect_set("A", 1, 0, 3, 0, 3);
    let b = rect_set("B", 2, 2, 5, 2, 5);
    assert_eq!(non_overlap(&a, &b), Some(24));
}

/// A = B: x 3..=6, y 2..=8 -> 4*7 = 28 px each, all shared
/// 28 + 28 - 2*28 = 0
#[test]
fn identical_masks_give_zero() {
    let a = rect_set("A", 1, 3, 6, 2, 8);
    let b = rect_set("B", 2, 3, 6, 2, 8);
    assert_eq!(non_overlap(&a, &b), Some(0));
}

/// A (outer): x 0..=4, y 0..=4 -> 5*5 = 25 px
/// B (inner): x 1..=2, y 1..=2 -> 2*2 = 4 px, fully inside A
/// A ∩ B = B = 4 -> 25 + 4 - 2*4 = 21 (the ring of A outside B)
/// Symmetric: swapping sides gives the same 21.
#[test]
fn one_contains_the_other() {
    let outer = rect_set("A", 1, 0, 4, 0, 4);
    let inner = rect_set("B", 2, 1, 2, 1, 2);
    assert_eq!(non_overlap(&outer, &inner), Some(21));

    let inner_a = rect_set("A", 1, 1, 2, 1, 2);
    let outer_b = rect_set("B", 2, 0, 4, 0, 4);
    assert_eq!(non_overlap(&inner_a, &outer_b), Some(21));
}

// ---- metric selection ---------------------------------------------------

/// Only non_overlap selected -> centroid and boundary_distance are None.
/// (Same masks as `partially_overlapping_rectangles`: 24.)
#[test]
fn only_non_overlap_selected() {
    let a = rect_set("A", 1, 0, 3, 0, 3);
    let b = rect_set("B", 2, 2, 5, 2, 5);
    let c = single(&a, &b, &cfg(false, false, true));
    assert_eq!(c.a_id, 1);
    assert_eq!(c.b_id, 2);
    assert_eq!(c.non_overlap_pixels, Some(24));
    assert_eq!(c.centroid, None);
    assert_eq!(c.boundary_distance, None);
}

/// Only centroid selected -> non_overlap_pixels (and boundary_distance) are None.
/// A centroid (1.5, 1.5), B centroid (3.5, 3.5) -> centroid is Some.
#[test]
fn only_centroid_selected() {
    let a = rect_set("A", 1, 0, 3, 0, 3);
    let b = rect_set("B", 2, 2, 5, 2, 5);
    let c = single(&a, &b, &cfg(true, false, false));
    assert!(c.centroid.is_some(), "centroid selected -> Some");
    assert_eq!(c.non_overlap_pixels, None);
    assert_eq!(c.boundary_distance, None);
}

/// All three metrics off -> Err(NoMetricSelected).
#[test]
fn no_metric_selected_is_error() {
    let a = rect_set("A", 1, 0, 3, 0, 3);
    let b = rect_set("B", 2, 2, 5, 2, 5);
    let err = compare(&a, &b, &cfg(false, false, false)).unwrap_err();
    assert_eq!(err, CompareError::NoMetricSelected);
}
