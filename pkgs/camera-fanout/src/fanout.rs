use std::path::{Path, PathBuf};

use thiserror::Error;
use tracing::{info, warn};

use crate::pack::{pack_yuyv, PackError, Planes};
use crate::v4l2::sys::{V4L2_PIX_FMT_MJPEG, V4L2_PIX_FMT_YUYV};
use crate::v4l2::{Device, DeviceError};

pub const FOURCC_YUYV: u32 = V4L2_PIX_FMT_YUYV;
pub const FOURCC_MJPEG: u32 = V4L2_PIX_FMT_MJPEG;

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
    #[error("{} has no room for a JPEG: sizeimage {size_image}, smallest buffer {buffer_len}", path.display())]
    NoCapacity {
        path: PathBuf,
        size_image: u32,
        buffer_len: usize,
    },
    #[error("{} is a {kind} slot and cannot take this payload", path.display())]
    WrongKind { path: PathBuf, kind: &'static str },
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
    /// The JPEG is larger than the slot's buffers; it was dropped, never truncated.
    Oversize,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Payload {
    Yuyv,
    Mjpeg { capacity: usize },
}

impl Payload {
    const fn name(self) -> &'static str {
        match self {
            Self::Yuyv => "YUYV",
            Self::Mjpeg { .. } => "MJPEG",
        }
    }
}

/// Whether an app reads the slot.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Reader {
    /// The driver cannot say, so the slot is always written.
    Unknown,
    Absent,
    Streaming,
}

pub struct Slot<D: Device> {
    device: D,
    path: PathBuf,
    payload: Payload,
    width: u32,
    height: u32,
    every: u32,
    input_fps: u32,
    reader: Reader,
    free: Vec<u32>,
    queued: u32,
    written: u64,
    skipped: u64,
    oversize: u64,
}

impl<D: Device> Slot<D> {
    /// A slot that receives packed YUYV frames.
    pub fn new(
        device: D,
        width: u32,
        height: u32,
        fps: u32,
        input_fps: u32,
        buffer_count: u32,
    ) -> Result<Self, FanoutError> {
        if width.checked_rem(2) != Some(0) {
            return Err(FanoutError::OddWidth {
                path: device.path().to_path_buf(),
                width,
            });
        }
        Self::open(
            device,
            width,
            height,
            fps,
            input_fps,
            buffer_count,
            FOURCC_YUYV,
        )
    }

    /// A slot that receives the camera's JPEGs byte for byte, undecoded.
    pub fn passthrough(
        device: D,
        width: u32,
        height: u32,
        fps: u32,
        input_fps: u32,
        buffer_count: u32,
    ) -> Result<Self, FanoutError> {
        Self::open(
            device,
            width,
            height,
            fps,
            input_fps,
            buffer_count,
            FOURCC_MJPEG,
        )
    }

    fn open(
        mut device: D,
        width: u32,
        height: u32,
        fps: u32,
        input_fps: u32,
        buffer_count: u32,
        fourcc: u32,
    ) -> Result<Self, FanoutError> {
        let path = device.path().to_path_buf();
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
        let format = device.set_format(width, height, fourcc, fps)?;
        let granted = device.request_buffers(buffer_count)?;
        if granted == 0 {
            return Err(FanoutError::NoBuffers { path });
        }
        let payload = if fourcc == FOURCC_MJPEG {
            // v4l2loopback sizes MJPEG buffers from sizeimage; never write past either.
            let buffer_len = (0..granted)
                .map(|index| device.buffer(index).map_or(0, <[u8]>::len))
                .min()
                .unwrap_or(0);
            let capacity = usize::try_from(format.size_image)
                .unwrap_or(usize::MAX)
                .min(buffer_len);
            if capacity == 0 {
                return Err(FanoutError::NoCapacity {
                    path,
                    size_image: format.size_image,
                    buffer_len,
                });
            }
            Payload::Mjpeg { capacity }
        } else {
            Payload::Yuyv
        };
        let free = (0..granted).collect();
        device.stream_on()?;
        let reader = match device.watch_readers() {
            Ok(()) => Reader::Absent,
            Err(error) => {
                warn!(device = %path.display(), error = %error, "readers are not reported, the slot is always written");
                Reader::Unknown
            }
        };
        Ok(Self {
            device,
            path,
            payload,
            width,
            height,
            every,
            input_fps,
            reader,
            free,
            queued: 0,
            written: 0,
            skipped: 0,
            oversize: 0,
        })
    }

    /// Whether this camera frame is for the slot: every frame of its rate while an app reads
    /// it, and one a second while none does.
    ///
    /// The one a second is what a new reader sees first: v4l2loopback hands it the last frame
    /// written, which would otherwise be as old as the last reader.
    pub fn wants(&self, frame_no: u64) -> bool {
        let every = match self.reader {
            Reader::Absent => self.input_fps,
            Reader::Streaming | Reader::Unknown => self.every,
        };
        frame_no.checked_rem(u64::from(every)) == Some(0)
    }

    /// Takes in whether an app started or stopped reading. Call before [`Self::wants`].
    pub fn update_reader(&mut self) {
        if self.reader == Reader::Unknown {
            return;
        }
        match self.device.reader_change() {
            Ok(None) => {}
            Ok(Some(streaming)) => {
                let reader = if streaming {
                    Reader::Streaming
                } else {
                    Reader::Absent
                };
                if reader != self.reader {
                    info!(device = %self.path.display(), streaming, "reader changed");
                    self.reader = reader;
                }
            }
            Err(error) => {
                warn!(device = %self.path.display(), error = %error, "readers are no longer reported, the slot is always written");
                self.reader = Reader::Unknown;
            }
        }
    }

    // Returns a free buffer index, or None when the reader still holds every buffer.
    fn reclaim(&mut self) -> Result<Option<u32>, FanoutError> {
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
        let free = self.free.last().copied();
        if free.is_none() {
            self.skipped = self.skipped.saturating_add(1);
        }
        Ok(free)
    }

    fn submit(&mut self, index: u32, bytes_used: u32) -> Result<WriteOutcome, FanoutError> {
        self.device.queue(index, bytes_used)?;
        self.queued = self.queued.saturating_add(1);
        self.free.pop();
        self.written = self.written.saturating_add(1);
        Ok(WriteOutcome::Written)
    }

    fn free_buffer(&mut self, index: u32, needed: usize) -> Result<&mut [u8], FanoutError> {
        let path = &self.path;
        let buf = self
            .device
            .buffer_mut(index)
            .ok_or_else(|| FanoutError::BufferMissing {
                path: path.clone(),
                index,
            })?;
        let len = buf.len();
        buf.get_mut(..needed)
            .ok_or_else(|| FanoutError::BufferTooSmall {
                path: path.clone(),
                index,
                len,
                needed,
            })
    }

    pub fn write(&mut self, planes: &Planes) -> Result<WriteOutcome, FanoutError> {
        if self.payload != Payload::Yuyv {
            return Err(FanoutError::WrongKind {
                path: self.path.clone(),
                kind: self.payload.name(),
            });
        }
        let Some(index) = self.reclaim()? else {
            return Ok(WriteOutcome::Skipped);
        };
        let Some((row_bytes, dst_len, bytes_used)) = yuyv_sizes(self.width, self.height) else {
            return Err(FanoutError::FrameTooLarge {
                path: self.path.clone(),
                width: self.width,
                height: self.height,
            });
        };
        let dst = self.free_buffer(index, dst_len)?;
        pack_yuyv(planes, dst, row_bytes).map_err(|source| FanoutError::Pack {
            path: self.path.clone(),
            source,
        })?;
        self.submit(index, bytes_used)
    }

    /// Copies one JPEG into the slot unchanged; bytesused is the JPEG's length.
    pub fn write_jpeg(&mut self, jpeg: &[u8]) -> Result<WriteOutcome, FanoutError> {
        let Payload::Mjpeg { capacity } = self.payload else {
            return Err(FanoutError::WrongKind {
                path: self.path.clone(),
                kind: self.payload.name(),
            });
        };
        let bytes_used = match u32::try_from(jpeg.len()) {
            Ok(bytes_used) if jpeg.len() <= capacity => bytes_used,
            _ => {
                self.oversize = self.oversize.saturating_add(1);
                return Ok(WriteOutcome::Oversize);
            }
        };
        let Some(index) = self.reclaim()? else {
            return Ok(WriteOutcome::Skipped);
        };
        self.free_buffer(index, jpeg.len())?.copy_from_slice(jpeg);
        self.submit(index, bytes_used)
    }

    pub fn is_passthrough(&self) -> bool {
        matches!(self.payload, Payload::Mjpeg { .. })
    }

    /// The largest JPEG a passthrough slot accepts; None for a YUYV slot.
    pub fn capacity(&self) -> Option<usize> {
        match self.payload {
            Payload::Yuyv => None,
            Payload::Mjpeg { capacity } => Some(capacity),
        }
    }

    pub fn oversize(&self) -> u64 {
        self.oversize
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

    fn wanted(slot: &Slot<FakeDevice>, frames: std::ops::Range<u64>) -> Vec<u64> {
        frames.filter(|frame_no| slot.wants(*frame_no)).collect()
    }

    #[test]
    fn slot_without_a_reader_takes_one_frame_a_second() {
        let device = fake("/dev/video10").reporting_readers();
        let mut slot = Slot::new(device, W, H, 30, 60, 1).expect("valid slot");
        slot.update_reader();
        assert_eq!(wanted(&slot, 0..180), [0, 60, 120]);
    }

    #[test]
    fn slot_follows_its_reader_from_the_next_frame() {
        let device = fake("/dev/video10").reporting_readers();
        let mut slot = Slot::new(device, W, H, 30, 60, 1).expect("valid slot");
        slot.update_reader();

        slot.device_mut().set_reader(true);
        slot.update_reader();
        assert_eq!(wanted(&slot, 61..66), [62, 64]);
        // No news means no change.
        slot.update_reader();
        assert_eq!(wanted(&slot, 61..66), [62, 64]);

        slot.device_mut().set_reader(false);
        slot.update_reader();
        assert!(wanted(&slot, 61..66).is_empty());
    }

    #[test]
    fn slot_is_always_written_when_readers_are_not_reported() {
        let mut slot = Slot::new(fake("/dev/video10"), W, H, 60, 60, 1).expect("valid slot");
        slot.update_reader();
        assert_eq!(wanted(&slot, 0..4), [0, 1, 2, 3]);
    }

    #[test]
    fn slot_is_always_written_once_reader_reports_fail() {
        let device = fake("/dev/video10").reporting_readers();
        let mut slot = Slot::new(device, W, H, 60, 60, 1).expect("valid slot");
        slot.device_mut().fail_reader_report();
        slot.update_reader();
        assert_eq!(wanted(&slot, 1..4), [1, 2, 3]);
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

    const JPEG_CAP: usize = 16;

    fn mjpeg_fake(path: &str) -> FakeDevice {
        FakeDevice::new(PathBuf::from(path), Direction::Output, JPEG_CAP)
    }

    fn jpeg(len: usize, fill: u8) -> Vec<u8> {
        let mut bytes = vec![fill; len];
        bytes[0] = 0xFF;
        bytes[1] = 0xD8;
        bytes
    }

    #[test]
    fn passthrough_sets_mjpeg_at_given_size() {
        let slot =
            Slot::passthrough(mjpeg_fake("/dev/video16"), 1920, 1080, 60, 60, 2).expect("valid");
        let format = slot.device().format().expect("format set");
        assert_eq!(format.fourcc, FOURCC_MJPEG);
        assert_eq!((format.width, format.height), (1920, 1080));
        assert!(slot.is_passthrough());
        assert_eq!(slot.capacity(), Some(JPEG_CAP));
    }

    #[test]
    fn passthrough_allows_odd_width() {
        // MJPEG carries no pixel pairs, so the YUYV width rule does not apply.
        assert!(Slot::passthrough(mjpeg_fake("/dev/video16"), 3, H, 60, 60, 1).is_ok());
    }

    #[test]
    fn passthrough_capacity_is_smaller_of_sizeimage_and_buffer() {
        let dev = mjpeg_fake("/dev/video16").with_size_image(10);
        let slot = Slot::passthrough(dev, W, H, 60, 60, 1).expect("valid");
        assert_eq!(slot.capacity(), Some(10));
    }

    #[test]
    fn passthrough_with_zero_capacity_is_rejected() {
        let dev = mjpeg_fake("/dev/video16").with_size_image(0);
        let err = Slot::passthrough(dev, W, H, 60, 60, 1)
            .err()
            .expect("zero sizeimage is rejected");
        assert!(matches!(err, FanoutError::NoCapacity { .. }));
    }

    #[test]
    fn passthrough_copies_bytes_unchanged_with_per_frame_bytesused() {
        let mut slot =
            Slot::passthrough(mjpeg_fake("/dev/video16"), W, H, 60, 60, 2).expect("valid");
        let small = jpeg(6, 0x11);
        let big = jpeg(JPEG_CAP, 0x22);

        assert_eq!(
            slot.write_jpeg(&small).expect("write"),
            WriteOutcome::Written
        );
        assert_eq!(slot.write_jpeg(&big).expect("write"), WriteOutcome::Written);

        let queued = slot.device().written();
        assert_eq!(queued.len(), 2);
        assert_eq!(queued[0].1, 6);
        assert_eq!(&queued[0].2[..6], small.as_slice());
        assert_eq!(queued[1].1, JPEG_CAP as u32);
        assert_eq!(queued[1].2.as_slice(), big.as_slice());
        assert_eq!(slot.written(), 2);
    }

    #[test]
    fn passthrough_rejects_oversize_frame_without_truncating() {
        let mut slot =
            Slot::passthrough(mjpeg_fake("/dev/video16"), W, H, 60, 60, 2).expect("valid");

        assert_eq!(
            slot.write_jpeg(&jpeg(JPEG_CAP + 1, 0x33)).expect("write"),
            WriteOutcome::Oversize
        );

        assert!(slot.device().written().is_empty());
        assert_eq!(slot.oversize(), 1);
        assert_eq!(slot.written(), 0);
        assert_eq!(slot.skipped(), 0);
        // The next frame that fits still goes out.
        assert_eq!(
            slot.write_jpeg(&jpeg(4, 0x44)).expect("write"),
            WriteOutcome::Written
        );
    }

    #[test]
    fn passthrough_skips_when_reader_holds_every_buffer() {
        let mut slot =
            Slot::passthrough(mjpeg_fake("/dev/video16"), W, H, 60, 60, 1).expect("valid");
        assert_eq!(
            slot.write_jpeg(&jpeg(4, 1)).expect("write"),
            WriteOutcome::Written
        );
        slot.device_mut().push(Step::Again);
        assert_eq!(
            slot.write_jpeg(&jpeg(4, 2)).expect("write"),
            WriteOutcome::Skipped
        );
        assert_eq!(slot.skipped(), 1);
    }

    #[test]
    fn passthrough_terminates_on_loopback_dequeue() {
        let dev = mjpeg_fake("/dev/video16").loopback();
        let mut slot = Slot::passthrough(dev, W, H, 60, 60, 2).expect("valid");
        for _ in 0..5 {
            assert_eq!(
                slot.write_jpeg(&jpeg(4, 1)).expect("write"),
                WriteOutcome::Written
            );
        }
        assert_eq!(slot.written(), 5);
    }

    #[test]
    fn slot_kinds_refuse_the_other_payload() {
        let pixels = pixels();
        let mut mjpeg =
            Slot::passthrough(mjpeg_fake("/dev/video16"), W, H, 60, 60, 1).expect("valid");
        let mut yuyv = Slot::new(fake("/dev/video10"), W, H, 60, 60, 1).expect("valid");

        assert!(matches!(
            mjpeg.write(&pixels.planes()),
            Err(FanoutError::WrongKind { .. })
        ));
        assert!(matches!(
            yuyv.write_jpeg(&jpeg(4, 1)),
            Err(FanoutError::WrongKind { .. })
        ));
        assert!(!yuyv.is_passthrough());
        assert_eq!(yuyv.capacity(), None);
    }
}
