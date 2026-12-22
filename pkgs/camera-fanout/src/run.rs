use std::path::{Path, PathBuf};
use std::thread;
use std::time::{Duration, Instant};

use rustix::event::{poll, PollFd, PollFlags, Timespec};
use rustix::io::Errno;
use sd_notify::NotifyState;
use thiserror::Error;
use tracing::{debug, info, warn};

use crate::config::{ConfigError, Mode, Output, Sink};
use crate::decode::{DecodeError, DecodedFrame, Decoder};
use crate::fanout::{FanoutError, Slot, WriteOutcome};
use crate::pack::{Planes, Subsampling};
use crate::scale::{FrameScaler, ScaleError};
use crate::stats::{Stats, StatsError};
use crate::supervisor::{errno_name, State, Supervisor};
use crate::v4l2::sys::V4L2_PIX_FMT_MJPEG;
use crate::v4l2::{Dequeued, Device, DeviceError, Direction, V4l2Device};

// Double buffering: a reader at its own rate never needs more than two frames in flight.
const BUFFERS_PER_SLOT: u32 = 2;
// Four capture buffers leave room to hold one frame in fan-out while the driver fills the rest.
const CAMERA_BUFFERS: u32 = 4;
const CAMERA_SILENCE: Duration = Duration::from_secs(2);
const STATS_INTERVAL: Duration = Duration::from_secs(60);
// WatchdogSec is 5 s and the longest backoff is 5 s, so one long sleep could let the watchdog lapse.
const WATCHDOG_SLICE: Duration = Duration::from_secs(1);

#[derive(Debug, Error)]
pub enum RunError {
    #[error("invalid configuration: {0}")]
    Config(ConfigError),
    #[error("loopback {} could not be set up: {source}", path.display())]
    Loopback { path: PathBuf, source: FanoutError },
    #[error("camera: {0}")]
    Camera(DeviceError),
    #[error("camera buffer {index} holds {bytes_used} bytes, which is not a valid JPEG range")]
    CameraBuffer { index: u32, bytes_used: u32 },
    #[error("camera {} sent no frame for {after_ms} ms", path.display())]
    CameraSilent { path: PathBuf, after_ms: u64 },
    #[error("camera {} gave up after {after_ms} ms of failed reopens", path.display())]
    CameraGaveUp { path: PathBuf, after_ms: u64 },
    #[error("decoder could not be created: {0}")]
    DecoderInit(DecodeError),
    #[error("frame decode failed: {0}")]
    Decode(DecodeError),
    #[error("scaler for {width}x{height} failed: {source}")]
    Scale {
        width: u32,
        height: u32,
        source: ScaleError,
    },
    #[error("stats: {0}")]
    Stats(StatsError),
    #[error("poll on the camera failed: {0}")]
    Poll(Errno),
}

impl RunError {
    pub fn exit_code(&self) -> u8 {
        match self {
            Self::Config(_) => 2,
            Self::Loopback { .. } => 3,
            _ => 1,
        }
    }
}

const fn chroma_divisors(sub: Subsampling) -> (u32, u32) {
    match sub {
        Subsampling::S422 => (2, 1),
        Subsampling::S420 => (2, 2),
    }
}

fn micros(elapsed: Duration) -> u64 {
    u64::try_from(elapsed.as_micros()).unwrap_or(u64::MAX)
}

fn build_scalers(
    input: &Mode,
    sizes: &[(u32, u32)],
    sub: Subsampling,
) -> Result<Vec<FrameScaler>, RunError> {
    let (div_w, div_h) = chroma_divisors(sub);
    sizes
        .iter()
        .map(|&(width, height)| {
            FrameScaler::new(input.width, input.height, width, height, div_w, div_h).map_err(
                |source| RunError::Scale {
                    width,
                    height,
                    source,
                },
            )
        })
        .collect()
}

fn log_slot_error(path: &Path, error: &FanoutError) {
    match error {
        FanoutError::Device(DeviceError::Ioctl { op, errno, .. }) => {
            warn!(device = %path.display(), op = %op, errno = %errno_name(*errno), "slot error");
        }
        other => warn!(device = %path.display(), error = %other, "slot error"),
    }
}

fn record_outcome(stats: &mut Stats, index: usize, outcome: WriteOutcome) -> Result<(), RunError> {
    match outcome {
        WriteOutcome::Written => stats.record_slot(index, true),
        WriteOutcome::Skipped => stats.record_slot(index, false),
        WriteOutcome::Oversize => stats.record_oversize(index),
    }
    .map_err(RunError::Stats)
}

fn write_slot<O: Device>(
    slot: &mut Slot<O>,
    index: usize,
    planes: &Planes,
    stats: &mut Stats,
) -> Result<(), RunError> {
    match slot.write(planes) {
        Ok(outcome) => record_outcome(stats, index, outcome),
        Err(error) => {
            log_slot_error(slot.path(), &error);
            Ok(())
        }
    }
}

fn write_passthrough<O: Device>(
    slot: &mut Slot<O>,
    index: usize,
    jpeg: &[u8],
    stats: &mut Stats,
) -> Result<(), RunError> {
    match slot.write_jpeg(jpeg) {
        Ok(outcome) => record_outcome(stats, index, outcome),
        Err(error) => {
            log_slot_error(slot.path(), &error);
            Ok(())
        }
    }
}

/// Where a slot's frames come from.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Target {
    /// Decoded at the input size, packed without scaling.
    Native,
    /// Decoded, then scaled by the scaler at this index.
    Scaled(usize),
    /// The camera's JPEG, copied undecoded.
    Passthrough,
}

struct FanOut<O: Device> {
    input: Mode,
    slots: Vec<Slot<O>>,
    slot_target: Vec<Target>,
    sizes: Vec<(u32, u32)>,
    scalers: Vec<FrameScaler>,
    subsampling: Option<Subsampling>,
    frame_no: u64,
    stats: Stats,
}

impl<O: Device> FanOut<O> {
    /// Numbers the next camera frame; every slot's cadence counts camera frames.
    fn next_frame(&mut self) -> u64 {
        self.stats.record_frame();
        for slot in &mut self.slots {
            slot.update_reader();
        }
        let frame_no = self.frame_no;
        self.frame_no = frame_no.wrapping_add(1);
        frame_no
    }

    fn pass_through(&mut self, jpeg: &[u8], frame_no: u64) -> Result<(), RunError> {
        for (slot_index, (slot, target)) in self
            .slots
            .iter_mut()
            .zip(self.slot_target.iter())
            .enumerate()
        {
            if *target == Target::Passthrough && slot.wants(frame_no) {
                write_passthrough(slot, slot_index, jpeg, &mut self.stats)?;
            }
        }
        Ok(())
    }

    fn wants_decoded(&self, frame_no: u64) -> bool {
        self.slots
            .iter()
            .zip(self.slot_target.iter())
            .any(|(slot, target)| *target != Target::Passthrough && slot.wants(frame_no))
    }

    fn fan_out(
        &mut self,
        frame: &DecodedFrame<'_>,
        decode_elapsed: Duration,
        frame_no: u64,
    ) -> Result<(), RunError> {
        let Self {
            input,
            slots,
            slot_target,
            sizes,
            scalers,
            subsampling,
            stats,
            ..
        } = self;

        stats.record_decode(micros(decode_elapsed));

        if *subsampling != Some(frame.subsampling) {
            if let Some(previous) = *subsampling {
                info!(previous = ?previous, current = ?frame.subsampling, "chroma subsampling changed, rebuilding scalers");
            }
            *scalers = build_scalers(input, sizes.as_slice(), frame.subsampling)?;
            *subsampling = Some(frame.subsampling);
        }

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
        for (slot_index, (slot, target)) in slots.iter_mut().zip(slot_target.iter()).enumerate() {
            if *target == Target::Native && slot.wants(frame_no) {
                write_slot(slot, slot_index, &native, stats)?;
            }
        }

        let (div_w, _) = chroma_divisors(frame.subsampling);
        for (scaler_index, (scaler, &(width, height))) in
            scalers.iter_mut().zip(sizes.iter()).enumerate()
        {
            let wanted = slots.iter().zip(slot_target.iter()).any(|(slot, target)| {
                *target == Target::Scaled(scaler_index) && slot.wants(frame_no)
            });
            if !wanted {
                continue;
            }
            let (y, u, v) =
                scaler
                    .scale(frame.y, frame.u, frame.v)
                    .map_err(|source| RunError::Scale {
                        width,
                        height,
                        source,
                    })?;
            let planes = Planes {
                y,
                u,
                v,
                width: width as usize,
                height: height as usize,
                y_stride: width as usize,
                uv_stride: width.div_ceil(div_w) as usize,
                sub: frame.subsampling,
            };
            for (slot_index, (slot, target)) in slots.iter_mut().zip(slot_target.iter()).enumerate()
            {
                if *target == Target::Scaled(scaler_index) && slot.wants(frame_no) {
                    write_slot(slot, slot_index, &planes, stats)?;
                }
            }
        }
        Ok(())
    }
}

pub struct Pipeline<O: Device> {
    /// None when every slot is passthrough: nothing needs a decoded frame.
    decoder: Option<Decoder>,
    fanout: FanOut<O>,
}

fn decode_for<'d, O: Device>(
    decoder: &'d mut Option<Decoder>,
    fanout: &FanOut<O>,
    jpeg: &[u8],
    frame_no: u64,
) -> Result<Option<DecodedFrame<'d>>, RunError> {
    let Some(decoder) = decoder else {
        return Ok(None);
    };
    if !fanout.wants_decoded(frame_no) {
        return Ok(None);
    }
    decoder.decode(jpeg).map(Some).map_err(RunError::Decode)
}

impl<O: Device> Pipeline<O> {
    pub fn new(input: Mode, slots: Vec<Slot<O>>) -> Result<Self, RunError> {
        let mut sizes: Vec<(u32, u32)> = Vec::new();
        let mut slot_target = Vec::with_capacity(slots.len());
        for slot in &slots {
            if slot.is_passthrough() {
                slot_target.push(Target::Passthrough);
                continue;
            }
            let size = (slot.width(), slot.height());
            if size == (input.width, input.height) {
                slot_target.push(Target::Native);
                continue;
            }
            let index = match sizes.iter().position(|known| *known == size) {
                Some(index) => index,
                None => {
                    sizes.push(size);
                    sizes.len().saturating_sub(1)
                }
            };
            slot_target.push(Target::Scaled(index));
        }
        let decoder = if slot_target.iter().all(|t| *t == Target::Passthrough) {
            None
        } else {
            Some(Decoder::new(input.width, input.height).map_err(RunError::DecoderInit)?)
        };
        let paths: Vec<String> = slots
            .iter()
            .map(|slot| slot.path().display().to_string())
            .collect();
        Ok(Self {
            decoder,
            fanout: FanOut {
                input,
                slots,
                slot_target,
                sizes,
                scalers: Vec::new(),
                subsampling: None,
                frame_no: 0,
                stats: Stats::new(&paths),
            },
        })
    }

    pub fn decodes(&self) -> bool {
        self.decoder.is_some()
    }

    pub fn process(&mut self, jpeg: &[u8]) -> Result<(), RunError> {
        let Self { decoder, fanout } = self;
        let frame_no = fanout.next_frame();
        fanout.pass_through(jpeg, frame_no)?;
        let started = Instant::now();
        match decode_for(decoder, fanout, jpeg, frame_no)? {
            Some(frame) => fanout.fan_out(&frame, started.elapsed(), frame_no),
            None => Ok(()),
        }
    }

    /// Passthrough slots get the bytes first, then the camera buffer is queued
    /// back as soon as decoding no longer needs it.
    pub fn process_dequeued<C: Device>(
        &mut self,
        camera: &mut C,
        dequeued: Dequeued,
    ) -> Result<(), RunError> {
        let Self { decoder, fanout } = self;
        let frame_no = fanout.next_frame();
        let jpeg = camera.buffer(dequeued.index).and_then(|buf| {
            let used = usize::try_from(dequeued.bytes_used).ok()?;
            buf.get(..used)
        });
        let started = Instant::now();
        let decoded = match jpeg {
            Some(jpeg) => fanout
                .pass_through(jpeg, frame_no)
                .and_then(|()| decode_for(decoder, fanout, jpeg, frame_no)),
            None => Err(RunError::CameraBuffer {
                index: dequeued.index,
                bytes_used: dequeued.bytes_used,
            }),
        };
        let decode_elapsed = started.elapsed();
        camera.queue(dequeued.index, 0).map_err(RunError::Camera)?;
        match decoded? {
            Some(frame) => fanout.fan_out(&frame, decode_elapsed, frame_no),
            None => Ok(()),
        }
    }

    pub fn slots(&self) -> &[Slot<O>] {
        &self.fanout.slots
    }

    pub fn scaler_count(&self) -> usize {
        self.fanout.scalers.len()
    }

    pub fn stats_line(&self, window_ms: u64) -> String {
        self.fanout.stats.format_line(window_ms)
    }

    pub fn reset_stats(&mut self) {
        self.fanout.stats.reset();
    }

    pub fn record_reopen(&mut self) {
        self.fanout.stats.record_reopen();
    }
}

pub fn open_slots(outputs: &[Output], input: &Mode) -> Result<Vec<Slot<V4l2Device>>, RunError> {
    outputs
        .iter()
        .map(|output| {
            let device =
                V4l2Device::open(&output.path, Direction::Output, true).map_err(|error| {
                    RunError::Loopback {
                        path: output.path.clone(),
                        source: FanoutError::Device(error),
                    }
                })?;
            let mode = output.mode(input);
            let open = match output.sink {
                Sink::Yuyv(_) => Slot::new,
                Sink::Mjpeg => Slot::passthrough,
            };
            open(
                device,
                mode.width,
                mode.height,
                mode.fps,
                input.fps,
                BUFFERS_PER_SLOT,
            )
            .map_err(|source| RunError::Loopback {
                path: output.path.clone(),
                source,
            })
        })
        .collect()
}

pub struct Camera {
    dev: V4l2Device,
}

impl Camera {
    pub fn open(path: &Path, mode: &Mode) -> Result<Self, RunError> {
        let mut dev = V4l2Device::open(path, Direction::Capture, true).map_err(RunError::Camera)?;
        dev.set_format(mode.width, mode.height, V4L2_PIX_FMT_MJPEG, mode.fps)
            .map_err(RunError::Camera)?;
        let granted = dev
            .request_buffers(CAMERA_BUFFERS)
            .map_err(RunError::Camera)?;
        for index in 0..granted {
            dev.queue(index, 0).map_err(RunError::Camera)?;
        }
        dev.stream_on().map_err(RunError::Camera)?;
        Ok(Self { dev })
    }
}

fn wait_readable(camera: &Camera, path: &Path) -> Result<(), RunError> {
    let fd = camera.dev.poll_fd().ok_or(RunError::Poll(Errno::BADF))?;
    let mut fds = [PollFd::new(&fd, PollFlags::IN)];
    let timeout = Timespec {
        tv_sec: i64::try_from(CAMERA_SILENCE.as_secs()).unwrap_or(i64::MAX),
        tv_nsec: 0,
    };
    match poll(&mut fds, Some(&timeout)) {
        Ok(0) => Err(RunError::CameraSilent {
            path: path.to_path_buf(),
            after_ms: u64::try_from(CAMERA_SILENCE.as_millis()).unwrap_or(u64::MAX),
        }),
        Ok(_) => Ok(()),
        // An interrupted poll is harmless: the dequeue loop finds nothing and the next poll waits again.
        Err(Errno::INTR) => Ok(()),
        Err(errno) => Err(RunError::Poll(errno)),
    }
}

fn notify(states: &[NotifyState<'_>]) {
    if let Err(error) = sd_notify::notify(states) {
        debug!(error = %error, "systemd notify failed");
    }
}

fn millis(elapsed: Duration) -> u64 {
    u64::try_from(elapsed.as_millis()).unwrap_or(u64::MAX)
}

// Camera failures that trigger a reopen, with the operation and errno to log.
fn reopen_cause(error: &RunError) -> Option<(&'static str, String)> {
    match error {
        RunError::CameraSilent { .. } => Some(("poll", errno_name(Errno::TIMEDOUT))),
        RunError::Camera(DeviceError::Open { errno, .. }) => Some(("open", errno_name(*errno))),
        RunError::Camera(DeviceError::Ioctl { op, errno, .. }) => Some((*op, errno_name(*errno))),
        RunError::Camera(DeviceError::Mmap { errno, .. }) => Some(("mmap", errno_name(*errno))),
        RunError::Camera(_) => Some(("none", String::from("none"))),
        _ => None,
    }
}

// Drops the camera and records the failure. Errors that are not camera failures are returned.
fn camera_failed(
    error: RunError,
    device: &Path,
    camera: &mut Option<Camera>,
    supervisor: &mut Supervisor,
    pipeline: &mut Pipeline<V4l2Device>,
) -> Result<(), RunError> {
    let Some((op, errno)) = reopen_cause(&error) else {
        return Err(error);
    };
    *camera = None;
    let now = Instant::now();
    let backoff = supervisor.on_failure(now);
    pipeline.record_reopen();
    warn!(
        device = %device.display(),
        op = %op,
        errno = %errno,
        backoff_ms = millis(backoff.unwrap_or(Duration::ZERO)),
        "camera reopen"
    );
    Ok(())
}

// One wakeup: wait for the camera, then drain every buffer it has ready. Camera errors are returned to the caller.
fn stream_batch(
    open: &mut Camera,
    device: &Path,
    pipeline: &mut Pipeline<V4l2Device>,
    supervisor: &mut Supervisor,
    ready_sent: &mut bool,
) -> Result<(), RunError> {
    wait_readable(open, device)?;
    let mut processed = false;
    while let Some(dequeued) = open.dev.dequeue().map_err(RunError::Camera)? {
        match pipeline.process_dequeued(&mut open.dev, dequeued) {
            Ok(()) => {
                supervisor.on_frame(Instant::now());
                processed = true;
                if !*ready_sent {
                    notify(&[NotifyState::Ready]);
                    *ready_sent = true;
                }
            }
            Err(error @ RunError::Decode(_)) => warn!(error = %error, "decode error"),
            Err(error @ (RunError::CameraBuffer { .. } | RunError::Scale { .. })) => {
                warn!(error = %error, "frame dropped");
            }
            Err(error) => return Err(error),
        }
    }
    if processed {
        notify(&[NotifyState::Watchdog]);
    }
    Ok(())
}

pub fn run(input: Mode, device: PathBuf, outputs: Vec<Output>) -> Result<(), RunError> {
    let slots = open_slots(&outputs, &input)?;
    let mut pipeline = Pipeline::new(input.clone(), slots)?;
    let mut supervisor = Supervisor::new();
    let mut camera: Option<Camera> = None;
    let mut ready_sent = false;
    let mut window_started = Instant::now();
    loop {
        match supervisor.state() {
            State::Opening => match Camera::open(&device, &input) {
                Ok(opened) => {
                    camera = Some(opened);
                    supervisor.on_opened(Instant::now());
                }
                Err(error) => {
                    camera_failed(error, &device, &mut camera, &mut supervisor, &mut pipeline)?
                }
            },
            State::Streaming => {
                // Streaming is only entered right after a successful open, so the camera is present.
                let Some(open) = camera.as_mut() else {
                    return Err(RunError::Poll(Errno::BADF));
                };
                if let Err(error) = stream_batch(
                    open,
                    &device,
                    &mut pipeline,
                    &mut supervisor,
                    &mut ready_sent,
                ) {
                    camera_failed(error, &device, &mut camera, &mut supervisor, &mut pipeline)?;
                }
            }
            State::Backoff { until } => {
                notify(&[NotifyState::Watchdog]);
                thread::sleep(
                    until
                        .saturating_duration_since(Instant::now())
                        .min(WATCHDOG_SLICE),
                );
                supervisor.poll_backoff(Instant::now());
            }
            State::Exit(_) => {
                return Err(RunError::CameraGaveUp {
                    path: device.clone(),
                    after_ms: millis(supervisor.failing_for(Instant::now())),
                });
            }
        }
        if window_started.elapsed() >= STATS_INTERVAL {
            let window_ms = u64::try_from(window_started.elapsed().as_millis()).unwrap_or(u64::MAX);
            info!("{}", pipeline.stats_line(window_ms));
            pipeline.reset_stats();
            window_started = Instant::now();
        }
    }
}

#[cfg(test)]
// Test fixtures panic on bad setup; frame sizes are literal and small.
#[allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::panic,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)]
mod tests {
    use std::path::PathBuf;

    use turbojpeg::{Compressor, Image, PixelFormat, Subsamp};

    use super::*;
    use crate::v4l2::fake::{FakeDevice, Step};

    const INPUT: Mode = Mode {
        width: 64,
        height: 32,
        fps: 60,
    };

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

    fn jpeg_422(width: usize, height: usize) -> Vec<u8> {
        let rgb = pattern_rgb(width, height);
        let mut compressor = Compressor::new().unwrap();
        compressor.set_quality(90).unwrap();
        compressor.set_subsamp(Subsamp::Sub2x1).unwrap();
        compressor
            .compress_to_vec(Image {
                pixels: rgb.as_slice(),
                width,
                pitch: width * 3,
                height,
                format: PixelFormat::RGB,
            })
            .unwrap()
    }

    fn slot(path: &str, width: u32, height: u32, fps: u32, script: Vec<Step>) -> Slot<FakeDevice> {
        let buffer_len = width as usize * height as usize * 2;
        let mut device = FakeDevice::new(PathBuf::from(path), Direction::Output, buffer_len);
        for step in script {
            device.push(step);
        }
        Slot::new(device, width, height, fps, INPUT.fps, 2).unwrap()
    }

    fn frame() -> Vec<u8> {
        jpeg_422(64, 32)
    }

    fn passthrough(path: &str, buffer_len: usize) -> Slot<FakeDevice> {
        let device = FakeDevice::new(PathBuf::from(path), Direction::Output, buffer_len);
        Slot::passthrough(device, INPUT.width, INPUT.height, INPUT.fps, INPUT.fps, 2).unwrap()
    }

    #[test]
    fn passthrough_slot_receives_the_jpeg_unchanged() {
        let jpeg = frame();
        let slots = vec![passthrough("/dev/video16", 8192)];
        let mut pipeline = Pipeline::new(INPUT, slots).unwrap();
        pipeline.process(&jpeg).unwrap();
        let written = pipeline.slots()[0].device().written();
        assert_eq!(written.len(), 1);
        assert_eq!(
            written[0].1 as usize,
            jpeg.len(),
            "bytesused is the JPEG length"
        );
        assert_eq!(&written[0].2[..jpeg.len()], jpeg.as_slice());
    }

    #[test]
    fn passthrough_only_pipeline_does_not_decode() {
        // A corrupt JPEG would fail decode; with no YUYV slot nothing decodes it.
        let slots = vec![passthrough("/dev/video16", 8192)];
        let mut pipeline = Pipeline::new(INPUT, slots).unwrap();
        assert!(!pipeline.decodes());
        pipeline.process(&[0u8; 16]).unwrap();
        assert_eq!(pipeline.slots()[0].written(), 1);
        let line = pipeline.stats_line(1000);
        assert!(line.contains("input_fps=1.0"), "line: {line}");
    }

    #[test]
    fn passthrough_is_written_even_when_decode_fails() {
        let slots = vec![
            passthrough("/dev/video16", 8192),
            slot("/dev/video10", 64, 32, 60, vec![]),
        ];
        let mut pipeline = Pipeline::new(INPUT, slots).unwrap();
        assert!(pipeline.decodes());
        let result = pipeline.process(&[0u8; 16]);
        assert!(matches!(result, Err(RunError::Decode(_))), "got {result:?}");
        pipeline.process(&frame()).unwrap();
        assert_eq!(pipeline.slots()[0].written(), 2, "passthrough slot");
        assert_eq!(pipeline.slots()[1].written(), 1, "YUYV slot");
    }

    #[test]
    fn oversize_jpeg_is_counted_and_yuyv_slots_still_written() {
        let slots = vec![
            passthrough("/dev/video16", 16),
            slot("/dev/video10", 64, 32, 60, vec![]),
        ];
        let mut pipeline = Pipeline::new(INPUT, slots).unwrap();
        pipeline.process(&frame()).unwrap();
        assert!(pipeline.slots()[0].device().written().is_empty());
        assert_eq!(pipeline.slots()[1].written(), 1);
        let line = pipeline.stats_line(1000);
        assert!(line.contains(" video16=0/0/1"), "line: {line}");
    }

    #[test]
    fn process_dequeued_passes_camera_bytes_through_and_requeues() {
        let jpeg = frame();
        let mut camera = FakeDevice::new(PathBuf::from("/dev/video0"), Direction::Capture, 8192);
        camera.request_buffers(1).unwrap();
        camera.queue(0, 0).unwrap();
        camera.push(Step::Frame(jpeg.clone()));
        camera.push(Step::Frame(jpeg.clone()));
        let slots = vec![passthrough("/dev/video16", 8192)];
        let mut pipeline = Pipeline::new(INPUT, slots).unwrap();
        for _ in 0..2 {
            // Only one capture buffer: the second dequeue works only if the first was queued back.
            let dequeued = camera.dequeue().unwrap().expect("frame ready");
            pipeline.process_dequeued(&mut camera, dequeued).unwrap();
        }
        let written = pipeline.slots()[0].device().written();
        assert_eq!(written.len(), 2);
        assert_eq!(&written[1].2[..jpeg.len()], jpeg.as_slice());
    }

    #[test]
    fn native_and_scaled_slots_both_receive_frames() {
        let slots = vec![
            slot("/dev/video10", 64, 32, 60, vec![]),
            slot("/dev/video11", 32, 16, 30, vec![]),
        ];
        let mut pipeline = Pipeline::new(INPUT, slots).unwrap();
        for _ in 0..4 {
            pipeline.process(&frame()).unwrap();
        }
        let [native, scaled] = pipeline.slots() else {
            panic!("two slots expected");
        };
        assert_eq!(native.written(), 4, "native slot written count");
        assert_eq!(scaled.written(), 2, "scaled slot written count");
        let used: Vec<u32> = scaled.device().written().iter().map(|w| w.1).collect();
        assert_eq!(used, vec![32 * 16 * 2, 32 * 16 * 2]);
    }

    /// A YUYV slot at the input size whose device says whether it is read.
    fn reported_slot(path: &str) -> Slot<FakeDevice> {
        let (width, height) = (INPUT.width, INPUT.height);
        let buffer_len = width as usize * height as usize * 2;
        let device =
            FakeDevice::new(PathBuf::from(path), Direction::Output, buffer_len).reporting_readers();
        Slot::new(device, width, height, INPUT.fps, INPUT.fps, 2).unwrap()
    }

    #[test]
    fn frames_nobody_reads_are_not_decoded() {
        let mut pipeline = Pipeline::new(INPUT, vec![reported_slot("/dev/video14")]).unwrap();
        pipeline.process(&frame()).unwrap();
        // Decoding any of these would fail, so succeeding shows they were not decoded.
        for _ in 1..60 {
            pipeline.process(&[0u8; 16]).unwrap();
        }
        pipeline.process(&frame()).unwrap();
        assert_eq!(pipeline.slots()[0].written(), 2, "one frame a second");
    }

    #[test]
    fn a_new_reader_gets_the_next_frame() {
        let mut pipeline = Pipeline::new(INPUT, vec![reported_slot("/dev/video14")]).unwrap();
        pipeline.process(&frame()).unwrap();
        pipeline.process(&frame()).unwrap();
        assert_eq!(pipeline.slots()[0].written(), 1, "nobody reads yet");
        pipeline.fanout.slots[0].device_mut().set_reader(true);
        pipeline.process(&frame()).unwrap();
        assert_eq!(pipeline.slots()[0].written(), 2);
    }

    #[test]
    fn slots_sharing_a_size_share_one_scaler() {
        let slots = vec![
            slot("/dev/video10", 32, 16, 60, vec![]),
            slot("/dev/video11", 32, 16, 60, vec![]),
            slot("/dev/video12", 64, 32, 60, vec![]),
        ];
        let mut pipeline = Pipeline::new(INPUT, slots).unwrap();
        pipeline.process(&frame()).unwrap();
        assert_eq!(pipeline.scaler_count(), 1);
    }

    #[test]
    fn one_failing_slot_does_not_stop_the_others() {
        let slots = vec![
            slot("/dev/video10", 64, 32, 60, vec![Step::NoDevice]),
            slot("/dev/video11", 32, 16, 60, vec![]),
        ];
        let mut pipeline = Pipeline::new(INPUT, slots).unwrap();
        pipeline.process(&frame()).unwrap();
        assert_eq!(pipeline.slots()[1].written(), 1, "healthy slot written");
    }

    #[test]
    fn corrupt_jpeg_is_an_error_not_a_panic() {
        let slots = vec![slot("/dev/video10", 64, 32, 60, vec![])];
        let mut pipeline = Pipeline::new(INPUT, slots).unwrap();
        let result = pipeline.process(&[0u8; 16]);
        assert!(matches!(result, Err(RunError::Decode(_))), "got {result:?}");
        pipeline.process(&frame()).unwrap();
        assert_eq!(pipeline.slots()[0].written(), 1, "frame after corrupt one");
    }

    #[test]
    fn exit_codes() {
        let config = RunError::Config(ConfigError::InputZeroFps { mode: INPUT });
        let loopback = RunError::Loopback {
            path: PathBuf::from("/dev/video10"),
            source: FanoutError::NoBuffers {
                path: PathBuf::from("/dev/video10"),
            },
        };
        let silent = RunError::CameraSilent {
            path: PathBuf::from("/dev/video0"),
            after_ms: 2000,
        };
        let gave_up = RunError::CameraGaveUp {
            path: PathBuf::from("/dev/webcam"),
            after_ms: 60_000,
        };
        assert_eq!(config.exit_code(), 2, "config");
        assert_eq!(loopback.exit_code(), 3, "loopback");
        assert_eq!(silent.exit_code(), 1, "camera silent");
        assert_eq!(gave_up.exit_code(), 1, "camera gave up");
    }

    #[test]
    fn record_reopen_shows_in_stats_line() {
        let slots = vec![slot("/dev/video10", 64, 32, 60, vec![])];
        let mut pipeline = Pipeline::new(INPUT, slots).unwrap();
        pipeline.record_reopen();
        assert!(
            pipeline.stats_line(1000).contains(" reopens=1"),
            "line: {}",
            pipeline.stats_line(1000)
        );
    }

    #[test]
    fn stats_line_lists_each_slot() {
        let slots = vec![
            slot("/dev/video10", 64, 32, 60, vec![]),
            slot("/dev/video11", 32, 16, 30, vec![]),
        ];
        let mut pipeline = Pipeline::new(INPUT, slots).unwrap();
        pipeline.process(&frame()).unwrap();
        pipeline.process(&frame()).unwrap();
        let line = pipeline.stats_line(1000);
        assert!(line.contains(" video10=2/0"), "line: {line}");
        assert!(line.contains(" video11=1/0"), "line: {line}");
    }
}
