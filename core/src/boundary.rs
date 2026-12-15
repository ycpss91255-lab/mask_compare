use crate::{BoundaryDistance, Mask};

type Px = (u64, u64);

pub(crate) fn boundary_distance(a: &Mask, b: &Mask) -> BoundaryDistance {
    let (ba, bb) = (a.boundary_points(), b.boundary_points());
    let hausdorff_sq = directed_hausdorff_sq(&ba, &bb).max(directed_hausdorff_sq(&bb, &ba));
    let gap_sq = if intersects(&a.foreground_points(), &b.foreground_points()) {
        0
    } else {
        min_dist_sq(&ba, &bb)
    };
    BoundaryDistance {
        hausdorff: (hausdorff_sq as f64).sqrt(),
        gap: (gap_sq as f64).sqrt(),
    }
}

fn intersects(mut a: &[Px], mut b: &[Px]) -> bool {
    while let ([(ax, ay), rest_a @ ..], [(bx, by), rest_b @ ..]) = (a, b) {
        match (ay, ax).cmp(&(by, bx)) {
            std::cmp::Ordering::Less => a = rest_a,
            std::cmp::Ordering::Greater => b = rest_b,
            std::cmp::Ordering::Equal => return true,
        }
    }
    false
}

fn dist_sq(p: Px, q: Px) -> u64 {
    let (dx, dy) = (p.0.abs_diff(q.0), p.1.abs_diff(q.1));
    dx * dx + dy * dy
}

fn nearest_sq(p: Px, set: &[Px]) -> u64 {
    set.iter().map(|&q| dist_sq(p, q)).min().unwrap_or(u64::MAX)
}

fn directed_hausdorff_sq(from: &[Px], to: &[Px]) -> u64 {
    from.iter().map(|&p| nearest_sq(p, to)).max().unwrap_or(0)
}

fn min_dist_sq(a: &[Px], b: &[Px]) -> u64 {
    a.iter()
        .map(|&p| nearest_sq(p, b))
        .min()
        .unwrap_or(u64::MAX)
}
