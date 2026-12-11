use mask_compare_core::{
    compare, CompareConfig, Comparison, Instance, Mask, MaskSet, Metrics, Pairing,
};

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

fn assert_areas(c: &Comparison, a: u64, b: u64, overlap: Option<u64>, non_overlap: Option<u64>) {
    assert_eq!(c.a_pixels, a, "a_pixels");
    assert_eq!(c.b_pixels, b, "b_pixels");
    assert_eq!(c.overlap_pixels, overlap, "overlap_pixels");
    assert_eq!(c.non_overlap_pixels, non_overlap, "non_overlap_pixels");
}

#[test]
fn disjoint_rectangles() {
    let c = single(r10(0, 1, 0, 1), r10(5, 7, 5, 6), &cfg(false, true));
    assert_areas(&c, 4, 6, Some(0), Some(10));
}

#[test]
fn partially_overlapping_rectangles() {
    let c = single(r10(0, 3, 0, 3), r10(2, 5, 2, 4), &cfg(false, true));
    assert_areas(&c, 16, 12, Some(4), Some(20));
}

#[test]
fn nested_rectangles() {
    let c = single(r10(0, 4, 0, 4), r10(1, 2, 1, 3), &cfg(false, true));
    assert_areas(&c, 25, 6, Some(6), Some(19));
}

#[test]
fn identical_masks() {
    let c = single(r10(3, 6, 2, 8), r10(3, 6, 2, 8), &cfg(false, true));
    assert_areas(&c, 28, 28, Some(28), Some(0));
}

#[test]
fn centroid_only_still_fills_areas() {
    let c = single(r10(0, 3, 0, 3), r10(2, 5, 2, 4), &cfg(true, false));
    assert_areas(&c, 16, 12, None, None);
}

#[test]
fn centroid_only_areas_across_mask_sizes() {
    let c = single(
        rect(64, 80, 10, 19, 20, 29),
        rect(32, 40, 0, 3, 0, 1),
        &cfg(true, false),
    );
    assert_areas(&c, 100, 8, None, None);
}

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
