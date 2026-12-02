use fast_image_resize::images::{Image, ImageRef};
use fast_image_resize::{
    FilterType, ImageBufferError, PixelType, ResizeAlg, ResizeError, ResizeOptions, Resizer,
};
use thiserror::Error;

#[derive(Debug, Error, PartialEq, Eq)]
pub enum ScaleError {
    #[error(
        "plane sizes must be non-zero, got source {src_w}x{src_h} and destination {dst_w}x{dst_h}"
    )]
    ZeroDimension {
        src_w: u32,
        src_h: u32,
        dst_w: u32,
        dst_h: u32,
    },
    #[error("plane {width}x{height} has more pixels than fits in memory")]
    PlaneTooLarge { width: u32, height: u32 },
    #[error(
        "chroma divisors must be non-zero, got width divisor {div_w} and height divisor {div_h}"
    )]
    ZeroChromaDivisor { div_w: u32, div_h: u32 },
    #[error("source stride {stride} must equal the plane width {width}; padded rows are rejected because they would need a copy")]
    StrideMismatch { stride: usize, width: u32 },
    #[error("source plane has {len} bytes, {required} are required")]
    SourceTooShort { len: usize, required: usize },
    #[error("source view for {width}x{height} was rejected")]
    SourceView {
        width: u32,
        height: u32,
        source: ImageBufferError,
    },
    #[error("destination buffer for {width}x{height} was rejected")]
    DestinationView {
        width: u32,
        height: u32,
        source: ImageBufferError,
    },
    #[error("resizing {src_w}x{src_h} to {dst_w}x{dst_h} failed")]
    Resize {
        src_w: u32,
        src_h: u32,
        dst_w: u32,
        dst_h: u32,
        source: ResizeError,
    },
}

pub struct PlaneScaler {
    resizer: Resizer,
    options: ResizeOptions,
    src_w: u32,
    src_h: u32,
    dst_w: u32,
    dst_h: u32,
    src_len: usize,
    dst: Vec<u8>,
}

fn plane_len(width: u32, height: u32) -> Result<usize, ScaleError> {
    (width as usize)
        .checked_mul(height as usize)
        .ok_or(ScaleError::PlaneTooLarge { width, height })
}

impl PlaneScaler {
    pub fn new(src_w: u32, src_h: u32, dst_w: u32, dst_h: u32) -> Result<Self, ScaleError> {
        if src_w == 0 || src_h == 0 || dst_w == 0 || dst_h == 0 {
            return Err(ScaleError::ZeroDimension {
                src_w,
                src_h,
                dst_w,
                dst_h,
            });
        }
        let src_len = plane_len(src_w, src_h)?;
        let dst_len = plane_len(dst_w, dst_h)?;
        Ok(Self {
            resizer: Resizer::new(),
            options: ResizeOptions::default()
                .resize_alg(ResizeAlg::Convolution(FilterType::Bilinear)),
            src_w,
            src_h,
            dst_w,
            dst_h,
            src_len,
            dst: vec![0; dst_len],
        })
    }

    pub fn scale(&mut self, src: &[u8], src_stride: usize) -> Result<&[u8], ScaleError> {
        if src_stride != self.src_w as usize {
            return Err(ScaleError::StrideMismatch {
                stride: src_stride,
                width: self.src_w,
            });
        }
        let input = src.get(..self.src_len).ok_or(ScaleError::SourceTooShort {
            len: src.len(),
            required: self.src_len,
        })?;
        let src_image =
            ImageRef::new(self.src_w, self.src_h, input, PixelType::U8).map_err(|source| {
                ScaleError::SourceView {
                    width: self.src_w,
                    height: self.src_h,
                    source,
                }
            })?;
        let mut dst_image = Image::from_slice_u8(
            self.dst_w,
            self.dst_h,
            self.dst.as_mut_slice(),
            PixelType::U8,
        )
        .map_err(|source| ScaleError::DestinationView {
            width: self.dst_w,
            height: self.dst_h,
            source,
        })?;
        self.resizer
            .resize(&src_image, &mut dst_image, &self.options)
            .map_err(|source| ScaleError::Resize {
                src_w: self.src_w,
                src_h: self.src_h,
                dst_w: self.dst_w,
                dst_h: self.dst_h,
                source,
            })?;
        Ok(&self.dst)
    }
}

pub type ScaledFrame<'a> = (&'a [u8], &'a [u8], &'a [u8]);

pub struct FrameScaler {
    y: PlaneScaler,
    u: PlaneScaler,
    v: PlaneScaler,
    luma_stride: usize,
    chroma_stride: usize,
}

impl FrameScaler {
    pub fn new(
        src_w: u32,
        src_h: u32,
        dst_w: u32,
        dst_h: u32,
        chroma_div_w: u32,
        chroma_div_h: u32,
    ) -> Result<Self, ScaleError> {
        if chroma_div_w == 0 || chroma_div_h == 0 {
            return Err(ScaleError::ZeroChromaDivisor {
                div_w: chroma_div_w,
                div_h: chroma_div_h,
            });
        }
        let chroma_src_w = src_w.div_ceil(chroma_div_w);
        let chroma_src_h = src_h.div_ceil(chroma_div_h);
        let chroma_dst_w = dst_w.div_ceil(chroma_div_w);
        let chroma_dst_h = dst_h.div_ceil(chroma_div_h);
        Ok(Self {
            y: PlaneScaler::new(src_w, src_h, dst_w, dst_h)?,
            u: PlaneScaler::new(chroma_src_w, chroma_src_h, chroma_dst_w, chroma_dst_h)?,
            v: PlaneScaler::new(chroma_src_w, chroma_src_h, chroma_dst_w, chroma_dst_h)?,
            luma_stride: src_w as usize,
            chroma_stride: chroma_src_w as usize,
        })
    }

    pub fn scale<'a>(
        &'a mut self,
        y: &[u8],
        u: &[u8],
        v: &[u8],
    ) -> Result<ScaledFrame<'a>, ScaleError> {
        let y = self.y.scale(y, self.luma_stride)?;
        let u = self.u.scale(u, self.chroma_stride)?;
        let v = self.v.scale(v, self.chroma_stride)?;
        Ok((y, u, v))
    }
}

#[cfg(test)]
// Test fixtures index rows and unwrap setup results; a panic there is a failed test.
#[allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)]
mod tests {
    use super::*;

    fn plane(width: usize, height: usize, value: u8) -> Vec<u8> {
        vec![value; width * height]
    }

    #[test]
    fn luma_1080p_to_720p_has_720p_length() -> Result<(), ScaleError> {
        let mut scaler = PlaneScaler::new(1920, 1080, 1280, 720)?;
        let out = scaler.scale(&plane(1920, 1080, 0), 1920)?;
        assert_eq!(out.len(), 1280 * 720);
        Ok(())
    }

    #[test]
    fn chroma_422_960x1080_to_640x720() -> Result<(), ScaleError> {
        let mut scaler = FrameScaler::new(1920, 1080, 1280, 720, 2, 1)?;
        let (_, u, v) = scaler.scale(
            &plane(1920, 1080, 0),
            &plane(960, 1080, 0),
            &plane(960, 1080, 0),
        )?;
        assert_eq!(u.len(), 640 * 720);
        assert_eq!(v.len(), 640 * 720);
        Ok(())
    }

    #[test]
    fn chroma_420_960x540_to_640x360() -> Result<(), ScaleError> {
        let mut scaler = FrameScaler::new(1920, 1080, 1280, 720, 2, 2)?;
        let (_, u, v) = scaler.scale(
            &plane(1920, 1080, 0),
            &plane(960, 540, 0),
            &plane(960, 540, 0),
        )?;
        assert_eq!(u.len(), 640 * 360);
        assert_eq!(v.len(), 640 * 360);
        Ok(())
    }

    #[test]
    fn flat_plane_stays_flat() -> Result<(), ScaleError> {
        let mut scaler = PlaneScaler::new(64, 48, 40, 30)?;
        let out = scaler.scale(&plane(64, 48, 77), 64)?;
        assert!(out.iter().all(|&p| p == 77));
        Ok(())
    }

    #[test]
    fn horizontal_gradient_is_monotonic_per_row() -> Result<(), ScaleError> {
        let (w, h) = (256usize, 8usize);
        let src: Vec<u8> = (0..w * h)
            .map(|i| ((i % w) * 255 / (w - 1)) as u8)
            .collect();
        let dst_w = 97usize;
        let mut scaler = PlaneScaler::new(w as u32, h as u32, dst_w as u32, 5)?;
        let out = scaler.scale(&src, w)?;
        for row in out.chunks_exact(dst_w) {
            assert!(
                row.windows(2).all(|p| p[0] <= p[1]),
                "row not monotonic: {row:?}"
            );
        }
        Ok(())
    }

    #[test]
    fn scale_twice_returns_same_buffer() -> Result<(), ScaleError> {
        let mut scaler = PlaneScaler::new(64, 48, 40, 30)?;
        let src = plane(64, 48, 9);
        let first = scaler.scale(&src, 64)?.as_ptr();
        let second = scaler.scale(&src, 64)?.as_ptr();
        assert_eq!(first, second);
        Ok(())
    }

    #[test]
    fn short_source_names_both_lengths() -> Result<(), ScaleError> {
        let mut scaler = PlaneScaler::new(64, 48, 40, 30)?;
        let src = plane(64, 47, 0);
        let err = scaler.scale(&src, 64).err();
        assert_eq!(
            err,
            Some(ScaleError::SourceTooShort {
                len: 64 * 47,
                required: 64 * 48,
            })
        );
        Ok(())
    }

    #[test]
    fn stride_not_equal_to_width_is_rejected() -> Result<(), ScaleError> {
        let mut scaler = PlaneScaler::new(64, 48, 40, 30)?;
        let src = plane(128, 48, 0);
        let err = scaler.scale(&src, 128).err();
        assert_eq!(
            err,
            Some(ScaleError::StrideMismatch {
                stride: 128,
                width: 64,
            })
        );
        Ok(())
    }

    #[test]
    fn zero_dimension_is_rejected() {
        let err = PlaneScaler::new(0, 48, 40, 30).err();
        assert_eq!(
            err,
            Some(ScaleError::ZeroDimension {
                src_w: 0,
                src_h: 48,
                dst_w: 40,
                dst_h: 30,
            })
        );
    }

    #[test]
    fn zero_chroma_divisor_is_rejected() {
        let err = FrameScaler::new(64, 48, 40, 30, 0, 2).err();
        assert_eq!(
            err,
            Some(ScaleError::ZeroChromaDivisor { div_w: 0, div_h: 2 })
        );
    }
}
