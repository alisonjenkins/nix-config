use thiserror::Error;

const PRECISION_BITS: u32 = 22;
const ONE: f64 = (1u32 << PRECISION_BITS) as f64;
const ROUNDING: i32 = 1 << (PRECISION_BITS - 1);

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
}

/// Weights for one output sample: taps over input samples `start..start + weights.len()`.
struct Kernel {
    start: usize,
    weights: Vec<i32>,
}

fn triangle(x: f64) -> f64 {
    (1.0 - x.abs()).max(0.0)
}

/// Pillow-style separable bilinear kernels, the same filter fast_image_resize's Bilinear uses.
fn kernels(in_size: u32, out_size: u32) -> Vec<Kernel> {
    let scale = f64::from(in_size) / f64::from(out_size);
    let filter_scale = scale.max(1.0);
    let recip = 1.0 / filter_scale;
    (0..out_size)
        .map(|i| {
            let center = (f64::from(i) + 0.5) * scale;
            let first = (center - filter_scale + 0.5).floor().max(0.0) as usize;
            let end = (center + filter_scale + 0.5)
                .floor()
                .min(f64::from(in_size)) as usize;
            let raw: Vec<f64> = (first..end)
                .map(|x| triangle((x as f64 + 0.5 - center) * recip))
                .collect();
            let total: f64 = raw.iter().sum();
            Kernel {
                start: first,
                weights: raw
                    .iter()
                    .map(|w| (w / total * ONE).round() as i32)
                    .collect(),
            }
        })
        .collect()
}

struct KernelTable {
    taps: usize,
    starts: Vec<usize>,
    weights: Vec<i32>,
}

impl KernelTable {
    fn new(in_size: u32, out_size: u32) -> Result<Self, ScaleError> {
        let in_len = in_size as usize;
        if in_len == 0 {
            return Err(ScaleError::PlaneTooLarge {
                width: in_size,
                height: out_size,
            });
        }
        let raw = kernels(in_size, out_size);
        let taps = raw
            .iter()
            .map(|k| k.weights.len())
            .max()
            .unwrap_or(1)
            .clamp(1, in_len);
        let total_weights = raw
            .len()
            .checked_mul(taps)
            .ok_or(ScaleError::PlaneTooLarge {
                width: in_size,
                height: out_size,
            })?;
        let mut starts = Vec::with_capacity(raw.len());
        let mut weights = Vec::with_capacity(total_weights);
        let max_start = in_len.saturating_sub(taps);
        // Zero-padded taps add 0 to the integer accumulator, keeping every output bit-identical.
        for kernel in raw {
            let start = kernel.start.min(max_start);
            let shift = kernel.start.saturating_sub(start);
            let trailing = taps
                .saturating_sub(shift)
                .saturating_sub(kernel.weights.len());
            starts.push(start);
            weights.extend(std::iter::repeat_n(0, shift));
            weights.extend_from_slice(&kernel.weights);
            weights.extend(std::iter::repeat_n(0, trailing));
        }
        Ok(Self {
            taps,
            starts,
            weights,
        })
    }
}

fn plane_len(width: u32, height: u32) -> Result<usize, ScaleError> {
    (width as usize)
        .checked_mul(height as usize)
        .ok_or(ScaleError::PlaneTooLarge { width, height })
}

fn to_u8(acc: i32) -> u8 {
    (acc >> PRECISION_BITS).clamp(0, 255) as u8
}

// Weights are non-negative and sum to about 2^PRECISION_BITS, so every accumulator stays below
// 255 * (2^22 + taps) + 2^21, well under i32::MAX; start + T <= src_row.len() by KernelTable::new.
#[allow(clippy::arithmetic_side_effects)]
fn horizontal_row<const T: usize>(
    src_row: &[u8],
    starts: &[usize],
    weights: &[i32],
    out_row: &mut [u8],
) {
    let (weights, _) = weights.as_chunks::<T>();
    for ((dst, &start), w_arr) in out_row.iter_mut().zip(starts).zip(weights) {
        let Some(src_arr) = src_row
            .get(start..start + T)
            .and_then(|win| <&[u8; T]>::try_from(win).ok())
        else {
            continue;
        };
        let mut acc = ROUNDING;
        for (&p, &w) in src_arr.iter().zip(w_arr) {
            acc += i32::from(p) * w;
        }
        *dst = to_u8(acc);
    }
}

// Weights are non-negative and sum to about 2^PRECISION_BITS, so every accumulator stays below
// 255 * (2^22 + taps) + 2^21, well under i32::MAX; start + taps <= src_row.len() by KernelTable::new.
#[allow(clippy::arithmetic_side_effects)]
fn horizontal_row_generic(
    src_row: &[u8],
    taps: usize,
    starts: &[usize],
    weights: &[i32],
    out_row: &mut [u8],
) {
    for ((dst, &start), ws) in out_row
        .iter_mut()
        .zip(starts)
        .zip(weights.chunks_exact(taps))
    {
        let Some(src_win) = src_row.get(start..start + taps) else {
            continue;
        };
        let mut acc = ROUNDING;
        for (&p, &w) in src_win.iter().zip(ws) {
            acc += i32::from(p) * w;
        }
        *dst = to_u8(acc);
    }
}

fn horizontal_pass(src: &[u8], src_w: usize, table: &KernelTable, out: &mut [u8], out_w: usize) {
    let rows = src.chunks_exact(src_w).zip(out.chunks_exact_mut(out_w));
    match table.taps {
        2 => {
            for (src_row, out_row) in rows {
                horizontal_row::<2>(src_row, &table.starts, &table.weights, out_row);
            }
        }
        3 => {
            for (src_row, out_row) in rows {
                horizontal_row::<3>(src_row, &table.starts, &table.weights, out_row);
            }
        }
        4 => {
            for (src_row, out_row) in rows {
                horizontal_row::<4>(src_row, &table.starts, &table.weights, out_row);
            }
        }
        5 => {
            for (src_row, out_row) in rows {
                horizontal_row::<5>(src_row, &table.starts, &table.weights, out_row);
            }
        }
        6 => {
            for (src_row, out_row) in rows {
                horizontal_row::<6>(src_row, &table.starts, &table.weights, out_row);
            }
        }
        taps => {
            for (src_row, out_row) in rows {
                horizontal_row_generic(src_row, taps, &table.starts, &table.weights, out_row);
            }
        }
    }
}

// Weights are non-negative and sum to about 2^PRECISION_BITS, so every accumulator stays below
// 255 * (2^22 + taps) + 2^21, well under i32::MAX for any tap count a real scale ratio produces.
#[allow(clippy::arithmetic_side_effects)]
fn vertical_pass(
    intermediate: &[u8],
    width: usize,
    table: &KernelTable,
    acc: &mut [i32],
    out: &mut [u8],
) {
    for ((out_row, &start), ws) in out
        .chunks_exact_mut(width)
        .zip(&table.starts)
        .zip(table.weights.chunks_exact(table.taps))
    {
        acc.fill(ROUNDING);
        for (row, &w) in intermediate.chunks_exact(width).skip(start).zip(ws) {
            if w == 0 {
                continue;
            }
            for (a, &p) in acc.iter_mut().zip(row) {
                *a += i32::from(p) * w;
            }
        }
        for (d, &a) in out_row.iter_mut().zip(acc.iter()) {
            *d = to_u8(a);
        }
    }
}

pub struct PlaneScaler {
    horizontal: KernelTable,
    vertical: KernelTable,
    src_w: u32,
    dst_w: u32,
    src_len: usize,
    intermediate: Vec<u8>,
    acc: Vec<i32>,
    dst: Vec<u8>,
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
        let intermediate_len = plane_len(dst_w, src_h)?;
        Ok(Self {
            horizontal: KernelTable::new(src_w, dst_w)?,
            vertical: KernelTable::new(src_h, dst_h)?,
            src_w,
            dst_w,
            src_len,
            intermediate: vec![0; intermediate_len],
            acc: vec![0; dst_w as usize],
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
        let dst_w = self.dst_w as usize;
        horizontal_pass(
            input,
            self.src_w as usize,
            &self.horizontal,
            &mut self.intermediate,
            dst_w,
        );
        vertical_pass(
            &self.intermediate,
            dst_w,
            &self.vertical,
            &mut self.acc,
            &mut self.dst,
        );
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

    fn lcg_plane(len: usize, mut state: u64) -> Vec<u8> {
        (0..len)
            .map(|_| {
                state = state
                    .wrapping_mul(6_364_136_223_846_793_005)
                    .wrapping_add(1_442_695_040_888_963_407);
                (state >> 56) as u8
            })
            .collect()
    }

    fn reference_scale(src: &[u8], src_w: u32, src_h: u32, dst_w: u32, dst_h: u32) -> Vec<u8> {
        use fast_image_resize::images::{Image, ImageRef};
        use fast_image_resize::{FilterType, PixelType, ResizeAlg, ResizeOptions, Resizer};

        let src_image = ImageRef::new(src_w, src_h, src, PixelType::U8).unwrap();
        let mut dst_image = Image::new(dst_w, dst_h, PixelType::U8);
        let options =
            ResizeOptions::default().resize_alg(ResizeAlg::Convolution(FilterType::Bilinear));
        Resizer::new()
            .resize(&src_image, &mut dst_image, &options)
            .unwrap();
        dst_image.buffer().to_vec()
    }

    #[test]
    fn matches_fast_image_resize_within_one() {
        let sizes = [
            (1920, 1080, 1280, 720),
            (1920, 1080, 640, 360),
            (1280, 720, 640, 360),
            (960, 540, 480, 270),
            (64, 48, 40, 30),
        ];
        for (src_w, src_h, dst_w, dst_h) in sizes {
            let src = lcg_plane((src_w * src_h) as usize, 0x5eed_0000 + u64::from(src_w));
            let mut scaler = PlaneScaler::new(src_w, src_h, dst_w, dst_h).unwrap();
            let ours = scaler.scale(&src, src_w as usize).unwrap();
            let theirs = reference_scale(&src, src_w, src_h, dst_w, dst_h);
            assert_eq!(ours.len(), theirs.len());
            let (worst, at) = ours
                .iter()
                .zip(&theirs)
                .enumerate()
                .map(|(i, (&a, &b))| (a.abs_diff(b), i))
                .max()
                .unwrap_or((0, 0));
            assert!(
                worst <= 1,
                "{src_w}x{src_h}->{dst_w}x{dst_h}: max diff {worst} at byte {at} (x={}, y={})",
                at % dst_w as usize,
                at / dst_w as usize
            );
        }
    }

    mod old {
        use super::{to_u8, triangle, ONE, ROUNDING};

        struct Kernel {
            start: usize,
            weights: Vec<i32>,
        }

        fn kernels(in_size: u32, out_size: u32) -> Vec<Kernel> {
            let scale = f64::from(in_size) / f64::from(out_size);
            let filter_scale = scale.max(1.0);
            let recip = 1.0 / filter_scale;
            (0..out_size)
                .map(|i| {
                    let center = (f64::from(i) + 0.5) * scale;
                    let first = (center - filter_scale + 0.5).floor().max(0.0) as usize;
                    let end = (center + filter_scale + 0.5)
                        .floor()
                        .min(f64::from(in_size)) as usize;
                    let raw: Vec<f64> = (first..end)
                        .map(|x| triangle((x as f64 + 0.5 - center) * recip))
                        .collect();
                    let total: f64 = raw.iter().sum();
                    Kernel {
                        start: first,
                        weights: raw
                            .iter()
                            .map(|w| (w / total * ONE).round() as i32)
                            .collect(),
                    }
                })
                .collect()
        }

        fn horizontal_pass(
            src: &[u8],
            src_w: usize,
            kernels: &[Kernel],
            out: &mut [u8],
            out_w: usize,
        ) {
            for (src_row, out_row) in src.chunks_exact(src_w).zip(out.chunks_exact_mut(out_w)) {
                for (dst, kernel) in out_row.iter_mut().zip(kernels) {
                    let acc = src_row
                        .iter()
                        .skip(kernel.start)
                        .zip(&kernel.weights)
                        .fold(ROUNDING, |acc, (&p, &w)| acc + i32::from(p) * w);
                    *dst = to_u8(acc);
                }
            }
        }

        fn vertical_pass(
            intermediate: &[u8],
            width: usize,
            kernels: &[Kernel],
            acc: &mut [i32],
            out: &mut [u8],
        ) {
            for (out_row, kernel) in out.chunks_exact_mut(width).zip(kernels) {
                acc.fill(ROUNDING);
                for (row, &w) in intermediate
                    .chunks_exact(width)
                    .skip(kernel.start)
                    .zip(&kernel.weights)
                {
                    for (a, &p) in acc.iter_mut().zip(row) {
                        *a += i32::from(p) * w;
                    }
                }
                for (d, &a) in out_row.iter_mut().zip(acc.iter()) {
                    *d = to_u8(a);
                }
            }
        }

        pub(super) fn scale(src: &[u8], src_w: u32, src_h: u32, dst_w: u32, dst_h: u32) -> Vec<u8> {
            let horizontal = kernels(src_w, dst_w);
            let vertical = kernels(src_h, dst_h);
            let mut intermediate = vec![0u8; dst_w as usize * src_h as usize];
            let mut acc = vec![0i32; dst_w as usize];
            let mut dst = vec![0u8; dst_w as usize * dst_h as usize];
            horizontal_pass(
                src,
                src_w as usize,
                &horizontal,
                &mut intermediate,
                dst_w as usize,
            );
            vertical_pass(&intermediate, dst_w as usize, &vertical, &mut acc, &mut dst);
            dst
        }
    }

    #[test]
    fn matches_previous_scaler_bit_for_bit() {
        let sizes = [
            (1920, 1080, 1280, 720),
            (960, 1080, 640, 720),
            (960, 540, 640, 360),
            (1001, 777, 640, 480),
        ];
        for (src_w, src_h, dst_w, dst_h) in sizes {
            let src = lcg_plane((src_w * src_h) as usize, 0x5eed_0000 + u64::from(src_w));
            let mut scaler = PlaneScaler::new(src_w, src_h, dst_w, dst_h).unwrap();
            let current = scaler.scale(&src, src_w as usize).unwrap();
            let previous = old::scale(&src, src_w, src_h, dst_w, dst_h);
            assert_eq!(current, previous, "{src_w}x{src_h}->{dst_w}x{dst_h}");
        }
    }

    #[test]
    fn kernel_table_1920_to_1280_taps_and_bounds() -> Result<(), ScaleError> {
        let table = KernelTable::new(1920, 1280)?;
        assert!(
            matches!(table.taps, 3 | 4),
            "expected 3 or 4 taps, got {}",
            table.taps
        );
        assert_eq!(table.starts.len(), 1280);
        assert_eq!(table.weights.len(), 1280 * table.taps);
        assert!(table.starts.iter().all(|&s| s + table.taps <= 1920));
        Ok(())
    }
}
