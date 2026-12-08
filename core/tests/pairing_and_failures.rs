//! TDD cycle 3: pairing (AllPairs / BestConfidence) and FAILED paths
//! (NoObjects, SizeMismatch, check order, MaskError, std::error::Error).
//!
//! Contract: Pairing section + Definitions in .coord/mask_compare_api.md.
//! - An instance whose mask has 0 foreground pixels is not an object.
//! - Check order: NoMetricSelected -> NoObjects (after dropping 0-px) -> SizeMismatch.
//! - BestConfidence: highest confidence per side after dropping 0-px instances;
//!   NaN ranks lowest; ties -> first in input order.

use mask_compare_core::{
    compare, CompareConfig, CompareError, Comparison, Instance, Mask, MaskError, MaskSet, Metrics,
    Pairing, Side,
};

const W: u32 = 10;
const H: u32 = 10;

/// Mask of a `w` x `h` image with an inclusive foreground rectangle x0..=x1, y0..=y1.
fn rect_mask(w: u32, h: u32, x0: u32, x1: u32, y0: u32, y1: u32) -> Mask {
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

/// All-background mask (0 foreground pixels -> not an object).
fn empty_mask(w: u32, h: u32) -> Mask {
    Mask::from_mono8(w, h, &vec![0u8; (w * h) as usize]).expect("valid mono8 data")
}

/// A small W x H object; `k` shifts it so instances differ.
fn obj(k: u32) -> Mask {
    rect_mask(W, H, k, k + 1, k, k + 1)
}

fn inst(id: u32, confidence: f32, mask: Mask) -> Instance {
    Instance {
        id,
        confidence,
        mask,
    }
}

fn set(label: &str, instances: Vec<Instance>) -> MaskSet {
    MaskSet {
        label: label.to_string(),
        instances,
    }
}

fn cfg(pairing: Pairing) -> CompareConfig {
    CompareConfig {
        metrics: Metrics {
            centroid: true,
            boundary: false,
            non_overlap: false,
        },
        pairing,
    }
}

/// Only non_overlap selected: the only metric that requires same-size masks.
fn cfg_non_overlap() -> CompareConfig {
    CompareConfig {
        metrics: Metrics {
            centroid: false,
            boundary: false,
            non_overlap: true,
        },
        pairing: Pairing::AllPairs,
    }
}

fn ids(out: &[Comparison]) -> Vec<(u32, u32)> {
    out.iter().map(|c| (c.a_id, c.b_id)).collect()
}

/// Words of a message split on non-alphanumerics, so "A" is matched as a word
/// and not as a letter inside e.g. "FAILED".
fn words(msg: &str) -> Vec<String> {
    msg.split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(str::to_string)
        .collect()
}

fn has_word(msg: &str, w: &str) -> bool {
    words(msg).iter().any(|x| x == w)
}

// ---- AllPairs ------------------------------------------------------------

/// A = [1, 2], B = [10, 11, 12] -> 2 * 3 = 6 comparisons,
/// outer loop A in input order, inner loop B in input order.
#[test]
fn all_pairs_count_and_order() {
    let a = set("A", vec![inst(1, 0.5, obj(0)), inst(2, 0.5, obj(2))]);
    let b = set(
        "B",
        vec![
            inst(10, 0.5, obj(4)),
            inst(11, 0.5, obj(6)),
            inst(12, 0.5, obj(8)),
        ],
    );
    let out = compare(&a, &b, &cfg(Pairing::AllPairs)).expect("objects on both sides");
    assert_eq!(
        ids(&out),
        vec![(1, 10), (1, 11), (1, 12), (2, 10), (2, 11), (2, 12)]
    );
}

/// A = [1, 2(0 px)], B = [10(0 px), 11, 12] -> only real objects pair:
/// A {1} x B {11, 12} -> (1,11), (1,12).
#[test]
fn all_pairs_skips_zero_pixel_instances() {
    let a = set(
        "A",
        vec![inst(1, 0.5, obj(0)), inst(2, 0.5, empty_mask(W, H))],
    );
    let b = set(
        "B",
        vec![
            inst(10, 0.5, empty_mask(W, H)),
            inst(11, 0.5, obj(4)),
            inst(12, 0.5, obj(6)),
        ],
    );
    let out = compare(&a, &b, &cfg(Pairing::AllPairs)).expect("objects on both sides");
    assert_eq!(ids(&out), vec![(1, 11), (1, 12)]);
}

// ---- BestConfidence -------------------------------------------------------

fn best(a: &MaskSet, b: &MaskSet) -> (u32, u32) {
    let out = compare(a, b, &cfg(Pairing::BestConfidence)).expect("objects on both sides");
    assert_eq!(out.len(), 1, "BestConfidence -> exactly one comparison");
    (out[0].a_id, out[0].b_id)
}

/// A: 10@0.2, 11@0.9, 12@0.5 -> 11.  B: 20@0.7, 21@0.3 -> 20.
#[test]
fn best_confidence_picks_highest_each_side() {
    let a = set(
        "A",
        vec![
            inst(10, 0.2, obj(0)),
            inst(11, 0.9, obj(2)),
            inst(12, 0.5, obj(4)),
        ],
    );
    let b = set("B", vec![inst(20, 0.7, obj(6)), inst(21, 0.3, obj(8))]);
    assert_eq!(best(&a, &b), (11, 20));
}

/// Ties -> first in input order.
/// A: 10@0.8, 11@0.8 -> 10.  B: 20@0.4, 21@0.6, 22@0.6 -> 21.
#[test]
fn best_confidence_tie_takes_first() {
    let a = set("A", vec![inst(10, 0.8, obj(0)), inst(11, 0.8, obj(2))]);
    let b = set(
        "B",
        vec![
            inst(20, 0.4, obj(4)),
            inst(21, 0.6, obj(6)),
            inst(22, 0.6, obj(8)),
        ],
    );
    assert_eq!(best(&a, &b), (10, 21));
}

/// NaN ranks lowest (below any number, even 0.1 / 0.0).
/// A: 10@NaN, 11@0.1 -> 11.  B: 20@0.0, 21@NaN -> 20.
#[test]
fn best_confidence_nan_ranks_lowest() {
    let a = set("A", vec![inst(10, f32::NAN, obj(0)), inst(11, 0.1, obj(2))]);
    let b = set("B", vec![inst(20, 0.0, obj(4)), inst(21, f32::NAN, obj(6))]);
    assert_eq!(best(&a, &b), (11, 20));
}

/// All NaN on a side: all tie at "lowest" -> first in input order.
/// A: 10@NaN, 11@NaN -> 10.  B: 20@0.5 -> 20.
#[test]
fn best_confidence_all_nan_takes_first() {
    let a = set(
        "A",
        vec![inst(10, f32::NAN, obj(0)), inst(11, f32::NAN, obj(2))],
    );
    let b = set("B", vec![inst(20, 0.5, obj(4))]);
    assert_eq!(best(&a, &b), (10, 20));
}

/// 0-px instance is dropped before choosing, even with the highest confidence.
/// A: 10@0.99 (0 px), 11@0.3 -> 11.  B: 20@0.5, 21@0.95 (0 px) -> 20.
#[test]
fn best_confidence_ignores_zero_pixel_instance() {
    let a = set(
        "A",
        vec![inst(10, 0.99, empty_mask(W, H)), inst(11, 0.3, obj(0))],
    );
    let b = set(
        "B",
        vec![inst(20, 0.5, obj(4)), inst(21, 0.95, empty_mask(W, H))],
    );
    assert_eq!(best(&a, &b), (11, 20));
}

// ---- FAILED: NoObjects ----------------------------------------------------

fn no_objects(a: &MaskSet, b: &MaskSet) -> CompareError {
    compare(a, b, &cfg(Pairing::AllPairs)).expect_err("a side has no object")
}

/// Expected NoObjects: `labels` = MaskSet.label of the empty side(s), A before B.
fn no_obj(side: Side, labels: &[&str]) -> CompareError {
    CompareError::NoObjects {
        side,
        labels: labels.iter().map(|l| l.to_string()).collect(),
    }
}

#[test]
fn a_without_instances_fails_on_side_a() {
    let a = set("cup", vec![]);
    let b = set("bottle", vec![inst(1, 0.5, obj(0))]);
    assert_eq!(no_objects(&a, &b), no_obj(Side::A, &["cup"]));
}

#[test]
fn b_without_instances_fails_on_side_b() {
    let a = set("cup", vec![inst(1, 0.5, obj(0))]);
    let b = set("bottle", vec![]);
    assert_eq!(no_objects(&a, &b), no_obj(Side::B, &["bottle"]));
}

#[test]
fn both_without_instances_fails_on_both() {
    let a = set("cup", vec![]);
    let b = set("bottle", vec![]);
    assert_eq!(no_objects(&a, &b), no_obj(Side::Both, &["cup", "bottle"]));
}

/// A has instances, but all have 0 foreground pixels -> no object on A.
#[test]
fn a_with_only_zero_pixel_instances_fails_on_side_a() {
    let a = set(
        "cup",
        vec![
            inst(1, 0.9, empty_mask(W, H)),
            inst(2, 0.8, empty_mask(W, H)),
        ],
    );
    let b = set("bottle", vec![inst(3, 0.5, obj(0))]);
    assert_eq!(no_objects(&a, &b), no_obj(Side::A, &["cup"]));
}

/// Same for BestConfidence: B only 0-px -> NoObjects on B.
#[test]
fn best_confidence_with_only_zero_pixel_instances_fails() {
    let a = set("cup", vec![inst(1, 0.5, obj(0))]);
    let b = set("bottle", vec![inst(2, 0.9, empty_mask(W, H))]);
    let err = compare(&a, &b, &cfg(Pairing::BestConfidence)).expect_err("B has no object");
    assert_eq!(err, no_obj(Side::B, &["bottle"]));
}

/// Display names the side as a word: "A" / "B" / "both".
/// (Labels "cup" / "bottle" contain no standalone "A"/"B" word.)
#[test]
fn no_objects_display_names_the_side() {
    let msg_a = no_obj(Side::A, &["cup"]).to_string();
    assert!(has_word(&msg_a, "A"), "{msg_a:?} should name side A");
    assert!(!has_word(&msg_a, "B"), "{msg_a:?} should not name side B");

    let msg_b = no_obj(Side::B, &["bottle"]).to_string();
    assert!(has_word(&msg_b, "B"), "{msg_b:?} should name side B");
    assert!(!has_word(&msg_b, "A"), "{msg_b:?} should not name side A");

    let msg_both = no_obj(Side::Both, &["cup", "bottle"]).to_string();
    assert!(has_word(&msg_both, "both"), "{msg_both:?} should say both");
}

/// Display names side and MaskSet label(s) of the error compare() returns.
#[test]
fn no_objects_display_names_side_and_label() {
    // A empty -> side A, label "cup".
    let a = set("cup", vec![]);
    let b = set("bottle", vec![inst(1, 0.5, obj(0))]);
    let msg = no_objects(&a, &b).to_string();
    assert!(has_word(&msg, "A"), "{msg:?} should name side A");
    assert!(msg.contains("cup"), "{msg:?} should name label \"cup\"");

    // B empty -> side B, label "bottle".
    let a = set("cup", vec![inst(1, 0.5, obj(0))]);
    let b = set("bottle", vec![]);
    let msg = no_objects(&a, &b).to_string();
    assert!(has_word(&msg, "B"), "{msg:?} should name side B");
    assert!(
        msg.contains("bottle"),
        "{msg:?} should name label \"bottle\""
    );

    // Both empty -> "both", both labels.
    let a = set("cup", vec![]);
    let b = set("bottle", vec![]);
    let msg = no_objects(&a, &b).to_string();
    assert!(has_word(&msg, "both"), "{msg:?} should say both");
    assert!(
        msg.contains("cup") && msg.contains("bottle"),
        "{msg:?} should name both labels"
    );
}

// ---- FAILED: SizeMismatch -------------------------------------------------

/// Same size is required only when non_overlap (pixel-wise XOR) is selected.
/// non_overlap selected, A is 10x10, B is 8x6 -> SizeMismatch { a: (10, 10), b: (8, 6) } (w, h).
#[test]
fn different_mask_sizes_fail_when_non_overlap_selected() {
    let a = set("A", vec![inst(1, 0.5, rect_mask(10, 10, 0, 1, 0, 1))]);
    let b = set("B", vec![inst(2, 0.5, rect_mask(8, 6, 0, 1, 0, 1))]);
    let err = compare(&a, &b, &cfg_non_overlap()).expect_err("size mismatch");
    assert_eq!(
        err,
        CompareError::SizeMismatch {
            a: (10, 10),
            b: (8, 6)
        }
    );
}

/// Only centroid selected -> different sizes are fine (centroids are absolute
/// pixel coordinates in each mask; "same object in two images" case).
/// A 64x80: x 10..=19, y 20..=29 -> (14.5, 24.5)
/// B 32x40: x 0..=3,   y 0..=1   -> (1.5, 0.5)
/// dx = 1.5 - 14.5 = -13, dy = 0.5 - 24.5 = -24,
/// distance = sqrt(13^2 + 24^2) = sqrt(169 + 576) = sqrt(745) ≈ 27.2946881
#[test]
fn centroid_only_works_across_mask_sizes() {
    let a = set("A", vec![inst(1, 0.5, rect_mask(64, 80, 10, 19, 20, 29))]);
    let b = set("B", vec![inst(2, 0.5, rect_mask(32, 40, 0, 3, 0, 1))]);
    let out = compare(&a, &b, &cfg(Pairing::AllPairs)).expect("centroid only: sizes may differ");
    assert_eq!(ids(&out), vec![(1, 2)]);
    let d = out[0].centroid.as_ref().expect("centroid selected -> Some");
    let eps = 1e-9;
    assert!(
        (d.a.x - 14.5).abs() < eps && (d.a.y - 24.5).abs() < eps,
        "a = {:?}",
        d.a
    );
    assert!(
        (d.b.x - 1.5).abs() < eps && (d.b.y - 0.5).abs() < eps,
        "b = {:?}",
        d.b
    );
    assert!((d.dx - -13.0).abs() < eps, "dx = {}", d.dx);
    assert!((d.dy - -24.0).abs() < eps, "dy = {}", d.dy);
    assert!(
        (d.distance - 745f64.sqrt()).abs() < eps,
        "distance = {}",
        d.distance
    );
    assert_eq!(out[0].non_overlap_pixels, None);
}

// ---- check order ----------------------------------------------------------

/// All metrics off AND A empty -> NoMetricSelected wins (config checked first).
#[test]
fn no_metric_selected_checked_before_no_objects() {
    let a = set("A", vec![]);
    let b = set("B", vec![inst(1, 0.5, obj(0))]);
    let off = CompareConfig {
        metrics: Metrics {
            centroid: false,
            boundary: false,
            non_overlap: false,
        },
        pairing: Pairing::AllPairs,
    };
    assert_eq!(
        compare(&a, &b, &off).expect_err("config error"),
        CompareError::NoMetricSelected
    );
}

/// non_overlap selected (so sizes matter), A only has a 0-px 10x10 instance
/// AND B is 8x6 -> NoObjects { A } wins (0-px instances dropped first, then
/// no object on A, before any size check).
#[test]
fn no_objects_checked_before_size_mismatch() {
    let a = set("A", vec![inst(1, 0.9, empty_mask(10, 10))]);
    let b = set("B", vec![inst(2, 0.5, rect_mask(8, 6, 0, 1, 0, 1))]);
    assert_eq!(
        compare(&a, &b, &cfg_non_overlap()).expect_err("no object on A"),
        no_obj(Side::A, &["A"])
    );
}

/// A 0x0 mask is valid but has no object -> NoObjects (not SizeMismatch).
#[test]
fn zero_by_zero_mask_is_no_object() {
    let a = set(
        "A",
        vec![inst(
            1,
            0.9,
            Mask::from_mono8(0, 0, &[]).expect("0x0 is valid"),
        )],
    );
    let b = set("B", vec![inst(2, 0.5, obj(0))]);
    assert_eq!(
        compare(&a, &b, &cfg(Pairing::AllPairs)).expect_err("no object on A"),
        no_obj(Side::A, &["A"])
    );
}

// ---- Mask::from_mono8 -----------------------------------------------------

/// 3x4 needs 3*4 = 12 bytes.
#[test]
fn from_mono8_rejects_wrong_length() {
    assert_eq!(
        Mask::from_mono8(3, 4, &[0u8; 11]).unwrap_err(),
        MaskError::DataLength {
            expected: 12,
            actual: 11
        }
    );
    assert_eq!(
        Mask::from_mono8(3, 4, &[0u8; 13]).unwrap_err(),
        MaskError::DataLength {
            expected: 12,
            actual: 13
        }
    );
}

#[test]
fn zero_by_zero_mask_is_valid_and_empty() {
    let m = Mask::from_mono8(0, 0, &[]).expect("0x0 is valid");
    assert_eq!(m.width(), 0);
    assert_eq!(m.height(), 0);
    assert_eq!(m.pixel_count(), 0);
}

// ---- std::error::Error ----------------------------------------------------

fn boxed_mask_error() -> Result<Mask, Box<dyn std::error::Error>> {
    Ok(Mask::from_mono8(2, 2, &[0u8; 3])?)
}

fn boxed_compare_error() -> Result<Vec<Comparison>, Box<dyn std::error::Error>> {
    let a = set("A", vec![]);
    let b = set("B", vec![inst(1, 0.5, obj(0))]);
    Ok(compare(&a, &b, &cfg(Pairing::AllPairs))?)
}

/// Both error types convert into Box<dyn Error> via `?` and have a message.
#[test]
fn errors_work_as_boxed_std_errors() {
    let e = boxed_mask_error().expect_err("2x2 needs 4 bytes");
    assert!(!e.to_string().is_empty());

    let e = boxed_compare_error().expect_err("no object on A");
    assert!(!e.to_string().is_empty());
}
