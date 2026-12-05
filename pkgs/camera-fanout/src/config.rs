use std::collections::HashSet;
use std::fmt;
use std::num::ParseIntError;
use std::path::{Path, PathBuf};

use thiserror::Error;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Mode {
    pub width: u32,
    pub height: u32,
    pub fps: u32,
}

impl fmt::Display for Mode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}x{}@{}", self.width, self.height, self.fps)
    }
}

/// What a slot receives.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Sink {
    /// Decoded frames, scaled to this mode and packed as YUYV.
    Yuyv(Mode),
    /// The camera's JPEGs unchanged, at the input mode.
    Mjpeg,
}

/// The `--output` value that selects a passthrough slot.
const MJPEG_SINK: &str = "mjpeg";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Output {
    pub path: PathBuf,
    pub sink: Sink,
}

impl Output {
    pub fn mode(&self, input: &Mode) -> Mode {
        match &self.sink {
            Sink::Yuyv(mode) => mode.clone(),
            Sink::Mjpeg => input.clone(),
        }
    }

    pub fn every(&self, input: &Mode) -> u32 {
        input.fps.checked_div(self.mode(input).fps).unwrap_or(0)
    }
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum ConfigError {
    #[error("mode {value:?} has no '@' before the fps")]
    ModeMissingFps { value: String },
    #[error("mode {value:?} has no 'x' between width and height")]
    ModeMissingSize { value: String },
    #[error("mode {value:?} has a width that is not a u32")]
    ModeWidth {
        value: String,
        #[source]
        source: ParseIntError,
    },
    #[error("mode {value:?} has a height that is not a u32")]
    ModeHeight {
        value: String,
        #[source]
        source: ParseIntError,
    },
    #[error("mode {value:?} has an fps that is not a u32")]
    ModeFps {
        value: String,
        #[source]
        source: ParseIntError,
    },
    #[error("output {value:?} has no '=' between the device path and the mode or 'mjpeg'")]
    OutputMissingEquals { value: String },
    #[error("output {value:?} has an empty device path")]
    OutputPathEmpty { value: String },
    #[error("input mode {mode} has a zero width or height")]
    InputZeroDimension { mode: Mode },
    #[error("input mode {mode} has zero fps")]
    InputZeroFps { mode: Mode },
    #[error("output path {} is listed more than once", path.display())]
    DuplicatePath { path: PathBuf },
    #[error("output {} mode {mode} has a zero width or height", path.display())]
    OutputZeroDimension { path: PathBuf, mode: Mode },
    #[error("output {} mode {mode} has an odd width", path.display())]
    OddOutputWidth { path: PathBuf, mode: Mode },
    #[error("output {} mode {mode} has zero fps", path.display())]
    OutputZeroFps { path: PathBuf, mode: Mode },
    #[error("output {} fps {output_fps} does not divide input fps {input_fps}", path.display())]
    FpsNotDivisor {
        path: PathBuf,
        output_fps: u32,
        input_fps: u32,
    },
    #[error("output {} mode {mode} is larger than input mode {input}", path.display())]
    OutputTooLarge {
        path: PathBuf,
        mode: Mode,
        input: Mode,
    },
}

pub fn parse_mode(s: &str) -> Result<Mode, ConfigError> {
    let (size, fps) = s
        .split_once('@')
        .ok_or_else(|| ConfigError::ModeMissingFps {
            value: s.to_owned(),
        })?;
    let (width, height) = size
        .split_once('x')
        .ok_or_else(|| ConfigError::ModeMissingSize {
            value: s.to_owned(),
        })?;
    let width = width.parse().map_err(|source| ConfigError::ModeWidth {
        value: s.to_owned(),
        source,
    })?;
    let height = height.parse().map_err(|source| ConfigError::ModeHeight {
        value: s.to_owned(),
        source,
    })?;
    let fps = fps.parse().map_err(|source| ConfigError::ModeFps {
        value: s.to_owned(),
        source,
    })?;
    Ok(Mode { width, height, fps })
}

pub fn parse_output(s: &str) -> Result<Output, ConfigError> {
    let (path, mode) = s
        .rsplit_once('=')
        .ok_or_else(|| ConfigError::OutputMissingEquals {
            value: s.to_owned(),
        })?;
    if path.is_empty() {
        return Err(ConfigError::OutputPathEmpty {
            value: s.to_owned(),
        });
    }
    let sink = if mode == MJPEG_SINK {
        Sink::Mjpeg
    } else {
        Sink::Yuyv(parse_mode(mode)?)
    };
    Ok(Output {
        path: PathBuf::from(path),
        sink,
    })
}

pub fn validate(input: &Mode, outputs: &[Output]) -> Result<(), ConfigError> {
    if input.width == 0 || input.height == 0 {
        return Err(ConfigError::InputZeroDimension {
            mode: input.clone(),
        });
    }
    if input.fps == 0 {
        return Err(ConfigError::InputZeroFps {
            mode: input.clone(),
        });
    }
    let mut seen: HashSet<&Path> = HashSet::with_capacity(outputs.len());
    for out in outputs {
        let path = &out.path;
        if !seen.insert(path.as_path()) {
            return Err(ConfigError::DuplicatePath { path: path.clone() });
        }
        let Sink::Yuyv(mode) = &out.sink else {
            continue;
        };
        if mode.width == 0 || mode.height == 0 {
            return Err(ConfigError::OutputZeroDimension {
                path: path.clone(),
                mode: mode.clone(),
            });
        }
        if mode.width % 2 == 1 {
            return Err(ConfigError::OddOutputWidth {
                path: path.clone(),
                mode: mode.clone(),
            });
        }
        if mode.fps == 0 {
            return Err(ConfigError::OutputZeroFps {
                path: path.clone(),
                mode: mode.clone(),
            });
        }
        if input.fps.checked_rem(mode.fps) != Some(0) {
            return Err(ConfigError::FpsNotDivisor {
                path: path.clone(),
                output_fps: mode.fps,
                input_fps: input.fps,
            });
        }
        if mode.width > input.width || mode.height > input.height {
            return Err(ConfigError::OutputTooLarge {
                path: path.clone(),
                mode: mode.clone(),
                input: input.clone(),
            });
        }
    }
    Ok(())
}

#[cfg(test)]
// Tests panic on bad setup by design, so unwrap/index/arithmetic lints are noise here.
#[allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)]
mod tests {
    use super::*;

    fn mode(width: u32, height: u32, fps: u32) -> Mode {
        Mode { width, height, fps }
    }

    fn output(path: &str, width: u32, height: u32, fps: u32) -> Output {
        Output {
            path: PathBuf::from(path),
            sink: Sink::Yuyv(mode(width, height, fps)),
        }
    }

    fn mjpeg(path: &str) -> Output {
        Output {
            path: PathBuf::from(path),
            sink: Sink::Mjpeg,
        }
    }

    fn input() -> Mode {
        mode(1920, 1080, 60)
    }

    #[test]
    fn parse_mode_accepts_wxh_at_fps() {
        assert_eq!(parse_mode("1920x1080@60"), Ok(mode(1920, 1080, 60)));
    }

    #[test]
    fn parse_mode_displays_as_wxh_at_fps() {
        assert_eq!(
            parse_mode("1920x1080@60").unwrap().to_string(),
            "1920x1080@60"
        );
    }

    #[test]
    fn parse_mode_rejects_missing_fps() {
        assert_eq!(
            parse_mode("1920x1080"),
            Err(ConfigError::ModeMissingFps {
                value: "1920x1080".into()
            })
        );
    }

    #[test]
    fn parse_mode_rejects_empty_string() {
        assert_eq!(
            parse_mode(""),
            Err(ConfigError::ModeMissingFps { value: "".into() })
        );
    }

    #[test]
    fn parse_mode_rejects_missing_x_separator() {
        assert_eq!(
            parse_mode("19201080@60"),
            Err(ConfigError::ModeMissingSize {
                value: "19201080@60".into()
            })
        );
    }

    #[test]
    fn parse_mode_rejects_empty_width() {
        assert!(matches!(
            parse_mode("x@60"),
            Err(ConfigError::ModeWidth { value, .. }) if value == "x@60"
        ));
    }

    #[test]
    fn parse_mode_rejects_non_numeric_height() {
        assert!(matches!(
            parse_mode("1920xabc@60"),
            Err(ConfigError::ModeHeight { value, .. }) if value == "1920xabc@60"
        ));
    }

    #[test]
    fn parse_mode_rejects_non_numeric_fps() {
        assert!(matches!(
            parse_mode("1920x1080@sixty"),
            Err(ConfigError::ModeFps { value, .. }) if value == "1920x1080@sixty"
        ));
    }

    #[test]
    fn parse_output_splits_on_last_equals() {
        assert_eq!(
            parse_output("/dev/video11=1280x720@30"),
            Ok(output("/dev/video11", 1280, 720, 30))
        );
    }

    #[test]
    fn parse_output_rejects_missing_equals() {
        assert_eq!(
            parse_output("/dev/video11"),
            Err(ConfigError::OutputMissingEquals {
                value: "/dev/video11".into()
            })
        );
    }

    #[test]
    fn parse_output_rejects_bad_mode_after_equals() {
        assert_eq!(
            parse_output("a=b"),
            Err(ConfigError::ModeMissingFps { value: "b".into() })
        );
    }

    #[test]
    fn parse_output_rejects_empty_path() {
        assert_eq!(
            parse_output("=1280x720@30"),
            Err(ConfigError::OutputPathEmpty {
                value: "=1280x720@30".into()
            })
        );
    }

    #[test]
    fn validate_accepts_valid_slots() {
        let outputs = [
            output("/dev/video11", 1280, 720, 30),
            output("/dev/video12", 1920, 1080, 60),
        ];
        assert_eq!(validate(&input(), &outputs), Ok(()));
    }

    #[test]
    fn validate_accepts_no_outputs() {
        assert_eq!(validate(&input(), &[]), Ok(()));
    }

    #[test]
    fn validate_rejects_zero_input_width() {
        assert_eq!(
            validate(&mode(0, 1080, 60), &[]),
            Err(ConfigError::InputZeroDimension {
                mode: mode(0, 1080, 60)
            })
        );
    }

    #[test]
    fn validate_rejects_zero_input_fps() {
        assert_eq!(
            validate(&mode(1920, 1080, 0), &[]),
            Err(ConfigError::InputZeroFps {
                mode: mode(1920, 1080, 0)
            })
        );
    }

    #[test]
    fn validate_rejects_duplicate_path() {
        let outputs = [
            output("/dev/video11", 1280, 720, 30),
            output("/dev/video11", 640, 480, 30),
        ];
        assert_eq!(
            validate(&input(), &outputs),
            Err(ConfigError::DuplicatePath {
                path: PathBuf::from("/dev/video11")
            })
        );
    }

    #[test]
    fn validate_rejects_zero_output_dimension() {
        let outputs = [output("/dev/video11", 0, 720, 30)];
        assert_eq!(
            validate(&input(), &outputs),
            Err(ConfigError::OutputZeroDimension {
                path: PathBuf::from("/dev/video11"),
                mode: mode(0, 720, 30)
            })
        );
    }

    #[test]
    fn validate_rejects_odd_output_width() {
        let outputs = [output("/dev/video11", 1279, 720, 30)];
        assert_eq!(
            validate(&input(), &outputs),
            Err(ConfigError::OddOutputWidth {
                path: PathBuf::from("/dev/video11"),
                mode: mode(1279, 720, 30)
            })
        );
    }

    #[test]
    fn validate_rejects_zero_output_fps() {
        let outputs = [output("/dev/video11", 1280, 720, 0)];
        assert_eq!(
            validate(&input(), &outputs),
            Err(ConfigError::OutputZeroFps {
                path: PathBuf::from("/dev/video11"),
                mode: mode(1280, 720, 0)
            })
        );
    }

    #[test]
    fn validate_rejects_fps_that_does_not_divide_input() {
        let outputs = [output("/dev/video11", 1280, 720, 25)];
        assert_eq!(
            validate(&input(), &outputs),
            Err(ConfigError::FpsNotDivisor {
                path: PathBuf::from("/dev/video11"),
                output_fps: 25,
                input_fps: 60
            })
        );
    }

    #[test]
    fn validate_rejects_output_wider_than_input() {
        let outputs = [output("/dev/video11", 3840, 720, 30)];
        assert_eq!(
            validate(&input(), &outputs),
            Err(ConfigError::OutputTooLarge {
                path: PathBuf::from("/dev/video11"),
                mode: mode(3840, 720, 30),
                input: input()
            })
        );
    }

    #[test]
    fn validate_rejects_output_taller_than_input() {
        let outputs = [output("/dev/video11", 1280, 1200, 30)];
        assert_eq!(
            validate(&input(), &outputs),
            Err(ConfigError::OutputTooLarge {
                path: PathBuf::from("/dev/video11"),
                mode: mode(1280, 1200, 30),
                input: input()
            })
        );
    }

    #[test]
    fn every_is_input_fps_over_output_fps() {
        assert_eq!(output("/dev/video11", 1280, 720, 30).every(&input()), 2);
    }

    #[test]
    fn every_is_one_when_fps_match() {
        assert_eq!(output("/dev/video12", 1920, 1080, 60).every(&input()), 1);
    }

    #[test]
    fn parse_output_accepts_mjpeg_passthrough() {
        assert_eq!(
            parse_output("/dev/video16=mjpeg"),
            Ok(mjpeg("/dev/video16"))
        );
    }

    #[test]
    fn parse_output_rejects_empty_path_for_mjpeg() {
        assert_eq!(
            parse_output("=mjpeg"),
            Err(ConfigError::OutputPathEmpty {
                value: "=mjpeg".to_owned()
            })
        );
    }

    #[test]
    fn mjpeg_output_mode_is_the_input_mode() {
        assert_eq!(mjpeg("/dev/video16").mode(&input()), input());
        assert_eq!(
            output("/dev/video11", 1280, 720, 30).mode(&input()),
            mode(1280, 720, 30)
        );
    }

    #[test]
    fn mjpeg_output_takes_every_frame() {
        assert_eq!(mjpeg("/dev/video16").every(&input()), 1);
    }

    #[test]
    fn validate_accepts_mjpeg_with_odd_input_width() {
        // Passthrough never packs YUYV, so only the input's own checks apply.
        let outputs = [mjpeg("/dev/video16")];
        assert_eq!(validate(&mode(1921, 1080, 60), &outputs), Ok(()));
    }

    #[test]
    fn validate_rejects_duplicate_mjpeg_path() {
        let outputs = [output("/dev/video16", 1280, 720, 30), mjpeg("/dev/video16")];
        assert_eq!(
            validate(&input(), &outputs),
            Err(ConfigError::DuplicatePath {
                path: PathBuf::from("/dev/video16")
            })
        );
    }
}
