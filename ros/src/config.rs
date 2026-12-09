//! Comparison settings from the node's parameters `metrics.*` and
//! `pairing`. The node declares the parameters (mandatory, no default in
//! code) and hands their values here; every error names the parameter.

use mask_compare_core::{CompareConfig, Metrics, Pairing};

/// The `metrics.*` parameters, in the order [`compare_config`] takes them.
pub const METRIC_PARAMS: [&str; 3] = [
    "metrics.centroid",
    "metrics.boundary",
    "metrics.non_overlap",
];
/// The pairing parameter: `all_pairs` or `best_confidence`.
pub const PAIRING_PARAM: &str = "pairing";

/// Comparison settings from the parameter values. All metrics off, or a
/// pairing other than `all_pairs` / `best_confidence`, is an error.
pub fn compare_config(
    centroid: bool,
    boundary: bool,
    non_overlap: bool,
    pairing: &str,
) -> Result<CompareConfig, String> {
    if !(centroid || boundary || non_overlap) {
        return Err(format!(
            "no metric selected: at least one of {} must be true",
            METRIC_PARAMS.join(", ")
        ));
    }
    let pairing = match pairing {
        "all_pairs" => Pairing::AllPairs,
        "best_confidence" => Pairing::BestConfidence,
        v => {
            return Err(format!(
                "parameter '{PAIRING_PARAM}': invalid value '{v}' (expected all_pairs | best_confidence)"
            ))
        }
    };
    Ok(CompareConfig {
        metrics: Metrics {
            centroid,
            boundary,
            non_overlap,
        },
        pairing,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn all_metrics_on_all_pairs() {
        let cfg = compare_config(true, true, true, "all_pairs").unwrap();
        assert_eq!(
            cfg,
            CompareConfig {
                metrics: Metrics {
                    centroid: true,
                    boundary: true,
                    non_overlap: true,
                },
                pairing: Pairing::AllPairs,
            }
        );
    }

    #[test]
    fn best_confidence() {
        let cfg = compare_config(true, true, true, "best_confidence").unwrap();
        assert_eq!(cfg.pairing, Pairing::BestConfidence);
    }

    #[test]
    fn any_single_metric_on_is_enough() {
        for on in 0..3 {
            let m = [on == 0, on == 1, on == 2];
            let cfg = compare_config(m[0], m[1], m[2], "all_pairs").unwrap();
            assert_eq!(
                [
                    cfg.metrics.centroid,
                    cfg.metrics.boundary,
                    cfg.metrics.non_overlap
                ],
                m
            );
        }
    }

    #[test]
    fn all_metrics_off_names_every_metric() {
        let e = compare_config(false, false, false, "all_pairs").unwrap_err();
        for p in METRIC_PARAMS {
            assert!(e.contains(p), "{e}");
        }
    }

    #[test]
    fn invalid_pairing_names_the_parameter_and_value() {
        for v in ["bogus", "All_Pairs", ""] {
            let e = compare_config(true, true, true, v).unwrap_err();
            assert!(e.contains("'pairing'"), "{e}");
            assert!(e.contains(&format!("'{v}'")), "{e}");
        }
    }

    #[test]
    fn all_metrics_off_is_reported_before_the_pairing() {
        let e = compare_config(false, false, false, "bogus").unwrap_err();
        assert!(e.contains("no metric selected"), "{e}");
    }
}
