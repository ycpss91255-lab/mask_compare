//! Boundary measures: Hausdorff distance between boundary pixel sets and the
//! nearest gap between foreground sets. Distances are between pixel centers,
//! computed exactly as squared integers and square-rooted once.
//!
//! Needs no common mask size, so it also works across two images.
//! Brute force: O(|A| * |B|) per pair.

use crate::{BoundaryDistance, Mask};

/// Pixel center `(x, y)`.
type Px = (u64, u64);

/// Both boundary measures of one (A, B) pair. Both masks must have at least
/// one foreground pixel (0-pixel instances are not objects).
pub(crate) fn boundary_distance(a: &Mask, b: &Mask) -> BoundaryDistance {
    let (ba, bb) = (a.boundary_points(), b.boundary_points());
    let hausdorff_sq = directed_hausdorff_sq(&ba, &bb).max(directed_hausdorff_sq(&bb, &ba));
    let gap_sq = min_dist_sq(&a.foreground_points(), &b.foreground_points());
    BoundaryDistance {
        hausdorff: (hausdorff_sq as f64).sqrt(),
        gap: (gap_sq as f64).sqrt(),
    }
}

/// Squared Euclidean distance between two pixel centers.
fn dist_sq(p: Px, q: Px) -> u64 {
    let (dx, dy) = (p.0.abs_diff(q.0), p.1.abs_diff(q.1));
    dx * dx + dy * dy
}

/// Min squared distance from `p` to any point of `set` (non-empty).
fn nearest_sq(p: Px, set: &[Px]) -> u64 {
    set.iter().map(|&q| dist_sq(p, q)).min().unwrap_or(u64::MAX)
}

/// Max over `from` of the nearest squared distance into `to`.
fn directed_hausdorff_sq(from: &[Px], to: &[Px]) -> u64 {
    from.iter().map(|&p| nearest_sq(p, to)).max().unwrap_or(0)
}

/// Min squared distance between any point of `a` and any point of `b`.
fn min_dist_sq(a: &[Px], b: &[Px]) -> u64 {
    a.iter()
        .map(|&p| nearest_sq(p, b))
        .min()
        .unwrap_or(u64::MAX)
}
