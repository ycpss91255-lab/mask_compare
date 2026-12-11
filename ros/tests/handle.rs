use mask_compare_core::{CompareConfig, Metrics, Pairing};
use mask_compare_ros::convert::{InputPort, MaskConvertError, Skipped};
use mask_compare_ros::handle::{handle, skipped_detail, Outcome};
use ros_env::vision_interfaces::msg::{
    Instance, MaskComparisonArray, RequestHeader, SegmentationResult,
};

fn mask_with(id: u32, confidence: f32, w: u32, h: u32, fg: &[(u32, u32)]) -> Instance {
    let mut data = vec![0u8; (w * h) as usize];
    for &(x, y) in fg {
        data[(y * w + x) as usize] = 255;
    }
    let mut mask = Instance::default().mask;
    mask.encoding = "mono8".to_string();
    mask.width = w;
    mask.height = h;
    mask.step = w;
    mask.data = data;
    Instance {
        instance_id: id,
        confidence,
        mask,
        ..Default::default()
    }
}

fn dot(id: u32, confidence: f32, x: u32, y: u32) -> Instance {
    mask_with(id, confidence, 4, 4, &[(x, y)])
}

fn blank(id: u32) -> Instance {
    mask_with(id, 0.5, 4, 4, &[])
}

fn rgb8(id: u32, confidence: f32) -> Instance {
    let mut i = dot(id, confidence, 0, 0);
    i.mask.encoding = "rgb8".to_string();
    i.mask.step = 12;
    i.mask.data = vec![0; 48];
    i
}

fn header(request_id: &str, sec: i32, nanosec: u32, frame_id: &str) -> RequestHeader {
    let mut h = RequestHeader {
        request_id: request_id.to_string(),
        frame_id: frame_id.to_string(),
        ..Default::default()
    };
    h.stamp.sec = sec;
    h.stamp.nanosec = nanosec;
    h
}

fn result(prompt_name: &str, h: RequestHeader, instances: Vec<Instance>) -> SegmentationResult {
    SegmentationResult {
        header: h,
        prompt_name: prompt_name.to_string(),
        instances,
    }
}

fn target(instances: Vec<Instance>) -> SegmentationResult {
    result("A", header("r1", 11, 22, "cam_optical_frame"), instances)
}

fn reference(instances: Vec<Instance>) -> SegmentationResult {
    result("B", header("r1", 99, 0, "other_frame"), instances)
}

fn cfg(pairing: Pairing) -> CompareConfig {
    CompareConfig {
        metrics: Metrics {
            centroid: true,
            boundary: true,
            non_overlap: true,
        },
        pairing,
    }
}

fn published(o: Outcome) -> (MaskComparisonArray, Vec<Skipped>) {
    match o {
        Outcome::Publish { msg, skipped } => (msg, skipped),
        other => panic!("expected Publish, got {other:?}"),
    }
}

fn failed(o: Outcome) -> (String, Vec<Skipped>) {
    match o {
        Outcome::Failed { detail, skipped } => (detail, skipped),
        other => panic!("expected Failed, got {other:?}"),
    }
}

fn pairs(msg: &MaskComparisonArray) -> Vec<(u32, u32)> {
    msg.comparisons
        .iter()
        .map(|c| (c.instance_id_a, c.instance_id_b))
        .collect()
}

#[test]
fn the_output_header_is_the_targets() {
    let (msg, _) = published(handle(
        &target(vec![dot(1, 0.9, 0, 0)]),
        &reference(vec![dot(7, 0.9, 3, 0)]),
        &cfg(Pairing::AllPairs),
    ));
    assert_eq!(msg.header.request_id, "r1");
    assert_eq!((msg.header.stamp.sec, msg.header.stamp.nanosec), (11, 22));
    assert_eq!(msg.header.frame_id, "cam_optical_frame");
}

#[test]
fn all_pairs_is_every_target_object_with_every_reference_object_a_outer() {
    let (msg, skipped) = published(handle(
        &target(vec![dot(1, 0.9, 0, 0), dot(2, 0.8, 1, 1)]),
        &reference(vec![
            dot(7, 0.9, 3, 0),
            dot(8, 0.5, 3, 3),
            dot(9, 0.1, 2, 2),
        ]),
        &cfg(Pairing::AllPairs),
    ));
    assert!(skipped.is_empty(), "{skipped:?}");
    assert_eq!(
        pairs(&msg),
        vec![(1, 7), (1, 8), (1, 9), (2, 7), (2, 8), (2, 9)]
    );
    for c in &msg.comparisons {
        assert_eq!(
            (c.prompt_name_a.as_str(), c.prompt_name_b.as_str()),
            ("A", "B")
        );
    }
}

#[test]
fn the_comparison_values_come_from_the_core() {
    let (msg, _) = published(handle(
        &target(vec![dot(1, 0.9, 0, 0)]),
        &reference(vec![dot(7, 0.9, 3, 0)]),
        &cfg(Pairing::AllPairs),
    ));
    let c = &msg.comparisons[0];
    assert_eq!(
        (c.centroid_a.x, c.centroid_a.y, c.centroid_a.z),
        (0.0, 0.0, 0.0)
    );
    assert_eq!((c.centroid_b.x, c.centroid_b.y), (3.0, 0.0));
    assert_eq!(
        (c.centroid_dx, c.centroid_dy, c.centroid_distance),
        (3.0, 0.0, 3.0)
    );
    assert_eq!(c.boundary_gap, 3.0);
    assert_eq!((c.overlap_pixels, c.non_overlap_pixels), (0, 2));
    assert_eq!((c.a_pixels, c.b_pixels), (1, 1));
}

#[test]
fn best_confidence_compares_the_most_confident_object_of_each_side() {
    let (msg, _) = published(handle(
        &target(vec![dot(1, 0.4, 0, 0), dot(2, 0.8, 1, 1)]),
        &reference(vec![dot(7, 0.3, 3, 0), dot(8, 0.9, 3, 3)]),
        &cfg(Pairing::BestConfidence),
    ));
    assert_eq!(pairs(&msg), vec![(2, 8)]);
}

#[test]
fn best_confidence_never_picks_a_skipped_instance() {
    let (msg, skipped) = published(handle(
        &target(vec![dot(0, 0.5, 0, 0), rgb8(1, 0.99)]),
        &reference(vec![dot(5, 0.3, 3, 0), dot(6, 0.8, 3, 3)]),
        &cfg(Pairing::BestConfidence),
    ));
    assert_eq!(pairs(&msg), vec![(0, 6)]);
    assert_eq!(skipped.len(), 1, "{skipped:?}");
    assert_eq!(skipped[0].instance_id, 1);
}

#[test]
fn an_invalid_mask_skips_that_instance_and_the_rest_is_still_published() {
    let (msg, skipped) = published(handle(
        &target(vec![dot(1, 0.9, 0, 0), rgb8(2, 0.8), dot(3, 0.7, 1, 1)]),
        &reference(vec![dot(7, 0.9, 3, 0)]),
        &cfg(Pairing::AllPairs),
    ));
    assert_eq!(pairs(&msg), vec![(1, 7), (3, 7)]);
    assert_eq!(
        skipped,
        vec![Skipped {
            side: InputPort::Target,
            instance_id: 2,
            reason: MaskConvertError::Encoding {
                encoding: "rgb8".to_string()
            },
        }]
    );
}

#[test]
fn skips_on_both_sides_are_listed_target_first() {
    let (_, skipped) = published(handle(
        &target(vec![dot(1, 0.9, 0, 0), rgb8(2, 0.8)]),
        &reference(vec![rgb8(6, 0.9), dot(7, 0.9, 3, 0)]),
        &cfg(Pairing::AllPairs),
    ));
    let got: Vec<(InputPort, u32)> = skipped.iter().map(|s| (s.side, s.instance_id)).collect();
    assert_eq!(got, vec![(InputPort::Target, 2), (InputPort::Reference, 6)]);
}

#[test]
fn different_mask_sizes_are_published_with_overlap_minus_one() {
    let (msg, skipped) = published(handle(
        &target(vec![dot(1, 0.9, 0, 0)]),
        &reference(vec![mask_with(7, 0.9, 5, 5, &[(4, 4), (3, 4)])]),
        &cfg(Pairing::AllPairs),
    ));
    assert!(skipped.is_empty());
    let c = &msg.comparisons[0];
    assert_eq!((c.overlap_pixels, c.non_overlap_pixels), (-1, -1));
    assert_eq!((c.a_pixels, c.b_pixels), (1, 2));
    assert!(!c.centroid_dx.is_nan(), "centroid works across sizes");
}

#[test]
fn reference_without_an_object_fails_naming_the_reference() {
    let (detail, skipped) = failed(handle(
        &target(vec![dot(1, 0.9, 0, 0)]),
        &reference(vec![blank(7), blank(8)]),
        &cfg(Pairing::AllPairs),
    ));
    assert!(skipped.is_empty(), "{skipped:?}");
    assert!(detail.contains("reference"), "{detail:?}");
    assert!(
        !detail.contains("target"),
        "{detail:?} blames the target too"
    );
}

#[test]
fn target_without_an_object_fails_naming_the_target() {
    let (detail, _) = failed(handle(
        &target(vec![]),
        &reference(vec![dot(7, 0.9, 3, 0)]),
        &cfg(Pairing::AllPairs),
    ));
    assert!(detail.contains("target"), "{detail:?}");
    assert!(
        !detail.contains("reference"),
        "{detail:?} blames the reference too"
    );
}

#[test]
fn both_sides_without_an_object_fails_naming_both() {
    let (detail, _) = failed(handle(
        &target(vec![blank(1)]),
        &reference(vec![]),
        &cfg(Pairing::AllPairs),
    ));
    assert!(
        detail.contains("target") && detail.contains("reference"),
        "{detail:?}"
    );
}

#[test]
fn a_side_left_empty_by_skipping_fails_and_the_detail_lists_the_skips() {
    let (detail, skipped) = failed(handle(
        &target(vec![rgb8(4, 0.9), rgb8(5, 0.8)]),
        &reference(vec![dot(7, 0.9, 3, 0)]),
        &cfg(Pairing::AllPairs),
    ));
    let ids: Vec<u32> = skipped.iter().map(|s| s.instance_id).collect();
    assert_eq!(ids, vec![4, 5]);
    for want in ["target", "4", "5", "rgb8"] {
        assert!(
            detail.contains(want),
            "{detail:?} does not contain {want:?}"
        );
    }
}

#[test]
fn skipped_detail_is_empty_without_skips() {
    assert_eq!(skipped_detail(&[]), "");
}

#[test]
fn skipped_detail_lists_every_skip_in_order() {
    let skipped = vec![
        Skipped {
            side: InputPort::Target,
            instance_id: 2,
            reason: MaskConvertError::Encoding {
                encoding: "rgb8".to_string(),
            },
        },
        Skipped {
            side: InputPort::Reference,
            instance_id: 6,
            reason: MaskConvertError::DataLength {
                expected: 16,
                actual: 3,
            },
        },
    ];
    let detail = skipped_detail(&skipped);
    let first = skipped[0].to_string();
    let second = skipped[1].to_string();
    let i = detail
        .find(&first)
        .unwrap_or_else(|| panic!("{detail:?} lacks {first:?}"));
    let j = detail
        .find(&second)
        .unwrap_or_else(|| panic!("{detail:?} lacks {second:?}"));
    assert!(i < j, "{detail:?}: not in order");
}

fn only(centroid: bool, boundary: bool, non_overlap: bool) -> CompareConfig {
    CompareConfig {
        metrics: Metrics {
            centroid,
            boundary,
            non_overlap,
        },
        pairing: Pairing::AllPairs,
    }
}

fn different_sizes(cfg: &CompareConfig) -> Outcome {
    handle(
        &target(vec![dot(1, 0.9, 0, 0)]),
        &reference(vec![mask_with(7, 0.9, 5, 5, &[(4, 4), (3, 4)])]),
        cfg,
    )
}

#[test]
fn only_non_overlap_with_different_sizes_publishes_minus_one_and_nan() {
    let (msg, skipped) = published(different_sizes(&only(false, false, true)));
    assert!(skipped.is_empty(), "{skipped:?}");
    assert_eq!(pairs(&msg), vec![(1, 7)]);
    let c = &msg.comparisons[0];
    assert_eq!((c.overlap_pixels, c.non_overlap_pixels), (-1, -1));
    assert_eq!((c.a_pixels, c.b_pixels), (1, 2));
    for (name, v) in [
        ("centroid_a.x", c.centroid_a.x),
        ("centroid_a.y", c.centroid_a.y),
        ("centroid_b.x", c.centroid_b.x),
        ("centroid_b.y", c.centroid_b.y),
        ("centroid_dx", c.centroid_dx),
        ("centroid_dy", c.centroid_dy),
        ("centroid_distance", c.centroid_distance),
        ("boundary_hausdorff", c.boundary_hausdorff),
        ("boundary_gap", c.boundary_gap),
    ] {
        assert!(v.is_nan(), "{name} = {v}, want NaN (metric off)");
    }
}

#[test]
fn boundary_and_non_overlap_without_centroid_with_different_sizes() {
    let (msg, skipped) = published(different_sizes(&only(false, true, true)));
    assert!(skipped.is_empty(), "{skipped:?}");
    let c = &msg.comparisons[0];
    for (name, v) in [
        ("centroid_a.x", c.centroid_a.x),
        ("centroid_b.x", c.centroid_b.x),
        ("centroid_dx", c.centroid_dx),
        ("centroid_dy", c.centroid_dy),
        ("centroid_distance", c.centroid_distance),
    ] {
        assert!(v.is_nan(), "{name} = {v}, want NaN (centroid off)");
    }
    for (name, v) in [
        ("boundary_hausdorff", c.boundary_hausdorff),
        ("boundary_gap", c.boundary_gap),
    ] {
        assert!(
            v.is_finite() && v > 0.0,
            "{name} = {v}, want a positive distance"
        );
    }
    assert_eq!((c.overlap_pixels, c.non_overlap_pixels), (-1, -1));
    assert_eq!((c.a_pixels, c.b_pixels), (1, 2));
}
