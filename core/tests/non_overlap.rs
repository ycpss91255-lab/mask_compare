use mask_compare_core::{
    compare, CompareConfig, CompareError, Comparison, Instance, Mask, MaskSet, Metrics, Pairing,
};

const W: u32 = 10;
const H: u32 = 10;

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
    assert_eq!(
        out.len(),
        1,
        "one object per side -> exactly one comparison"
    );
    out.into_iter().next().unwrap()
}

fn non_overlap(a: &MaskSet, b: &MaskSet) -> Option<u64> {
    single(a, b, &cfg(false, false, true)).non_overlap_pixels
}

#[test]
fn disjoint_rectangles() {
    let a = rect_set("A", 1, 0, 1, 0, 1);
    let b = rect_set("B", 2, 5, 7, 5, 6);
    assert_eq!(non_overlap(&a, &b), Some(10));
}

#[test]
fn partially_overlapping_rectangles() {
    let a = rect_set("A", 1, 0, 3, 0, 3);
    let b = rect_set("B", 2, 2, 5, 2, 5);
    assert_eq!(non_overlap(&a, &b), Some(24));
}

#[test]
fn identical_masks_give_zero() {
    let a = rect_set("A", 1, 3, 6, 2, 8);
    let b = rect_set("B", 2, 3, 6, 2, 8);
    assert_eq!(non_overlap(&a, &b), Some(0));
}

#[test]
fn one_contains_the_other() {
    let outer = rect_set("A", 1, 0, 4, 0, 4);
    let inner = rect_set("B", 2, 1, 2, 1, 2);
    assert_eq!(non_overlap(&outer, &inner), Some(21));

    let inner_a = rect_set("A", 1, 1, 2, 1, 2);
    let outer_b = rect_set("B", 2, 0, 4, 0, 4);
    assert_eq!(non_overlap(&inner_a, &outer_b), Some(21));
}

#[test]
fn only_non_overlap_selected() {
    let a = rect_set("A", 1, 0, 3, 0, 3);
    let b = rect_set("B", 2, 2, 5, 2, 5);
    let c = single(&a, &b, &cfg(false, false, true));
    assert_eq!(c.a_id, 1);
    assert_eq!(c.b_id, 2);
    assert_eq!(c.non_overlap_pixels, Some(24));
    assert_eq!(c.centroid, None);
    assert_eq!(c.boundary, None);
}

#[test]
fn only_centroid_selected() {
    let a = rect_set("A", 1, 0, 3, 0, 3);
    let b = rect_set("B", 2, 2, 5, 2, 5);
    let c = single(&a, &b, &cfg(true, false, false));
    assert!(c.centroid.is_some(), "centroid selected -> Some");
    assert_eq!(c.non_overlap_pixels, None);
    assert_eq!(c.boundary, None);
}

#[test]
fn no_metric_selected_is_error() {
    let a = rect_set("A", 1, 0, 3, 0, 3);
    let b = rect_set("B", 2, 2, 5, 2, 5);
    let err = compare(&a, &b, &cfg(false, false, false)).unwrap_err();
    assert_eq!(err, CompareError::NoMetricSelected);
}
