use thiserror::Error;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Subsampling {
    S422,
    S420,
}

#[derive(Debug, Clone, Copy)]
pub struct Planes<'a> {
    pub y: &'a [u8],
    pub u: &'a [u8],
    pub v: &'a [u8],
    pub width: usize,
    pub height: usize,
    pub y_stride: usize,
    pub uv_stride: usize,
    pub sub: Subsampling,
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum PackError {
    #[error("width {width} is odd; YUYV packs pixel pairs")]
    OddWidth { width: usize },
    #[error("Y stride {stride} is smaller than the row width {row_bytes}")]
    YStrideTooSmall { stride: usize, row_bytes: usize },
    #[error("chroma stride {stride} is smaller than the chroma row width {row_bytes}")]
    UvStrideTooSmall { stride: usize, row_bytes: usize },
    #[error("dst stride {stride} is smaller than the YUYV row width {row_bytes}")]
    DstStrideTooSmall { stride: usize, row_bytes: usize },
    #[error("Y plane has {actual} bytes, needs {required}")]
    YPlaneTooShort { required: usize, actual: usize },
    #[error("U plane has {actual} bytes, needs {required}")]
    UPlaneTooShort { required: usize, actual: usize },
    #[error("V plane has {actual} bytes, needs {required}")]
    VPlaneTooShort { required: usize, actual: usize },
    #[error("dst has {actual} bytes, needs {required}")]
    DstTooShort { required: usize, actual: usize },
}

pub fn pack_yuyv(src: &Planes, dst: &mut [u8], dst_stride: usize) -> Result<(), PackError> {
    let width = src.width;
    if width % 2 == 1 {
        return Err(PackError::OddWidth { width });
    }
    let half = width / 2;
    let row_bytes = width.saturating_mul(2);
    // An odd height still needs a chroma row for its last luma row.
    let uv_rows = match src.sub {
        Subsampling::S422 => src.height,
        Subsampling::S420 => src.height.div_ceil(2),
    };
    if src.y_stride < width {
        return Err(PackError::YStrideTooSmall {
            stride: src.y_stride,
            row_bytes: width,
        });
    }
    if src.uv_stride < half {
        return Err(PackError::UvStrideTooSmall {
            stride: src.uv_stride,
            row_bytes: half,
        });
    }
    if dst_stride < row_bytes {
        return Err(PackError::DstStrideTooSmall {
            stride: dst_stride,
            row_bytes,
        });
    }
    let y_required = plane_len(src.y_stride, width, src.height);
    if src.y.len() < y_required {
        return Err(PackError::YPlaneTooShort {
            required: y_required,
            actual: src.y.len(),
        });
    }
    let uv_required = plane_len(src.uv_stride, half, uv_rows);
    if src.u.len() < uv_required {
        return Err(PackError::UPlaneTooShort {
            required: uv_required,
            actual: src.u.len(),
        });
    }
    if src.v.len() < uv_required {
        return Err(PackError::VPlaneTooShort {
            required: uv_required,
            actual: src.v.len(),
        });
    }
    let dst_required = plane_len(dst_stride, row_bytes, src.height);
    if dst.len() < dst_required {
        return Err(PackError::DstTooShort {
            required: dst_required,
            actual: dst.len(),
        });
    }

    let dst_len = dst.len();
    for row in 0..src.height {
        let crow = match src.sub {
            Subsampling::S422 => row,
            Subsampling::S420 => row / 2,
        };
        let y_row = row_of(src.y, row.saturating_mul(src.y_stride), width).ok_or(
            PackError::YPlaneTooShort {
                required: y_required,
                actual: src.y.len(),
            },
        )?;
        let u_row = row_of(src.u, crow.saturating_mul(src.uv_stride), half).ok_or(
            PackError::UPlaneTooShort {
                required: uv_required,
                actual: src.u.len(),
            },
        )?;
        let v_row = row_of(src.v, crow.saturating_mul(src.uv_stride), half).ok_or(
            PackError::VPlaneTooShort {
                required: uv_required,
                actual: src.v.len(),
            },
        )?;
        let out_row = row_of_mut(dst, row.saturating_mul(dst_stride), row_bytes).ok_or(
            PackError::DstTooShort {
                required: dst_required,
                actual: dst_len,
            },
        )?;
        let (quads, _) = out_row.as_chunks_mut::<4>();
        let (pairs, _) = y_row.as_chunks::<2>();
        for ((quad, &[y0, y1]), (&u, &v)) in quads
            .iter_mut()
            .zip(pairs)
            .zip(u_row.iter().zip(v_row.iter()))
        {
            *quad = [y0, u, y1, v];
        }
    }
    Ok(())
}

fn plane_len(stride: usize, row_bytes: usize, rows: usize) -> usize {
    match rows {
        0 => 0,
        _ => rows
            .saturating_sub(1)
            .saturating_mul(stride)
            .saturating_add(row_bytes),
    }
}

fn row_of(plane: &[u8], start: usize, len: usize) -> Option<&[u8]> {
    plane.get(start..)?.get(..len)
}

fn row_of_mut(plane: &mut [u8], start: usize, len: usize) -> Option<&mut [u8]> {
    plane.get_mut(start..)?.get_mut(..len)
}

#[cfg(test)]
// Test fixtures index planes and unwrap setup results; a panic there is a failed test.
#[allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    const POOL: usize = 8192;

    fn reference(src: &Planes, dst: &mut [u8], dst_stride: usize) {
        let half = src.width / 2;
        for row in 0..src.height {
            let crow = match src.sub {
                Subsampling::S422 => row,
                Subsampling::S420 => row / 2,
            };
            for px in 0..half {
                let d = row * dst_stride + px * 4;
                let yi = row * src.y_stride + 2 * px;
                let ci = crow * src.uv_stride + px;
                dst[d] = src.y[yi];
                dst[d + 1] = src.u[ci];
                dst[d + 2] = src.y[yi + 1];
                dst[d + 3] = src.v[ci];
            }
        }
    }

    proptest! {
        #[test]
        fn matches_reference_with_padded_strides(
            half in 1usize..=32,
            height in 1usize..=32,
            is420 in any::<bool>(),
            ypad in 0usize..16,
            uvpad in 0usize..16,
            dpad in 0usize..16,
            pool in prop::collection::vec(any::<u8>(), 3 * POOL),
        ) {
            let width = half * 2;
            let sub = if is420 { Subsampling::S420 } else { Subsampling::S422 };
            let y_stride = width + ypad;
            let uv_stride = half + uvpad;
            let dst_stride = width * 2 + dpad;
            let planes = Planes {
                y: &pool[..POOL],
                u: &pool[POOL..2 * POOL],
                v: &pool[2 * POOL..],
                width,
                height,
                y_stride,
                uv_stride,
                sub,
            };
            let dst_len = (height - 1) * dst_stride + width * 2;
            let mut expected = vec![0xAA; dst_len];
            reference(&planes, &mut expected, dst_stride);
            let mut dst = vec![0xAA; dst_len];
            pack_yuyv(&planes, &mut dst, dst_stride).unwrap();
            prop_assert_eq!(dst, expected);
        }
    }

    #[test]
    fn odd_width_is_rejected() {
        let planes = Planes {
            y: &[0; 8],
            u: &[0; 8],
            v: &[0; 8],
            width: 3,
            height: 1,
            y_stride: 4,
            uv_stride: 2,
            sub: Subsampling::S422,
        };
        let mut dst = [0u8; 8];
        assert_eq!(
            pack_yuyv(&planes, &mut dst, 8),
            Err(PackError::OddWidth { width: 3 })
        );
    }

    #[test]
    fn short_dst_is_rejected() {
        let planes = Planes {
            y: &[10, 11],
            u: &[20],
            v: &[30],
            width: 2,
            height: 1,
            y_stride: 2,
            uv_stride: 1,
            sub: Subsampling::S422,
        };
        let mut dst = [0u8; 3];
        assert_eq!(
            pack_yuyv(&planes, &mut dst, 4),
            Err(PackError::DstTooShort {
                required: 4,
                actual: 3
            })
        );
    }

    #[test]
    fn short_y_plane_is_rejected() {
        let planes = Planes {
            y: &[0; 5],
            u: &[0; 4],
            v: &[0; 4],
            width: 4,
            height: 2,
            y_stride: 4,
            uv_stride: 2,
            sub: Subsampling::S422,
        };
        let mut dst = [0u8; 16];
        assert_eq!(
            pack_yuyv(&planes, &mut dst, 8),
            Err(PackError::YPlaneTooShort {
                required: 8,
                actual: 5
            })
        );
    }

    #[test]
    fn two_by_one_422_example() {
        let planes = Planes {
            y: &[10, 11],
            u: &[20],
            v: &[30],
            width: 2,
            height: 1,
            y_stride: 2,
            uv_stride: 1,
            sub: Subsampling::S422,
        };
        let mut dst = [0u8; 4];
        pack_yuyv(&planes, &mut dst, 4).unwrap();
        assert_eq!(dst, [10, 20, 11, 30]);
    }

    #[test]
    fn two_by_two_420_rows_share_chroma_row_zero() {
        let planes = Planes {
            y: &[1, 2, 3, 4],
            u: &[50],
            v: &[60],
            width: 2,
            height: 2,
            y_stride: 2,
            uv_stride: 1,
            sub: Subsampling::S420,
        };
        let mut dst = [0u8; 8];
        pack_yuyv(&planes, &mut dst, 4).unwrap();
        assert_eq!(dst, [1, 50, 2, 60, 3, 50, 4, 60]);
    }
}
