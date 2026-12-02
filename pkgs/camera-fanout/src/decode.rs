use thiserror::Error;
use turbojpeg::{Decompressor, Subsamp};

use crate::pack::Subsampling;

#[derive(Debug, Error)]
pub enum DecodeError {
    #[error("TurboJPEG decompressor could not be created: {source}")]
    DecompressorInit { source: turbojpeg::Error },
    #[error("decoder dimensions {width}x{height} must both be non-zero")]
    ZeroSize { width: u32, height: u32 },
    #[error("YUV plane sizes for {width}x{height} overflow usize")]
    PlaneSizeOverflow { width: usize, height: usize },
    #[error("JPEG header could not be read from {len} bytes: {source}")]
    Header {
        len: usize,
        source: turbojpeg::Error,
    },
    #[error("JPEG subsampling is {found:?}; only 4:2:2 and 4:2:0 are supported")]
    UnsupportedSubsampling { found: Subsamp },
    #[error("JPEG is {found_width}x{found_height}, decoder was built for {width}x{height}")]
    SizeMismatch {
        width: usize,
        height: usize,
        found_width: usize,
        found_height: usize,
    },
    #[error("TurboJPEG failed to decode a {width}x{height} frame: {source}")]
    Decompress {
        width: usize,
        height: usize,
        source: turbojpeg::Error,
    },
    #[error("plane range {start}..{end} lies outside the {buffer_len}-byte frame buffer")]
    PlaneOutOfRange {
        start: usize,
        end: usize,
        buffer_len: usize,
    },
}

#[derive(Debug)]
pub struct DecodedFrame<'a> {
    pub y: &'a [u8],
    pub u: &'a [u8],
    pub v: &'a [u8],
    pub width: usize,
    pub height: usize,
    pub y_stride: usize,
    pub uv_stride: usize,
    pub subsampling: Subsampling,
}

#[derive(Clone, Copy, Debug)]
struct Layout {
    subsampling: Subsampling,
    uv_stride: usize,
    u_start: usize,
    v_start: usize,
    total: usize,
}

pub struct Decoder {
    decompressor: Decompressor,
    width: usize,
    height: usize,
    layout: Option<Layout>,
    buf: Vec<u8>,
}

impl Decoder {
    pub fn new(width: u32, height: u32) -> Result<Self, DecodeError> {
        if width == 0 || height == 0 {
            return Err(DecodeError::ZeroSize { width, height });
        }
        let decompressor =
            Decompressor::new().map_err(|source| DecodeError::DecompressorInit { source })?;
        Ok(Self {
            decompressor,
            width: width as usize,
            height: height as usize,
            layout: None,
            buf: Vec::new(),
        })
    }

    pub fn decode(&mut self, jpeg: &[u8]) -> Result<DecodedFrame<'_>, DecodeError> {
        let header = self
            .decompressor
            .read_header(jpeg)
            .map_err(|source| DecodeError::Header {
                len: jpeg.len(),
                source,
            })?;
        let subsampling = match header.subsamp {
            Subsamp::Sub2x1 => Subsampling::S422,
            Subsamp::Sub2x2 => Subsampling::S420,
            found => return Err(DecodeError::UnsupportedSubsampling { found }),
        };
        if header.width != self.width || header.height != self.height {
            return Err(DecodeError::SizeMismatch {
                width: self.width,
                height: self.height,
                found_width: header.width,
                found_height: header.height,
            });
        }

        let layout = match self.layout {
            Some(layout) if layout.subsampling == subsampling => layout,
            _ => {
                let layout = Layout::new(self.width, self.height, subsampling, header.subsamp)?;
                self.buf = vec![0; layout.total];
                self.layout = Some(layout);
                layout
            }
        };

        self.decompressor
            .decompress_to_yuv(
                jpeg,
                turbojpeg::YuvImage {
                    pixels: self.buf.as_mut_slice(),
                    width: self.width,
                    align: 1,
                    height: self.height,
                    subsamp: header.subsamp,
                },
            )
            .map_err(|source| DecodeError::Decompress {
                width: self.width,
                height: self.height,
                source,
            })?;

        let y = plane(&self.buf, 0, layout.u_start)?;
        let u = plane(&self.buf, layout.u_start, layout.v_start)?;
        let v = plane(&self.buf, layout.v_start, layout.total)?;
        Ok(DecodedFrame {
            y,
            u,
            v,
            width: self.width,
            height: self.height,
            y_stride: self.width,
            uv_stride: layout.uv_stride,
            subsampling,
        })
    }
}

impl Layout {
    fn new(
        width: usize,
        height: usize,
        subsampling: Subsampling,
        turbo: Subsamp,
    ) -> Result<Self, DecodeError> {
        let overflow = || DecodeError::PlaneSizeOverflow { width, height };
        let uv_stride = width.div_ceil(turbo.width());
        let uv_rows = height.div_ceil(turbo.height());
        let u_start = width.checked_mul(height).ok_or_else(overflow)?;
        let uv_len = uv_stride.checked_mul(uv_rows).ok_or_else(overflow)?;
        let v_start = u_start.checked_add(uv_len).ok_or_else(overflow)?;
        let total = v_start.checked_add(uv_len).ok_or_else(overflow)?;
        Ok(Self {
            subsampling,
            uv_stride,
            u_start,
            v_start,
            total,
        })
    }
}

fn plane(buf: &[u8], start: usize, end: usize) -> Result<&[u8], DecodeError> {
    buf.get(start..end).ok_or(DecodeError::PlaneOutOfRange {
        start,
        end,
        buffer_len: buf.len(),
    })
}

#[cfg(test)]
// Test fixtures panic on bad setup by design, and index/size math is on known-small test data.
#[allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)]
mod tests {
    use super::*;
    use turbojpeg::{Compressor, Image, PixelFormat};

    fn pattern_rgb(width: usize, height: usize) -> Vec<u8> {
        let mut rgb = Vec::with_capacity(width * height * 3);
        for y in 0..height {
            for x in 0..width {
                rgb.push((x * 255 / (width - 1)) as u8);
                rgb.push((y * 255 / (height - 1)) as u8);
                rgb.push(((x + y) & 0xff) as u8);
            }
        }
        rgb
    }

    fn encode(rgb: &[u8], width: usize, height: usize, subsamp: Subsamp) -> Vec<u8> {
        let mut compressor = Compressor::new().unwrap();
        compressor.set_quality(90).unwrap();
        compressor.set_subsamp(subsamp).unwrap();
        compressor
            .compress_to_vec(Image {
                pixels: rgb,
                width,
                pitch: width * 3,
                height,
                format: PixelFormat::RGB,
            })
            .unwrap()
    }

    fn chroma_len(width: usize, height: usize, sub: Subsampling) -> usize {
        match sub {
            Subsampling::S422 => (width / 2) * height,
            Subsampling::S420 => (width / 2) * (height / 2),
        }
    }

    fn check_planes(width: usize, height: usize, subsamp: Subsamp, sub: Subsampling) {
        let rgb = pattern_rgb(width, height);
        let jpeg = encode(&rgb, width, height, subsamp);
        let mut decoder = Decoder::new(width as u32, height as u32).unwrap();
        let frame = decoder.decode(&jpeg).unwrap();
        assert_eq!(frame.subsampling, sub);
        assert_eq!((frame.width, frame.height), (width, height));
        assert_eq!(frame.y_stride, width);
        assert_eq!(frame.uv_stride, width / 2);
        assert_eq!(frame.y.len(), width * height, "Y plane length");
        assert_eq!(
            frame.u.len(),
            chroma_len(width, height, sub),
            "U plane length"
        );
        assert_eq!(
            frame.v.len(),
            chroma_len(width, height, sub),
            "V plane length"
        );
    }

    #[test]
    fn planes_422_at_64x48() {
        check_planes(64, 48, Subsamp::Sub2x1, Subsampling::S422);
    }

    #[test]
    fn planes_420_at_64x48() {
        check_planes(64, 48, Subsamp::Sub2x2, Subsampling::S420);
    }

    #[test]
    fn planes_422_at_1920x1080() {
        check_planes(1920, 1080, Subsamp::Sub2x1, Subsampling::S422);
    }

    #[test]
    fn planes_420_at_1920x1080() {
        check_planes(1920, 1080, Subsamp::Sub2x2, Subsampling::S420);
    }

    #[test]
    fn flat_grey_decodes_to_expected_luma() {
        let (width, height) = (64, 48);
        let rgb = vec![128u8; width * height * 3];
        let jpeg = encode(&rgb, width, height, Subsamp::Sub2x2);
        let mut decoder = Decoder::new(width as u32, height as u32).unwrap();
        let frame = decoder.decode(&jpeg).unwrap();
        for (i, &y) in frame.y.iter().enumerate() {
            assert!(
                (126..=130).contains(&y),
                "pixel {i} has luma {y}, expected 128 +/- 2"
            );
        }
    }

    #[test]
    fn same_subsampling_reuses_storage() {
        let (width, height) = (64, 48);
        let jpeg = encode(&pattern_rgb(width, height), width, height, Subsamp::Sub2x1);
        let mut decoder = Decoder::new(width as u32, height as u32).unwrap();
        let first = decoder.decode(&jpeg).unwrap().y.as_ptr();
        let second = decoder.decode(&jpeg).unwrap().y.as_ptr();
        assert_eq!(first, second);
    }

    #[test]
    fn subsampling_change_resizes_planes() {
        let (width, height) = (64, 48);
        let rgb = pattern_rgb(width, height);
        let jpeg_422 = encode(&rgb, width, height, Subsamp::Sub2x1);
        let jpeg_420 = encode(&rgb, width, height, Subsamp::Sub2x2);
        let mut decoder = Decoder::new(width as u32, height as u32).unwrap();
        let frame = decoder.decode(&jpeg_422).unwrap();
        assert_eq!(frame.u.len(), chroma_len(width, height, Subsampling::S422));
        let frame = decoder.decode(&jpeg_420).unwrap();
        assert_eq!(frame.subsampling, Subsampling::S420);
        assert_eq!(frame.u.len(), chroma_len(width, height, Subsampling::S420));
        assert_eq!(frame.v.len(), chroma_len(width, height, Subsampling::S420));
    }

    #[test]
    fn size_mismatch_is_error() {
        let jpeg = encode(&pattern_rgb(64, 48), 64, 48, Subsamp::Sub2x1);
        let mut decoder = Decoder::new(32, 32).unwrap();
        let err = decoder.decode(&jpeg).unwrap_err();
        assert!(
            matches!(
                err,
                DecodeError::SizeMismatch {
                    width: 32,
                    height: 32,
                    found_width: 64,
                    found_height: 48,
                }
            ),
            "got {err}"
        );
    }

    #[test]
    fn unsupported_subsampling_is_error() {
        let jpeg = encode(&pattern_rgb(64, 48), 64, 48, Subsamp::None);
        let mut decoder = Decoder::new(64, 48).unwrap();
        let err = decoder.decode(&jpeg).unwrap_err();
        assert!(
            matches!(
                err,
                DecodeError::UnsupportedSubsampling {
                    found: Subsamp::None
                }
            ),
            "got {err}"
        );
    }

    #[test]
    fn garbage_bytes_are_error() {
        let mut decoder = Decoder::new(64, 48).unwrap();
        let err = decoder.decode(b"not a jpeg at all").unwrap_err();
        assert!(
            matches!(err, DecodeError::Header { len: 17, .. }),
            "got {err}"
        );
    }

    #[test]
    fn zero_size_is_error() {
        let err = Decoder::new(0, 48).err().unwrap();
        assert!(
            matches!(
                err,
                DecodeError::ZeroSize {
                    width: 0,
                    height: 48
                }
            ),
            "got {err}"
        );
    }
}
