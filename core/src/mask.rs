use crate::Point;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Mask {
    width: u32,
    height: u32,
    data: Vec<bool>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MaskError {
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
    pub fn from_mono8(width: u32, height: u32, data: &[u8]) -> Result<Mask, MaskError> {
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

    pub fn width(&self) -> u32 {
        self.width
    }

    pub fn height(&self) -> u32 {
        self.height
    }

    pub fn pixel_count(&self) -> u64 {
        self.data.iter().filter(|&&v| v).count() as u64
    }

    fn foreground(&self) -> impl Iterator<Item = (u64, u64)> + '_ {
        let w = self.width as usize;
        self.data
            .iter()
            .enumerate()
            .filter(|&(_, &v)| v)
            .map(move |(i, _)| ((i % w) as u64, (i / w) as u64))
    }

    pub(crate) fn foreground_points(&self) -> Vec<(u64, u64)> {
        self.foreground().collect()
    }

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

    pub(crate) fn size(&self) -> (u32, u32) {
        (self.width, self.height)
    }

    pub(crate) fn overlap(&self, other: &Mask) -> u64 {
        debug_assert_eq!(self.size(), other.size(), "overlap needs equal mask sizes");
        self.data
            .iter()
            .zip(&other.data)
            .filter(|&(&a, &b)| a && b)
            .count() as u64
    }
}
