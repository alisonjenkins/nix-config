use std::path::{Path, PathBuf};

use thiserror::Error;

use crate::pack::{pack_yuyv, PackError, Planes};
use crate::v4l2::sys::V4L2_PIX_FMT_YUYV;
use crate::v4l2::{Device, DeviceError};

pub const FOURCC_YUYV: u32 = V4L2_PIX_FMT_YUYV;

#[derive(Debug, Error)]
pub enum FanoutError {
    #[error("{} width {width} is odd; YUYV packs pixel pairs", path.display())]
    OddWidth { path: PathBuf, width: u32 },
    #[error("{} fps {fps} must be non-zero and divide input fps {input_fps}", path.display())]
    FpsNotDivisor {
        path: PathBuf,
        fps: u32,
        input_fps: u32,
    },
    #[error("{} granted no buffers", path.display())]
    NoBuffers { path: PathBuf },
    #[error("{} frame {width}x{height} overflows the YUYV byte count", path.display())]
    FrameTooLarge {
        path: PathBuf,
        width: u32,
        height: u32,
    },
    #[error("{} has no buffer {index}", path.display())]
    BufferMissing { path: PathBuf, index: u32 },
    #[error("{} buffer {index} is {len} bytes, needs {needed}", path.display())]
    BufferTooSmall {
        path: PathBuf,
        index: u32,
        len: usize,
        needed: usize,
    },
    #[error("{} YUYV pack failed: {source}", path.display())]
    Pack {
        path: PathBuf,
        #[source]
        source: PackError,
    },
    #[error(transparent)]
    Device(#[from] DeviceError),
}

fn yuyv_sizes(width: u32, height: u32) -> Option<(usize, usize, u32)> {
    let row_bytes = width.checked_mul(2)?;
    let bytes_used = row_bytes.checked_mul(height)?;
    Some((
        usize::try_from(row_bytes).ok()?,
        usize::try_from(bytes_used).ok()?,
        bytes_used,
    ))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WriteOutcome {
    Written,
    Skipped,
}

pub struct Slot<D: Device> {
    device: D,
    path: PathBuf,
    width: u32,
    height: u32,
    every: u32,
    free: Vec<u32>,
    queued: u32,
    written: u64,
    skipped: u64,
}

impl<D: Device> Slot<D> {
    pub fn new(
        mut device: D,
        width: u32,
        height: u32,
        fps: u32,
        input_fps: u32,
        buffer_count: u32,
    ) -> Result<Self, FanoutError> {
        let path = device.path().to_path_buf();
        if width.checked_rem(2) != Some(0) {
            return Err(FanoutError::OddWidth { path, width });
        }
        let every = match input_fps.checked_div(fps) {
            Some(every) if every > 0 && every.checked_mul(fps) == Some(input_fps) => every,
            _ => {
                return Err(FanoutError::FpsNotDivisor {
                    path,
                    fps,
                    input_fps,
                })
            }
        };
        device.set_format(width, height, FOURCC_YUYV, fps)?;
        let granted = device.request_buffers(buffer_count)?;
        if granted == 0 {
            return Err(FanoutError::NoBuffers { path });
        }
        let free = (0..granted).collect();
        device.stream_on()?;
        Ok(Self {
            device,
            path,
            width,
            height,
            every,
            free,
            queued: 0,
            written: 0,
            skipped: 0,
        })
    }

    pub fn wants(&self, frame_no: u64) -> bool {
        frame_no.checked_rem(u64::from(self.every)) == Some(0)
    }

    pub fn write(&mut self, planes: &Planes) -> Result<WriteOutcome, FanoutError> {
        // Only reap buffers we queued: a v4l2loopback OUTPUT device never
        // reports "nothing ready", so an unbounded drain would spin forever.
        while self.queued > 0 {
            let Some(done) = self.device.dequeue()? else {
                break;
            };
            self.queued = self.queued.saturating_sub(1);
            if !self.free.contains(&done.index) {
                self.free.push(done.index);
            }
        }
        let Some(&index) = self.free.last() else {
            self.skipped = self.skipped.saturating_add(1);
            return Ok(WriteOutcome::Skipped);
        };
        let Some((row_bytes, dst_len, bytes_used)) = yuyv_sizes(self.width, self.height) else {
            return Err(FanoutError::FrameTooLarge {
                path: self.path.clone(),
                width: self.width,
                height: self.height,
            });
        };
        let buf = self
            .device
            .buffer_mut(index)
            .ok_or_else(|| FanoutError::BufferMissing {
                path: self.path.clone(),
                index,
            })?;
        let len = buf.len();
        let dst = buf
            .get_mut(..dst_len)
            .ok_or_else(|| FanoutError::BufferTooSmall {
                path: self.path.clone(),
                index,
                len,
                needed: dst_len,
            })?;
        pack_yuyv(planes, dst, row_bytes).map_err(|source| FanoutError::Pack {
            path: self.path.clone(),
            source,
        })?;
        self.device.queue(index, bytes_used)?;
        self.queued = self.queued.saturating_add(1);
        self.free.pop();
        self.written = self.written.saturating_add(1);
        Ok(WriteOutcome::Written)
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn width(&self) -> u32 {
        self.width
    }

    pub fn height(&self) -> u32 {
        self.height
    }

    pub fn written(&self) -> u64 {
        self.written
    }

    pub fn skipped(&self) -> u64 {
        self.skipped
    }

    pub fn device(&self) -> &D {
        &self.device
    }

    pub fn device_mut(&mut self) -> &mut D {
        &mut self.device
    }
}

#[cfg(test)]
// Test fixtures panic on bad setup; the arithmetic is on literal frame sizes.
#[allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)]
mod tests {
    use super::*;
    use crate::pack::Subsampling;
    use crate::v4l2::fake::{FakeDevice, Step};
    use crate::v4l2::Direction;

    const W: u32 = 4;
    const H: u32 = 2;
    const YUYV_BYTES: usize = (W * H * 2) as usize;

    fn fake(path: &str) -> FakeDevice {
        FakeDevice::new(PathBuf::from(path), Direction::Output, YUYV_BYTES)
    }

    struct Pixels {
        y: Vec<u8>,
        u: Vec<u8>,
        v: Vec<u8>,
    }

    fn pixels() -> Pixels {
        Pixels {
            y: vec![10, 11, 12, 13, 14, 15, 16, 17],
            u: vec![20, 21, 22, 23],
            v: vec![30, 31, 32, 33],
        }
    }

    impl Pixels {
        fn planes(&self) -> Planes<'_> {
            Planes {
                y: &self.y,
                u: &self.u,
                v: &self.v,
                width: W as usize,
                height: H as usize,
                y_stride: W as usize,
                uv_stride: W as usize / 2,
                sub: Subsampling::S422,
            }
        }
    }

    #[test]
    fn new_rejects_fps_not_dividing_input() {
        let err = Slot::new(fake("/dev/video10"), W, H, 25, 60, 1)
            .err()
            .expect("25 fps does not divide 60 fps");
        assert!(matches!(
            err,
            FanoutError::FpsNotDivisor {
                fps: 25,
                input_fps: 60,
                ..
            }
        ));
    }

    #[test]
    fn new_rejects_odd_width() {
        let err = Slot::new(fake("/dev/video10"), 3, H, 30, 60, 1)
            .err()
            .expect("odd width is rejected");
        assert!(matches!(err, FanoutError::OddWidth { width: 3, .. }));
    }

    #[test]
    fn thirty_fps_slot_takes_every_second_frame() {
        let pixels = pixels();
        let mut slot = Slot::new(fake("/dev/video10"), W, H, 30, 60, 1).expect("valid slot");

        let mut wanted = Vec::new();
        for frame_no in 0..6u64 {
            if slot.wants(frame_no) {
                wanted.push(frame_no);
                assert_eq!(
                    slot.write(&pixels.planes()).expect("write"),
                    WriteOutcome::Written
                );
            }
        }

        assert_eq!(wanted, [0u64, 2, 4]);
        assert_eq!(slot.written(), 3);
    }

    #[test]
    fn sixty_fps_slot_takes_every_frame() {
        let pixels = pixels();
        let mut slot = Slot::new(fake("/dev/video10"), W, H, 60, 60, 1).expect("valid slot");

        for frame_no in 0..6u64 {
            assert!(slot.wants(frame_no));
            assert_eq!(
                slot.write(&pixels.planes()).expect("write"),
                WriteOutcome::Written
            );
        }

        assert_eq!(slot.written(), 6);
        assert_eq!(slot.skipped(), 0);
    }

    #[test]
    fn busy_slot_is_skipped_while_other_slot_written() {
        let pixels = pixels();
        let mut a = Slot::new(fake("/dev/video10"), W, H, 30, 60, 1).expect("valid slot");
        let mut b = Slot::new(fake("/dev/video11"), W, H, 30, 60, 1).expect("valid slot");

        assert_eq!(
            a.write(&pixels.planes()).expect("write a"),
            WriteOutcome::Written
        );
        assert_eq!(
            b.write(&pixels.planes()).expect("write b"),
            WriteOutcome::Written
        );

        a.device_mut().push(Step::Again);

        assert_eq!(
            a.write(&pixels.planes()).expect("write a"),
            WriteOutcome::Skipped
        );
        assert_eq!(
            b.write(&pixels.planes()).expect("write b"),
            WriteOutcome::Written
        );

        assert_eq!(a.skipped(), 1);
        assert_eq!(a.written(), 1);
        assert_eq!(b.written(), 2);
        assert_eq!(b.skipped(), 0);
    }

    #[test]
    fn buffer_is_queued_back_after_pack() {
        let pixels = pixels();
        let mut slot = Slot::new(fake("/dev/video10"), W, H, 60, 60, 1).expect("valid slot");

        assert_eq!(
            slot.write(&pixels.planes()).expect("write"),
            WriteOutcome::Written
        );

        let queued = slot.device().written();
        assert_eq!(queued.len(), 1);
        let (index, bytes_used, contents) = &queued[0];
        assert_eq!(*index, 0);
        assert_eq!(*bytes_used, W * H * 2);
        assert_eq!(&contents[..4], &[10, 20, 11, 30]);
    }

    #[test]
    fn reclaimed_buffer_is_reused() {
        let pixels = pixels();
        let mut slot = Slot::new(fake("/dev/video10"), W, H, 60, 60, 1).expect("valid slot");

        for _ in 0..3 {
            assert_eq!(
                slot.write(&pixels.planes()).expect("write"),
                WriteOutcome::Written
            );
        }

        assert_eq!(slot.written(), 3);
        assert_eq!(slot.skipped(), 0);
    }

    #[test]
    fn writes_terminate_when_loopback_always_dequeues() {
        // Regression: on a v4l2loopback OUTPUT device DQBUF never returns
        // "nothing ready", so the drain in `write` must not depend on it.
        let pixels = pixels();
        let dev = fake("/dev/video10").loopback();
        let mut slot = Slot::new(dev, W, H, 60, 60, 2).expect("valid slot");

        for _ in 0..5 {
            assert_eq!(
                slot.write(&pixels.planes()).expect("write"),
                WriteOutcome::Written
            );
        }

        assert_eq!(slot.written(), 5);
        assert_eq!(slot.skipped(), 0);
    }

    #[test]
    fn dequeue_error_propagates() {
        let pixels = pixels();
        let mut slot = Slot::new(fake("/dev/video10"), W, H, 60, 60, 1).expect("valid slot");
        // Put one buffer in flight so the next write has something to reap.
        assert_eq!(
            slot.write(&pixels.planes()).expect("write"),
            WriteOutcome::Written
        );

        slot.device_mut().push(Step::NoDevice);

        let err = slot
            .write(&pixels.planes())
            .expect_err("dequeue failure must surface");
        assert!(matches!(err, FanoutError::Device(_)));
    }
}
