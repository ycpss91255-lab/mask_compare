//! Binary mask and per-mask measurements.

use crate::Point;

/// Binary mask, row-major, x = column, y = row, origin top-left.
///
/// Masks carry no image identity: the core never assumes two masks come from
/// the same image, so the same type serves "two objects in one image" and the
/// later "one object in two images" case.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Mask {
    width: u32,
    height: u32,
    /// `width * height` entries, row-major; `true` = foreground.
    data: Vec<bool>,
}

/// Invalid mask input.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MaskError {
    /// `data.len()` is not `width * height`.
    DataLength { expected: usize, actual: usize },
}

impl std::fmt::Display for MaskError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            MaskError::DataLength { expected, actual } => write!(
                f,
                "mono8 mask data has {actual} bytes, expected {expected} (width * height)"
            ),
        }
    }
}

impl std::error::Error for MaskError {}

impl Mask {
    /// Build a mask from mono8 data (`width * height` bytes, row-major).
    /// Any nonzero byte = foreground (vision_interfaces Instance.mask is mono8 0/255).
    pub fn from_mono8(width: u32, height: u32, data: &[u8]) -> Result<Mask, MaskError> {
        // Saturating: w*h may not fit in usize (32-bit targets); then no slice can match.
        let expected = (width as usize).saturating_mul(height as usize);
        if data.len() != expected {
            return Err(MaskError::DataLength {
                expected,
                actual: data.len(),
            });
        }
        Ok(Mask {
            width,
            height,
            data: data.iter().map(|&v| v != 0).collect(),
        })
    }

    /// Width in pixels (number of columns).
    pub fn width(&self) -> u32 {
        self.width
    }

    /// Height in pixels (number of rows).
    pub fn height(&self) -> u32 {
        self.height
    }

    /// Number of foreground pixels.
    pub fn pixel_count(&self) -> u64 {
        self.data.iter().filter(|&&v| v).count() as u64
    }

    /// `(x, y)` of every foreground pixel, in row-major order.
    fn foreground(&self) -> impl Iterator<Item = (u64, u64)> + '_ {
        let w = self.width as usize;
        self.data
            .iter()
            .enumerate()
            .filter(|&(_, &v)| v)
            .map(move |(i, _)| ((i % w) as u64, (i / w) as u64))
    }

    /// `foreground()` collected.
    pub(crate) fn foreground_points(&self) -> Vec<(u64, u64)> {
        self.foreground().collect()
    }

    /// `(x, y)` of every boundary pixel: a foreground pixel with at least one
    /// 4-neighbour that is background or outside the image.
    pub(crate) fn boundary_points(&self) -> Vec<(u64, u64)> {
        let (w, h) = (u64::from(self.width), u64::from(self.height));
        let fg = |x: u64, y: u64| self.data[(y * w + x) as usize];
        self.foreground()
            .filter(|&(x, y)| {
                x == 0
                    || y == 0
                    || x + 1 == w
                    || y + 1 == h
                    || !fg(x - 1, y)
                    || !fg(x + 1, y)
                    || !fg(x, y - 1)
                    || !fg(x, y + 1)
            })
            .collect()
    }

    /// Mean of foreground pixel coordinates (pixel center at the integer index).
    ///
    /// Coordinates are summed exactly in `u64` and divided once. Callers must
    /// pass a mask with at least one foreground pixel (0-pixel instances are
    /// not objects); an empty mask yields NaN.
    pub(crate) fn centroid(&self) -> Point {
        let (mut sx, mut sy, mut n) = (0u64, 0u64, 0u64);
        for (x, y) in self.foreground() {
            sx += x;
            sy += y;
            n += 1;
        }
        let n = n as f64;
        Point {
            x: sx as f64 / n,
            y: sy as f64 / n,
        }
    }

    /// `(width, height)`.
    pub(crate) fn size(&self) -> (u32, u32) {
        (self.width, self.height)
    }

    /// Pixels foreground in exactly one of the two masks (|A XOR B|).
    ///
    /// Pixel-wise, so both masks must have the same size; `compare` checks
    /// this (`SizeMismatch`) before calling. A mismatch here would make `zip`
    /// silently truncate, hence the debug assertion.
    pub(crate) fn non_overlap(&self, other: &Mask) -> u64 {
        debug_assert_eq!(
            self.size(),
            other.size(),
            "non_overlap needs equal mask sizes"
        );
        self.data
            .iter()
            .zip(&other.data)
            .filter(|&(&a, &b)| a != b)
            .count() as u64
    }

    /// Pixels foreground in both masks (|A AND B|). Same-size rule as `non_overlap`.
    pub(crate) fn overlap(&self, other: &Mask) -> u64 {
        debug_assert_eq!(self.size(), other.size(), "overlap needs equal mask sizes");
        self.data
            .iter()
            .zip(&other.data)
            .filter(|&(&a, &b)| a && b)
            .count() as u64
    }
}
