// bench harness: a failed setup should abort the run
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::panic,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)]

use std::hint::black_box;

use camera_fanout::decode::Decoder;
use camera_fanout::pack::{pack_yuyv, Planes, Subsampling};
use camera_fanout::scale::{FrameScaler, PlaneScaler};
use criterion::{criterion_group, criterion_main, Criterion};
use fast_image_resize::images::{Image, ImageRef};
use fast_image_resize::{FilterType, PixelType, ResizeAlg, ResizeOptions, Resizer};

const SRC_W: u32 = 1920;
const SRC_H: u32 = 1080;
const DST_W: u32 = 1280;
const DST_H: u32 = 720;

const JPEGS: [&[u8]; 5] = [
    include_bytes!("../tests/fixtures/frame-0.jpg"),
    include_bytes!("../tests/fixtures/frame-1.jpg"),
    include_bytes!("../tests/fixtures/frame-2.jpg"),
    include_bytes!("../tests/fixtures/frame-3.jpg"),
    include_bytes!("../tests/fixtures/frame-4.jpg"),
];

struct OwnedFrame {
    y: Vec<u8>,
    u: Vec<u8>,
    v: Vec<u8>,
}

fn owned_frame(jpeg: &[u8]) -> OwnedFrame {
    let mut decoder = Decoder::new(SRC_W, SRC_H).unwrap();
    let frame = decoder.decode(jpeg).unwrap();
    assert_eq!(frame.y_stride, SRC_W as usize);
    assert_eq!(frame.uv_stride, SRC_W as usize / 2);
    assert_eq!(frame.subsampling, Subsampling::S422);
    OwnedFrame {
        y: frame.y.to_vec(),
        u: frame.u.to_vec(),
        v: frame.v.to_vec(),
    }
}

fn decode_1080p(c: &mut Criterion) {
    let mut decoder = Decoder::new(SRC_W, SRC_H).unwrap();
    // Warm-up: the decoder allocates its output buffer on the first frame.
    black_box(decoder.decode(JPEGS[0]).unwrap().y.len());
    let mut i = 0;
    c.bench_function("decode_1080p", |b| {
        b.iter(|| {
            let frame = decoder.decode(black_box(JPEGS[i % 5])).unwrap();
            black_box(frame.y.len());
            i += 1;
        })
    });
}

fn scale_y_1080_to_720(c: &mut Criterion) {
    let frame = owned_frame(JPEGS[0]);
    let mut scaler = PlaneScaler::new(SRC_W, SRC_H, DST_W, DST_H).unwrap();
    c.bench_function("scale_y_1080_to_720", |b| {
        b.iter(|| {
            let out = scaler.scale(black_box(&frame.y), SRC_W as usize).unwrap();
            black_box(out.len());
        })
    });
}

fn scale_y_1080_to_720_fast_image_resize(c: &mut Criterion) {
    let frame = owned_frame(JPEGS[0]);
    let src = ImageRef::new(SRC_W, SRC_H, &frame.y, PixelType::U8).unwrap();
    let mut dst = Image::new(DST_W, DST_H, PixelType::U8);
    let mut resizer = Resizer::new();
    let options = ResizeOptions::new().resize_alg(ResizeAlg::Convolution(FilterType::Bilinear));
    // Warm-up: the resizer sizes its internal buffers on the first call.
    resizer.resize(&src, &mut dst, &options).unwrap();
    c.bench_function("scale_y_1080_to_720_fast_image_resize", |b| {
        b.iter(|| {
            resizer.resize(black_box(&src), &mut dst, &options).unwrap();
            black_box(dst.buffer().len());
        })
    });
}

fn scale_frame_1080_to_720(c: &mut Criterion) {
    let frame = owned_frame(JPEGS[0]);
    let mut scaler = FrameScaler::new(SRC_W, SRC_H, DST_W, DST_H, 2, 1).unwrap();
    c.bench_function("scale_frame_1080_to_720", |b| {
        b.iter(|| {
            let (y, u, v) = scaler
                .scale(
                    black_box(&frame.y),
                    black_box(&frame.u),
                    black_box(&frame.v),
                )
                .unwrap();
            black_box((y.len(), u.len(), v.len()));
        })
    });
}

fn pack_yuyv_1080p(c: &mut Criterion) {
    let frame = owned_frame(JPEGS[0]);
    let planes = Planes {
        y: &frame.y,
        u: &frame.u,
        v: &frame.v,
        width: SRC_W as usize,
        height: SRC_H as usize,
        y_stride: SRC_W as usize,
        uv_stride: SRC_W as usize / 2,
        sub: Subsampling::S422,
    };
    let mut dst = vec![0u8; SRC_W as usize * SRC_H as usize * 2];
    c.bench_function("pack_yuyv_1080p", |b| {
        b.iter(|| {
            pack_yuyv(black_box(&planes), &mut dst, SRC_W as usize * 2).unwrap();
            black_box(&dst);
        })
    });
}

fn pack_yuyv_720p(c: &mut Criterion) {
    let frame = owned_frame(JPEGS[0]);
    let mut scaler = FrameScaler::new(SRC_W, SRC_H, DST_W, DST_H, 2, 1).unwrap();
    let (y, u, v) = scaler.scale(&frame.y, &frame.u, &frame.v).unwrap();
    let planes = Planes {
        y,
        u,
        v,
        width: DST_W as usize,
        height: DST_H as usize,
        y_stride: DST_W as usize,
        uv_stride: DST_W as usize / 2,
        sub: Subsampling::S422,
    };
    let mut dst = vec![0u8; DST_W as usize * DST_H as usize * 2];
    c.bench_function("pack_yuyv_720p", |b| {
        b.iter(|| {
            pack_yuyv(black_box(&planes), &mut dst, DST_W as usize * 2).unwrap();
            black_box(&dst);
        })
    });
}

fn pipeline_720p(c: &mut Criterion) {
    let mut decoder = Decoder::new(SRC_W, SRC_H).unwrap();
    let mut scaler = FrameScaler::new(SRC_W, SRC_H, DST_W, DST_H, 2, 1).unwrap();
    let mut dst = vec![0u8; DST_W as usize * DST_H as usize * 2];
    // Warm-up: the decoder allocates its output buffer on the first frame.
    black_box(decoder.decode(JPEGS[0]).unwrap().y.len());
    let mut i = 0;
    c.bench_function("pipeline_720p", |b| {
        b.iter(|| {
            let frame = decoder.decode(black_box(JPEGS[i % 5])).unwrap();
            let (y, u, v) = scaler.scale(frame.y, frame.u, frame.v).unwrap();
            let planes = Planes {
                y,
                u,
                v,
                width: DST_W as usize,
                height: DST_H as usize,
                y_stride: DST_W as usize,
                uv_stride: DST_W as usize / 2,
                sub: Subsampling::S422,
            };
            pack_yuyv(&planes, &mut dst, DST_W as usize * 2).unwrap();
            black_box(&dst);
            i += 1;
        })
    });
}

criterion_group!(
    benches,
    decode_1080p,
    scale_y_1080_to_720,
    scale_y_1080_to_720_fast_image_resize,
    scale_frame_1080_to_720,
    pack_yuyv_1080p,
    pack_yuyv_720p,
    pipeline_720p
);
criterion_main!(benches);
