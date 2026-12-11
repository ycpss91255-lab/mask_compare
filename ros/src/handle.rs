use mask_compare_core::{compare, CompareConfig, CompareError, Comparison, MaskSet, Side};
use ros_env::vision_interfaces::msg::{MaskComparisonArray, SegmentationResult};

use crate::convert::{to_mask_comparison, to_mask_set, InputPort, Skipped};

#[derive(Debug)]
pub enum Outcome {
    Publish {
        msg: MaskComparisonArray,
        skipped: Vec<Skipped>,
    },
    Failed {
        detail: String,
        skipped: Vec<Skipped>,
    },
}

pub fn handle(
    target: &SegmentationResult,
    reference: &SegmentationResult,
    cfg: &CompareConfig,
) -> Outcome {
    let (set_a, mut skipped) = to_mask_set(InputPort::Target, target);
    let (set_b, skipped_b) = to_mask_set(InputPort::Reference, reference);
    skipped.extend(skipped_b);

    let comparisons = match compare(&set_a, &set_b, cfg) {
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

pub fn skipped_detail(skipped: &[Skipped]) -> String {
    skipped
        .iter()
        .map(Skipped::to_string)
        .collect::<Vec<_>>()
        .join("; ")
}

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
        other => other.to_string(),
    };
    if skipped.is_empty() {
        reason
    } else {
        format!("{reason}; skipped: {}", skipped_detail(skipped))
    }
}
