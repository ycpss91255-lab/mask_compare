//! TDD cycle 5: areas.
//! - `overlap_pixels` = |A AND B|, Some only when the non_overlap metric is selected.
//! - `a_pixels` / `b_pixels` = foreground pixel count of the paired A / B object,
//!   always filled (any metric, any mask size).
//!
//! Rectangles are inclusive: x0..=x1, y0..=y1 -> (x1-x0+1) * (y1-y0+1) pixels.
//! Cross-check: non_overlap = a + b - 2 * overlap.

use mask_compare_core::{
    compare, CompareConfig, Comparison, Instance, Mask, MaskSet, Metrics, Pairing,
};

/// Mask of a `w` x `h` image with an inclusive foreground rectangle.
fn rect(w: u32, h: u32, x0: u32, x1: u32, y0: u32, y1: u32) -> Mask {
    assert!(x0 <= x1 && x1 < w, "rect x out of bounds");
    assert!(y0 <= y1 && y1 < h, "rect y out of bounds");
    let mut data = vec![0u8; (w * h) as usize];
    for y in y0..=y1 {
        for x in x0..=x1 {
            data[(y * w + x) as usize] = 255;
        }
    }
    Mask::from_mono8(w, h, &data).expect("valid mono8 data")
}

/// Rectangle in a 10x10 image.
fn r10(x0: u32, x1: u32, y0: u32, y1: u32) -> Mask {
    rect(10, 10, x0, x1, y0, y1)
}

fn set(label: &str, objs: Vec<(u32, Mask)>) -> MaskSet {
    MaskSet {
        label: label.to_string(),
        instances: objs
            .into_iter()
            .map(|(id, mask)| Instance {
                id,
                confidence: 0.9,
                mask,
            })
            .collect(),
    }
}

fn cfg(centroid: bool, non_overlap: bool) -> CompareConfig {
    CompareConfig {
        metrics: Metrics {
            centroid,
            boundary: false,
            non_overlap,
        },
        pairing: Pairing::AllPairs,
    }
}

fn single(a: Mask, b: Mask, cfg: &CompareConfig) -> Comparison {
    let out = compare(&set("A", vec![(1, a)]), &set("B", vec![(2, b)]), cfg)
        .expect("objects on both sides");
    assert_eq!(
        out.len(),
        1,
        "one object per side -> exactly one comparison"
    );
    out.into_iter().next().unwrap()
}

/// Check (a_pixels, b_pixels, overlap_pixels, non_overlap_pixels).
fn assert_areas(c: &Comparison, a: u64, b: u64, overlap: Option<u64>, non_overlap: Option<u64>) {
    assert_eq!(c.a_pixels, a, "a_pixels");
    assert_eq!(c.b_pixels, b, "b_pixels");
    assert_eq!(c.overlap_pixels, overlap, "overlap_pixels");
    assert_eq!(c.non_overlap_pixels, non_overlap, "non_overlap_pixels");
}

// ---- known answers (non_overlap selected) -----------------------------------

/// A: x 0..=1, y 0..=1 -> 2*2 = 4.   B: x 5..=7, y 5..=6 -> 3*2 = 6.
/// No shared pixel -> overlap 0; non_overlap = 4 + 6 - 0 = 10.
#[test]
fn disjoint_rectangles() {
    let c = single(r10(0, 1, 0, 1), r10(5, 7, 5, 6), &cfg(false, true));
    assert_areas(&c, 4, 6, Some(0), Some(10));
}

/// A: x 0..=3, y 0..=3 -> 4*4 = 16.   B: x 2..=5, y 2..=4 -> 4*3 = 12.
/// A AND B: x 2..=3, y 2..=3 -> 2*2 = 4; non_overlap = 16 + 12 - 8 = 20.
#[test]
fn partially_overlapping_rectangles() {
    let c = single(r10(0, 3, 0, 3), r10(2, 5, 2, 4), &cfg(false, true));
    assert_areas(&c, 16, 12, Some(4), Some(20));
}

/// A (outer): x 0..=4, y 0..=4 -> 25.   B (inner): x 1..=2, y 1..=3 -> 2*3 = 6.
/// B inside A -> overlap = 6; non_overlap = 25 + 6 - 12 = 19.
#[test]
fn nested_rectangles() {
    let c = single(r10(0, 4, 0, 4), r10(1, 2, 1, 3), &cfg(false, true));
    assert_areas(&c, 25, 6, Some(6), Some(19));
}

/// A = B: x 3..=6, y 2..=8 -> 4*7 = 28 each. overlap 28; non_overlap 0.
#[test]
fn identical_masks() {
    let c = single(r10(3, 6, 2, 8), r10(3, 6, 2, 8), &cfg(false, true));
    assert_areas(&c, 28, 28, Some(28), Some(0));
}

// ---- metric selection / sizes -------------------------------------------------

/// Only centroid selected -> overlap_pixels (and non_overlap_pixels) None,
/// but a_pixels / b_pixels still filled.
/// A: x 0..=3, y 0..=3 -> 16.   B: x 2..=5, y 2..=4 -> 12.
#[test]
fn centroid_only_still_fills_areas() {
    let c = single(r10(0, 3, 0, 3), r10(2, 5, 2, 4), &cfg(true, false));
    assert_areas(&c, 16, 12, None, None);
}

/// Only centroid, different mask sizes -> Ok, areas from each own mask.
/// A 64x80: x 10..=19, y 20..=29 -> 10*10 = 100.
/// B 32x40: x 0..=3,   y 0..=1   -> 4*2 = 8.
#[test]
fn centroid_only_areas_across_mask_sizes() {
    let c = single(
        rect(64, 80, 10, 19, 20, 29),
        rect(32, 40, 0, 3, 0, 1),
        &cfg(true, false),
    );
    assert_areas(&c, 100, 8, None, None);
}

// ---- AllPairs ------------------------------------------------------------------

/// Each pair carries the areas of its own two objects.
/// A: id 1 = x 0..=1, y 0..=1 -> 4;   id 2 = x 0..=2, y 5..=5 -> 3.
/// B: id 10 = (8, 8) -> 1;  id 11 = x 4..=5, y 0..=2 -> 2*3 = 6;
///    id 12 = x 4..=7, y 7..=7 -> 4.
/// Order: (1,10) (1,11) (1,12) (2,10) (2,11) (2,12)
/// a_pixels: 4 4 4 3 3 3;  b_pixels: 1 6 4 1 6 4.
#[test]
fn all_pairs_areas_follow_their_objects() {
    let a = set("A", vec![(1, r10(0, 1, 0, 1)), (2, r10(0, 2, 5, 5))]);
    let b = set(
        "B",
        vec![
            (10, r10(8, 8, 8, 8)),
            (11, r10(4, 5, 0, 2)),
            (12, r10(4, 7, 7, 7)),
        ],
    );
    let out = compare(&a, &b, &cfg(true, false)).expect("objects on both sides");
    let got: Vec<(u32, u32, u64, u64)> = out
        .iter()
        .map(|c| (c.a_id, c.b_id, c.a_pixels, c.b_pixels))
        .collect();
    assert_eq!(
        got,
        vec![
            (1, 10, 4, 1),
            (1, 11, 4, 6),
            (1, 12, 4, 4),
            (2, 10, 3, 1),
            (2, 11, 3, 6),
            (2, 12, 3, 4),
        ]
    );
}
