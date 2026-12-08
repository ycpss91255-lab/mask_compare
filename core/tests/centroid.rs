//! TDD cycle 1 (first slice): two known rectangles -> centroid dx, dy, distance.
//!
//! Conventions (API contract): x = column, y = row, origin top-left, pixel
//! center at the integer index. Centroid = mean of foreground coordinates.
//! dx = cx(B) - cx(A), dy = cy(B) - cy(A), distance = hypot(dx, dy).

use mask_compare_core::{
    compare, CentroidDelta, CompareConfig, Comparison, Instance, Mask, MaskSet, Metrics, Pairing,
    Point,
};

const EPS: f64 = 1e-9;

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

#[allow(clippy::too_many_arguments)] // test helper: label, id, image size, rectangle bounds
fn rect_set(label: &str, id: u32, w: u32, h: u32, x0: u32, x1: u32, y0: u32, y1: u32) -> MaskSet {
    let mask = Mask::from_mono8(w, h, &rect_mono8(w, h, x0, x1, y0, y1)).expect("valid mono8 data");
    MaskSet {
        label: label.to_string(),
        instances: vec![Instance {
            id,
            confidence: 0.9,
            mask,
        }],
    }
}

fn centroid_only() -> CompareConfig {
    CompareConfig {
        metrics: Metrics {
            centroid: true,
            boundary: false,
            non_overlap: false,
        },
        pairing: Pairing::AllPairs,
    }
}

fn single(a: &MaskSet, b: &MaskSet) -> Comparison {
    let out: Vec<Comparison> =
        compare(a, b, &centroid_only()).expect("two non-empty same-size masks");
    assert_eq!(
        out.len(),
        1,
        "one object per side -> exactly one comparison"
    );
    out.into_iter().next().unwrap()
}

fn assert_point(name: &str, p: &Point, x: f64, y: f64) {
    assert!((p.x - x).abs() < EPS, "{name}.x: got {}, want {}", p.x, x);
    assert!((p.y - y).abs() < EPS, "{name}.y: got {}, want {}", p.y, y);
}

/// `a` / `b` = absolute centroids (x, y) of A and B.
fn assert_delta(c: &CentroidDelta, a: (f64, f64), b: (f64, f64), dx: f64, dy: f64, distance: f64) {
    assert_point("a", &c.a, a.0, a.1);
    assert_point("b", &c.b, b.0, b.1);
    assert!((c.dx - dx).abs() < EPS, "dx: got {}, want {}", c.dx, dx);
    assert!((c.dy - dy).abs() < EPS, "dy: got {}, want {}", c.dy, dy);
    assert!(
        (c.distance - distance).abs() < EPS,
        "distance: got {}, want {}",
        c.distance,
        distance
    );
}

/// Image 64 x 80 (w x h).
/// A: x 10..=19, y 20..=29 (10x10) -> cx = (10+19)/2 = 14.5, cy = (20+29)/2 = 24.5
/// B: x 40..=49, y 60..=69 (10x10) -> cx = (40+49)/2 = 44.5, cy = (60+69)/2 = 64.5
/// dx = 44.5 - 14.5 = 30, dy = 64.5 - 24.5 = 40, distance = hypot(30, 40) = 50.
#[test]
fn two_known_rectangles_give_exact_centroid_delta() {
    let a = rect_set("A", 1, 64, 80, 10, 19, 20, 29);
    let b = rect_set("B", 2, 64, 80, 40, 49, 60, 69);

    let c = single(&a, &b);
    assert_eq!(c.a_id, 1);
    assert_eq!(c.b_id, 2);
    let d = c
        .centroid
        .as_ref()
        .expect("centroid metric selected -> Some");
    assert_delta(d, (14.5, 24.5), (44.5, 64.5), 30.0, 40.0, 50.0);
}

/// Non-integer centroid. Image 8 x 8.
/// A: 3x2 rect x 0..=2, y 0..=1 -> cx = (0+1+2)/3 = 1.0, cy = (0+1)/2 = 0.5
/// B: 1x1 at (4, 4)              -> cx = 4.0, cy = 4.0
/// dx = 4 - 1 = 3, dy = 4 - 0.5 = 3.5,
/// distance = sqrt(3^2 + 3.5^2) = sqrt(9 + 12.25) = sqrt(21.25) ≈ 4.6097722286
#[test]
fn non_integer_centroid() {
    let a = rect_set("A", 7, 8, 8, 0, 2, 0, 1);
    let b = rect_set("B", 11, 8, 8, 4, 4, 4, 4);

    let c = single(&a, &b);
    assert_eq!(c.a_id, 7);
    assert_eq!(c.b_id, 11);
    let d = c
        .centroid
        .as_ref()
        .expect("centroid metric selected -> Some");
    assert_delta(d, (1.0, 0.5), (4.0, 4.0), 3.0, 3.5, 21.25_f64.sqrt());
}

/// Negative dx / dy (B is up-left of A). Image 64 x 80.
/// A: x 50..=59, y 70..=79 (10x10) -> cx = 54.5, cy = 74.5
/// B: x 0..=4,   y 0..=9   (5x10)  -> cx = 2.0,  cy = 4.5
/// dx = 2 - 54.5 = -52.5, dy = 4.5 - 74.5 = -70,
/// distance = sqrt(52.5^2 + 70^2) = 17.5 * hypot(3, 4) = 87.5
#[test]
fn negative_dx_dy() {
    let a = rect_set("A", 3, 64, 80, 50, 59, 70, 79);
    let b = rect_set("B", 4, 64, 80, 0, 4, 0, 9);

    let c = single(&a, &b);
    assert_eq!(c.a_id, 3);
    assert_eq!(c.b_id, 4);
    let d = c
        .centroid
        .as_ref()
        .expect("centroid metric selected -> Some");
    assert_delta(d, (54.5, 74.5), (2.0, 4.5), -52.5, -70.0, 87.5);
}
