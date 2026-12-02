use std::path::PathBuf;

use rustix::io::Errno;
use thiserror::Error;

use crate::config::{ConfigError, Mode};
use crate::decode::DecodeError;
use crate::fanout::{FanoutError, Slot};
use crate::scale::ScaleError;
use crate::stats::StatsError;
use crate::v4l2::{Device, DeviceError};

#[derive(Debug, Error)]
pub enum RunError {
    #[error("invalid configuration: {0}")]
    Config(ConfigError),
    #[error("loopback {} could not be set up: {source}", path.display())]
    Loopback {
        path: PathBuf,
        source: FanoutError,
    },
    #[error("camera: {0}")]
    Camera(DeviceError),
    #[error("camera buffer {index} holds {bytes_used} bytes, which is not a valid JPEG range")]
    CameraBuffer { index: u32, bytes_used: u32 },
    #[error("camera {} sent no frame for {after_ms} ms", path.display())]
    CameraSilent { path: PathBuf, after_ms: u64 },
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

pub struct Pipeline<O: Device> {
    slots: Vec<Slot<O>>,
}

impl<O: Device> Pipeline<O> {
    pub fn new(_input: Mode, slots: Vec<Slot<O>>) -> Result<Self, RunError> {
        Ok(Self { slots })
    }

    pub fn process(&mut self, _jpeg: &[u8]) -> Result<(), RunError> {
        Ok(())
    }

    pub fn slots(&self) -> &[Slot<O>] {
        &self.slots
    }

    pub fn scaler_count(&self) -> usize {
        0
    }

    pub fn stats_line(&self, _window_ms: u64) -> String {
        String::new()
    }

    pub fn reset_stats(&mut self) {}
}

#[cfg(test)]
// Test fixtures panic on bad setup; frame sizes are literal and small.
#[allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)]
mod tests {
    use std::path::PathBuf;

    use turbojpeg::{Compressor, Image, PixelFormat, Subsamp};

    use super::*;
    use crate::v4l2::fake::{FakeDevice, Step};
    use crate::v4l2::Direction;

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
        assert_eq!(config.exit_code(), 2, "config");
        assert_eq!(loopback.exit_code(), 3, "loopback");
        assert_eq!(silent.exit_code(), 1, "camera silent");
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
