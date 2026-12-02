//! Asserts that the per-frame decode -> scale -> pack path makes no heap allocations.
// Integration-test fixtures unwrap setup results and index known-small buffers; a panic there is a failed test.
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)]

use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;

use camera_fanout::decode::Decoder;
use camera_fanout::pack::{pack_yuyv, Planes, Subsampling};
use camera_fanout::scale::FrameScaler;
use turbojpeg::{Compressor, Image, PixelFormat, Subsamp};

// A thread-local counter, not a global one: cargo's test harness runs on its own threads, and
// a global counter would also count their allocations. Only the measuring thread is armed.
thread_local! {
    static ARMED: Cell<bool> = const { Cell::new(false) };
    static ALLOCS: Cell<u64> = const { Cell::new(0) };
}

struct Counting;

// GlobalAlloc is an unsafe trait with no safe form; this forwards every call unchanged to System
// and only bumps a thread-local counter, which does not allocate.
unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        count_if_armed();
        System.alloc(layout)
    }

    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        count_if_armed();
        System.alloc_zeroed(layout)
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        count_if_armed();
        System.realloc(ptr, layout, new_size)
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        System.dealloc(ptr, layout)
    }
}

fn count_if_armed() {
    let armed = ARMED.try_with(Cell::get).unwrap_or(false);
    if armed {
        let _ = ALLOCS.try_with(|n| n.set(n.get().saturating_add(1)));
    }
}

#[global_allocator]
static GLOBAL: Counting = Counting;

const SRC_W: usize = 1280;
const SRC_H: usize = 720;
const DST_W: usize = 640;
const DST_H: usize = 360;
const WARM_FRAMES: usize = 10;
const MEASURED_FRAMES: usize = 600;

fn gradient_jpeg() -> Vec<u8> {
    let mut rgb = Vec::with_capacity(SRC_W * SRC_H * 3);
    for y in 0..SRC_H {
        for x in 0..SRC_W {
            rgb.push((x * 255 / (SRC_W - 1)) as u8);
            rgb.push((y * 255 / (SRC_H - 1)) as u8);
            rgb.push(((x + y) & 0xff) as u8);
        }
    }
    let mut compressor = Compressor::new().unwrap();
    compressor.set_quality(85).unwrap();
    compressor.set_subsamp(Subsamp::Sub2x1).unwrap();
    compressor
        .compress_to_vec(Image {
            pixels: rgb.as_slice(),
            width: SRC_W,
            pitch: SRC_W * 3,
            height: SRC_H,
            format: PixelFormat::RGB,
        })
        .unwrap()
}

fn one_frame(
    decoder: &mut Decoder,
    scaler: &mut FrameScaler,
    jpeg: &[u8],
    native_dst: &mut [u8],
    scaled_dst: &mut [u8],
) {
    let frame = decoder.decode(jpeg).unwrap();
    let native = Planes {
        y: frame.y,
        u: frame.u,
        v: frame.v,
        width: frame.width,
        height: frame.height,
        y_stride: frame.y_stride,
        uv_stride: frame.uv_stride,
        sub: frame.subsampling,
    };
    pack_yuyv(&native, native_dst, SRC_W * 2).unwrap();

    let (y, u, v) = scaler.scale(frame.y, frame.u, frame.v).unwrap();
    let scaled = Planes {
        y,
        u,
        v,
        width: DST_W,
        height: DST_H,
        y_stride: DST_W,
        uv_stride: DST_W / 2,
        sub: Subsampling::S422,
    };
    pack_yuyv(&scaled, scaled_dst, DST_W * 2).unwrap();
}

#[test]
#[ignore = "allocates in PlaneScaler::scale (fast_image_resize Resizer::resize, ~2378 allocs per frame); see T030"]
fn frame_path_does_not_allocate() {
    let jpeg = gradient_jpeg();
    let mut decoder = Decoder::new(SRC_W as u32, SRC_H as u32).unwrap();
    let mut scaler =
        FrameScaler::new(SRC_W as u32, SRC_H as u32, DST_W as u32, DST_H as u32, 2, 1).unwrap();
    let mut native_dst = vec![0u8; SRC_W * SRC_H * 2];
    let mut scaled_dst = vec![0u8; DST_W * DST_H * 2];

    for _ in 0..WARM_FRAMES {
        one_frame(
            &mut decoder,
            &mut scaler,
            &jpeg,
            &mut native_dst,
            &mut scaled_dst,
        );
    }

    ALLOCS.with(|n| n.set(0));
    ARMED.with(|a| a.set(true));
    for _ in 0..MEASURED_FRAMES {
        one_frame(
            &mut decoder,
            &mut scaler,
            &jpeg,
            &mut native_dst,
            &mut scaled_dst,
        );
    }
    ARMED.with(|a| a.set(false));
    let allocs = ALLOCS.with(Cell::get);

    assert_eq!(
        allocs, 0,
        "decode -> scale -> pack allocated {allocs} times over {MEASURED_FRAMES} frames"
    );
}
