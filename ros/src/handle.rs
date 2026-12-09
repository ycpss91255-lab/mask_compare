//! What the node does with one request: a target and a reference
//! SegmentationResult of the same request_id. A pure function, shared by
//! the ONCE path (pipeline_scheduler_step pairs the inputs) and the
//! CONTINUOUS path ([`crate::pairing::Pairer`]).
//!
//! Rules: target = A, reference = B; the output header is the target's
//! (request_id, stamp, frame_id); prompt_name_a / prompt_name_b come from
//! the two results. An instance whose mask is invalid is skipped (listed,
//! not fatal). No object left on a side is a failure naming that side. A
//! and B of different sizes is not a failure: the overlap fields are -1.

use mask_compare_core::{compare, CompareConfig, CompareError, Comparison, MaskSet, Side};
use ros_env::vision_interfaces::msg::{MaskComparisonArray, SegmentationResult};

use crate::convert::{to_mask_comparison, to_mask_set, InputPort, Skipped};

/// The result of one request.
#[derive(Debug)]
pub enum Outcome {
    /// Publish `msg` (one MaskComparisonArray for the request). `skipped`:
    /// instances left out because their mask was invalid (ONCE reports
    /// DONE with [`skipped_detail`] when it is not empty).
    Publish {
        msg: MaskComparisonArray,
        skipped: Vec<Skipped>,
    },
    /// Do not publish; ONCE reports FAILED with `detail`, which names the
    /// side(s) without an object (target / reference) and lists the
    /// skipped instances, if any.
    Failed {
        detail: String,
        skipped: Vec<Skipped>,
    },
}

/// Compare `target` (A) with `reference` (B) as configured by `cfg`.
pub fn handle(
    target: &SegmentationResult,
    reference: &SegmentationResult,
    cfg: &CompareConfig,
) -> Outcome {
    let (set_a, mut skipped) = to_mask_set(InputPort::Target, target);
    let (set_b, skipped_b) = to_mask_set(InputPort::Reference, reference);
    skipped.extend(skipped_b);

    let comparisons = match compare(&set_a, &set_b, cfg) {
        // Different mask sizes: only the pixel-wise metric is left out
        // (overlap fields -1); everything else is still compared.
        Err(CompareError::SizeMismatch { .. }) => compare_across_sizes(&set_a, &set_b, cfg),
        other => other,
    };
    match comparisons {
        Ok(cs) => Outcome::Publish {
            msg: MaskComparisonArray {
                header: target.header.clone(),
                comparisons: cs
                    .iter()
                    .map(|c| to_mask_comparison(c, &target.prompt_name, &reference.prompt_name))
                    .collect(),
            },
            skipped,
        },
        Err(e) => Outcome::Failed {
            detail: failure_detail(&e, &skipped),
            skipped,
        },
    }
}

/// The skipped instances as one detail string ("" when there are none):
/// every entry's Display text (side, instance_id, reason), in order.
pub fn skipped_detail(skipped: &[Skipped]) -> String {
    skipped
        .iter()
        .map(Skipped::to_string)
        .collect::<Vec<_>>()
        .join("; ")
}

/// `cfg` without the non-overlap metric; centroid stands in when nothing
/// else would be left (the caller drops it again).
fn without_overlap(cfg: &CompareConfig) -> (CompareConfig, bool) {
    let mut cfg = cfg.clone();
    cfg.metrics.non_overlap = false;
    let stand_in = !cfg.metrics.boundary && !cfg.metrics.centroid;
    if stand_in {
        cfg.metrics.centroid = true;
    }
    (cfg, stand_in)
}

fn compare_across_sizes(
    a: &MaskSet,
    b: &MaskSet,
    cfg: &CompareConfig,
) -> Result<Vec<Comparison>, CompareError> {
    let (cfg, stand_in) = without_overlap(cfg);
    let mut comparisons = compare(a, b, &cfg)?;
    if stand_in {
        comparisons.iter_mut().for_each(|c| c.centroid = None);
    }
    Ok(comparisons)
}

/// FAILED detail: the side(s) without an object, then the skipped instances.
fn failure_detail(e: &CompareError, skipped: &[Skipped]) -> String {
    let reason = match e {
        CompareError::NoObjects { side, .. } => {
            let side = match side {
                Side::A => "target",
                Side::B => "reference",
                Side::Both => "target and reference",
            };
            format!("no object on {side}")
        }
        // Not reached: sizes are handled above and the node's settings
        // always select a metric.
        other => other.to_string(),
    };
    if skipped.is_empty() {
        reason
    } else {
        format!("{reason}; skipped: {}", skipped_detail(skipped))
    }
}
