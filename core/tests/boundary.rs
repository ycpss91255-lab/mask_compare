//! TDD cycle 4: boundary metrics (user decision 2026-12-08, D38: output both).
//!
//! Contract (.coord/mask_compare_api.md, Definitions):
//! - Boundary pixel: foreground pixel with at least one 4-neighbour that is
//!   background or outside the image.
//! - hausdorff: symmetric Hausdorff distance (Euclidean, pixel centers) between
//!   the two BOUNDARY pixel sets.
//! - gap: min Euclidean distance between any A FOREGROUND pixel and any B
//!   FOREGROUND pixel. 0 iff overlap; touching side by side -> 1.
//! - Both work across mask sizes.
//!
//! Notation: (x, y), x = column, y = row. A filled 3x3 rect has 8 boundary
//! pixels (its ring); a filled 5x5 has 16 (its ring); a single pixel is its
//! own boundary.

use mask_compare_core::{
    compare, BoundaryDistance, CompareConfig, Comparison, Instance, Mask, MaskSet, Metrics, Pairing,
};

const EPS: f64 = 1e-9;

/// mono8 (0/255) data of a `w` x `h` image with inclusive rect x0..=x1, y0..=y1.
fn rect_data(w: u32, h: u32, x0: u32, x1: u32, y0: u32, y1: u32) -> Vec<u8> {
    assert!(x0 <= x1 && x1 < w, "rect x out of bounds");
    assert!(y0 <= y1 && y1 < h, "rect y out of bounds");
    let mut data = vec![0u8; (w * h) as usize];
    for y in y0..=y1 {
        for x in x0..=x1 {
            data[(y * w + x) as usize] = 255;
        }
    }
    data
}

fn mask(w: u32, h: u32, data: &[u8]) -> Mask {
    Mask::from_mono8(w, h, data).expect("valid mono8 data")
}

fn rect(w: u32, h: u32, x0: u32, x1: u32, y0: u32, y1: u32) -> Mask {
    mask(w, h, &rect_data(w, h, x0, x1, y0, y1))
}

fn one(label: &str, id: u32, m: Mask) -> MaskSet {
    MaskSet {
        label: label.to_string(),
        instances: vec![Instance {
            id,
            confidence: 0.9,
            mask: m,
        }],
    }
}

fn boundary_only() -> CompareConfig {
    CompareConfig {
        metrics: Metrics {
            centroid: false,
            boundary: true,
            non_overlap: false,
        },
        pairing: Pairing::AllPairs,
    }
}

fn single(a: Mask, b: Mask) -> Comparison {
    let out = compare(&one("A", 1, a), &one("B", 2, b), &boundary_only())
        .expect("objects on both sides, boundary works across sizes");
    assert_eq!(
        out.len(),
        1,
        "one object per side -> exactly one comparison"
    );
    out.into_iter().next().unwrap()
}

fn boundary(a: Mask, b: Mask) -> BoundaryDistance {
    single(a, b).boundary.expect("boundary selected -> Some")
}

fn assert_bd(d: &BoundaryDistance, hausdorff: f64, gap: f64) {
    assert!(
        (d.hausdorff - hausdorff).abs() < EPS,
        "hausdorff: got {}, want {}",
        d.hausdorff,
        hausdorff
    );
    assert!(
        (d.gap - gap).abs() < EPS,
        "gap: got {}, want {}",
        d.gap,
        gap
    );
}

// ---- known answers ----------------------------------------------------------

/// Two 3x3 side by side, image 10x10, both y 3..=5.
/// A: x 0..=2, B: x 5..=7.
/// gap: nearest foreground (2, y) <-> (5, y) = 3.
/// hausdorff: A ring -> B ring: farthest is the left column (0, y), nearest B
///   boundary is (5, y) -> 5; symmetric (7, y) -> (2, y) = 5. => 5.
#[test]
fn side_by_side_3x3() {
    let d = boundary(rect(10, 10, 0, 2, 3, 5), rect(10, 10, 5, 7, 3, 5));
    assert_bd(&d, 5.0, 3.0);
}

/// Touching 3x3, image 10x10, both y 3..=5. A: x 0..=2, B: x 3..=5.
/// gap: (2, y) <-> (3, y) = 1.
/// hausdorff: (0, y) -> nearest B boundary (3, y) = 3; symmetric (5, y) -> (2, y) = 3. => 3.
#[test]
fn touching_3x3() {
    let d = boundary(rect(10, 10, 0, 2, 3, 5), rect(10, 10, 3, 5, 3, 5));
    assert_bd(&d, 3.0, 1.0);
}

/// Overlapping 4x4, image 10x10. A: x 0..=3, y 0..=3; B: x 2..=5, y 2..=5.
/// gap: they share pixels (e.g. (2,2)) -> 0.
/// Boundaries: A ring (interior (1..=2, 1..=2) excluded), B ring (interior
///   (3..=4, 3..=4) excluded).
/// A -> B: (0,0) nearest B boundary is (2,2): sqrt(4+4) = sqrt 8; every other
///   A ring pixel is closer (e.g. (0,3)->(2,3) = 2, (3,3)->(2,3) = 1).
/// B -> A symmetric: (5,5) -> (3,3) = sqrt 8. => sqrt 8.
#[test]
fn overlapping_4x4() {
    let d = boundary(rect(10, 10, 0, 3, 0, 3), rect(10, 10, 2, 5, 2, 5));
    assert_bd(&d, 8f64.sqrt(), 0.0);
}

/// Nested: 5x5 A x 2..=6, y 2..=6 contains 1x1 B at its center (4, 4). Image 10x10.
/// gap: (4,4) is foreground in both -> 0 (foreground sets, not boundaries).
/// hausdorff: A ring -> (4,4): corner (2,2) = sqrt(4+4) = sqrt 8;
///   (4,4) -> nearest A ring pixel (4,2) = 2. max = sqrt 8.
#[test]
fn nested_5x5_contains_center_pixel() {
    let d = boundary(rect(10, 10, 2, 6, 2, 6), rect(10, 10, 4, 4, 4, 4));
    assert_bd(&d, 8f64.sqrt(), 0.0);
}

/// Identical masks (x 3..=6, y 2..=4 in 10x10): same boundary set -> hausdorff 0;
/// overlap -> gap 0.
#[test]
fn identical_masks_are_zero() {
    let d = boundary(rect(10, 10, 3, 6, 2, 4), rect(10, 10, 3, 6, 2, 4));
    assert_bd(&d, 0.0, 0.0);
}

/// Single pixel vs single pixel, image 10x10: A (1, 2), B (4, 6).
/// Each pixel is its own boundary and foreground: both = hypot(3, 4) = 5.
#[test]
fn single_pixel_vs_single_pixel() {
    let d = boundary(rect(10, 10, 1, 1, 2, 2), rect(10, 10, 4, 4, 6, 6));
    assert_bd(&d, 5.0, 5.0);
}

/// Object touching the image edge: outside the image counts as background.
/// Image 5x5. A = full-width strip x 0..=4, y 0..=1 (rows 0 and 1).
///   Row 0: up neighbour is outside -> boundary. Row 1: down neighbour (row 2)
///   is background -> boundary. So all 10 A pixels are boundary.
/// B = single pixel (2, 4) on the bottom edge.
/// gap: (2,1) <-> (2,4) = 3.
/// hausdorff: A -> B: farthest corner (0,0) or (4,0) -> (2,4): sqrt(4+16) = sqrt 20;
///   B -> A: (2,4) -> (2,1) = 3. => sqrt 20.
/// (If outside counted as foreground, only row 1 would be boundary and the
///  answer would be sqrt(4+9) = sqrt 13.)
#[test]
fn object_on_image_edge() {
    let d = boundary(rect(5, 5, 0, 4, 0, 1), rect(5, 5, 2, 2, 4, 4));
    assert_bd(&d, 20f64.sqrt(), 3.0);
}

/// Mask with a hole: the hole rim is boundary.
/// Image 9x9. A = 5x5 x 2..=6, y 2..=6 with a 1-px hole at (4, 4).
///   A boundary = outer ring (16 px) + hole rim (4,3), (3,4), (5,4), (4,5).
/// B = the same 5x5 without the hole -> boundary = outer ring only.
/// A -> B: rim pixel (4,3) -> nearest B ring pixel (4,2) = 1 (same for the
///   other rim pixels); ring pixels -> 0. B -> A: ring is in A's boundary -> 0.
/// hausdorff = 1 (would be 0 if the hole rim were not boundary).
/// gap: overlap -> 0.
#[test]
fn hole_rim_is_boundary() {
    let mut holed = rect_data(9, 9, 2, 6, 2, 6);
    holed[(4 * 9 + 4) as usize] = 0;
    let d = boundary(mask(9, 9, &holed), rect(9, 9, 2, 6, 2, 6));
    assert_bd(&d, 1.0, 0.0);
}

// ---- metric selection / sizes --------------------------------------------------

/// Only boundary selected -> centroid and non_overlap_pixels are None.
/// (Masks of `side_by_side_3x3`: hausdorff 5, gap 3.)
#[test]
fn only_boundary_selected() {
    let c = single(rect(10, 10, 0, 2, 3, 5), rect(10, 10, 5, 7, 3, 5));
    assert_eq!(c.a_id, 1);
    assert_eq!(c.b_id, 2);
    assert_eq!(c.centroid, None);
    assert_eq!(c.non_overlap_pixels, None);
    assert_bd(
        c.boundary.as_ref().expect("boundary selected -> Some"),
        5.0,
        3.0,
    );
}

/// Only boundary, different mask sizes -> Ok (no SizeMismatch).
/// A: 10x10, pixel (1, 1). B: 6x4, pixel (4, 3).
/// Both = hypot(3, 2) = sqrt 13.
#[test]
fn boundary_only_works_across_mask_sizes() {
    let d = boundary(rect(10, 10, 1, 1, 1, 1), rect(6, 4, 4, 4, 3, 3));
    assert_bd(&d, 13f64.sqrt(), 13f64.sqrt());
}
