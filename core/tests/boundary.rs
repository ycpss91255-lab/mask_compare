use mask_compare_core::{
    compare, BoundaryDistance, CompareConfig, Comparison, Instance, Mask, MaskSet, Metrics, Pairing,
};

const EPS: f64 = 1e-9;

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

#[test]
fn side_by_side_3x3() {
    let d = boundary(rect(10, 10, 0, 2, 3, 5), rect(10, 10, 5, 7, 3, 5));
    assert_bd(&d, 5.0, 3.0);
}

#[test]
fn touching_3x3() {
    let d = boundary(rect(10, 10, 0, 2, 3, 5), rect(10, 10, 3, 5, 3, 5));
    assert_bd(&d, 3.0, 1.0);
}

#[test]
fn overlapping_4x4() {
    let d = boundary(rect(10, 10, 0, 3, 0, 3), rect(10, 10, 2, 5, 2, 5));
    assert_bd(&d, 8f64.sqrt(), 0.0);
}

#[test]
fn nested_5x5_contains_center_pixel() {
    let d = boundary(rect(10, 10, 2, 6, 2, 6), rect(10, 10, 4, 4, 4, 4));
    assert_bd(&d, 8f64.sqrt(), 0.0);
}

#[test]
fn identical_masks_are_zero() {
    let d = boundary(rect(10, 10, 3, 6, 2, 4), rect(10, 10, 3, 6, 2, 4));
    assert_bd(&d, 0.0, 0.0);
}

#[test]
fn single_pixel_vs_single_pixel() {
    let d = boundary(rect(10, 10, 1, 1, 2, 2), rect(10, 10, 4, 4, 6, 6));
    assert_bd(&d, 5.0, 5.0);
}

#[test]
fn object_on_image_edge() {
    let d = boundary(rect(5, 5, 0, 4, 0, 1), rect(5, 5, 2, 2, 4, 4));
    assert_bd(&d, 20f64.sqrt(), 3.0);
}

#[test]
fn hole_rim_is_boundary() {
    let mut holed = rect_data(9, 9, 2, 6, 2, 6);
    holed[(4 * 9 + 4) as usize] = 0;
    let d = boundary(mask(9, 9, &holed), rect(9, 9, 2, 6, 2, 6));
    assert_bd(&d, 1.0, 0.0);
}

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

#[test]
fn boundary_only_works_across_mask_sizes() {
    let d = boundary(rect(10, 10, 1, 1, 1, 1), rect(6, 4, 4, 4, 3, 3));
    assert_bd(&d, 13f64.sqrt(), 13f64.sqrt());
}

#[test]
fn boundary_gap_compare_300px_squares_within_two_seconds() {
    use std::time::{Duration, Instant};

    let a = one("A", 1, rect(640, 480, 10, 309, 90, 389));
    let b = one("B", 2, rect(640, 480, 330, 629, 90, 389));
    let cfg = CompareConfig {
        metrics: Metrics {
            centroid: true,
            boundary: true,
            non_overlap: true,
        },
        pairing: Pairing::AllPairs,
    };

    let start = Instant::now();
    let out = compare(&a, &b, &cfg).unwrap();
    let elapsed = start.elapsed();
    assert_eq!(out[0].boundary.as_ref().unwrap().gap, 21.0);
    assert!(
        elapsed <= Duration::from_secs(2),
        "compare took {elapsed:?}, limit 2s"
    );
}

fn brute_force_gap(width: usize, a: &[u8], b: &[u8]) -> f64 {
    let mut min_sq = usize::MAX;
    for (i, &p) in a.iter().enumerate() {
        if p == 0 {
            continue;
        }
        for (j, &q) in b.iter().enumerate() {
            if q != 0 {
                let dx = (i % width).abs_diff(j % width);
                let dy = (i / width).abs_diff(j / width);
                min_sq = min_sq.min(dx * dx + dy * dy);
            }
        }
    }
    (min_sq as f64).sqrt()
}

#[test]
fn boundary_gap_matches_brute_force() {
    let mut ring = rect_data(9, 9, 1, 7, 1, 7);
    for y in 3..=5 {
        ring[y * 9 + 3..=y * 9 + 5].fill(0);
    }
    let cases = [
        ("ring", ring),
        ("solid", rect_data(9, 9, 1, 7, 1, 7)),
        ("center", rect_data(9, 9, 4, 4, 4, 4)),
        ("corner", rect_data(9, 9, 8, 8, 8, 8)),
        ("left", rect_data(9, 9, 0, 2, 2, 4)),
        ("adjacent", rect_data(9, 9, 3, 5, 2, 4)),
        ("bottom", rect_data(9, 9, 5, 7, 6, 8)),
    ];
    for (name_a, a) in &cases {
        for (name_b, b) in &cases {
            let actual = boundary(mask(9, 9, a), mask(9, 9, b)).gap;
            assert_eq!(actual, brute_force_gap(9, a, b), "{name_a} vs {name_b}");
        }
    }
}
