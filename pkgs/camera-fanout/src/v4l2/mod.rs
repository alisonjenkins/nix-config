#[cfg(test)]
pub mod fake;
pub mod sys;

use core::ffi::c_void;
use std::os::fd::{AsFd, BorrowedFd, OwnedFd};
use std::path::{Path, PathBuf};

use rustix::fs::{Mode, OFlags};
use rustix::io::Errno;
use rustix::mm::{MapFlags, ProtFlags};
use sys::{
    V4l2Buffer, V4l2EventSubscription, V4l2Format, V4l2Fract, V4l2PixFormat, V4l2RequestBuffers,
    V4l2Streamparm, V4L2_BUF_TYPE_VIDEO_CAPTURE, V4L2_BUF_TYPE_VIDEO_OUTPUT, V4L2_CAP_DEVICE_CAPS,
    V4L2_CAP_STREAMING, V4L2_CAP_VIDEO_CAPTURE, V4L2_CAP_VIDEO_OUTPUT, V4L2_COLORSPACE_SRGB,
    V4L2_EVENT_PRI_CLIENT_USAGE, V4L2_EVENT_SUB_FL_SEND_INITIAL, V4L2_FIELD_NONE, V4L2_MEMORY_MMAP,
};
use thiserror::Error;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Direction {
    Capture,
    Output,
}

impl Direction {
    fn buf_type(self) -> u32 {
        match self {
            Self::Capture => V4L2_BUF_TYPE_VIDEO_CAPTURE,
            Self::Output => V4L2_BUF_TYPE_VIDEO_OUTPUT,
        }
    }

    fn cap_bit(self) -> (u32, &'static str) {
        match self {
            Self::Capture => (V4L2_CAP_VIDEO_CAPTURE, "V4L2_CAP_VIDEO_CAPTURE"),
            Self::Output => (V4L2_CAP_VIDEO_OUTPUT, "V4L2_CAP_VIDEO_OUTPUT"),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Format {
    pub width: u32,
    pub height: u32,
    pub fourcc: u32,
    pub bytes_per_line: u32,
    pub size_image: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Dequeued {
    pub index: u32,
    pub bytes_used: u32,
}

#[derive(Clone, Debug, PartialEq, Eq, Error)]
pub enum DeviceError {
    #[error("open {} failed: {errno}", path.display())]
    Open { path: PathBuf, errno: Errno },
    #[error("{op} on {}: {errno}", path.display())]
    Ioctl {
        path: PathBuf,
        op: &'static str,
        errno: Errno,
    },
    #[error("{} lacks {needed} (device caps {caps:#010x})", path.display())]
    MissingCapability {
        path: PathBuf,
        needed: &'static str,
        caps: u32,
    },
    #[error("mmap buffer {index} on {}: {errno}", path.display())]
    Mmap {
        path: PathBuf,
        index: u32,
        errno: Errno,
    },
    #[error("buffer {index} on {} has length {length}, which does not fit in usize", path.display())]
    BufferTooLarge {
        path: PathBuf,
        index: u32,
        length: u32,
    },
}

impl DeviceError {
    pub fn errno(&self) -> Option<Errno> {
        match self {
            Self::Open { errno, .. } | Self::Ioctl { errno, .. } | Self::Mmap { errno, .. } => {
                Some(*errno)
            }
            Self::MissingCapability { .. } | Self::BufferTooLarge { .. } => None,
        }
    }
}

fn ioctl_error(path: &Path, op: &'static str, errno: Errno) -> DeviceError {
    DeviceError::Ioctl {
        path: path.to_path_buf(),
        op,
        errno,
    }
}

pub trait Device {
    fn path(&self) -> &Path;
    fn set_format(
        &mut self,
        width: u32,
        height: u32,
        fourcc: u32,
        fps: u32,
    ) -> Result<Format, DeviceError>;
    fn request_buffers(&mut self, count: u32) -> Result<u32, DeviceError>;
    fn buffer(&self, index: u32) -> Option<&[u8]>;
    fn buffer_mut(&mut self, index: u32) -> Option<&mut [u8]>;
    fn dequeue(&mut self) -> Result<Option<Dequeued>, DeviceError>;
    fn queue(&mut self, index: u32, bytes_used: u32) -> Result<(), DeviceError>;
    fn stream_on(&mut self) -> Result<(), DeviceError>;
    fn stream_off(&mut self) -> Result<(), DeviceError>;
    fn poll_fd(&self) -> Option<BorrowedFd<'_>>;
    /// Asks an output device to report when a reader starts or stops streaming.
    /// Fails on a driver without the event.
    fn watch_readers(&mut self) -> Result<(), DeviceError>;
    /// Whether a reader streams now, if that was reported since the last call.
    fn reader_change(&mut self) -> Result<Option<bool>, DeviceError>;
}

struct MappedBuffer {
    ptr: *mut c_void,
    len: usize,
}

pub struct V4l2Device {
    path: PathBuf,
    fd: OwnedFd,
    direction: Direction,
    buffers: Vec<MappedBuffer>,
}

impl V4l2Device {
    pub fn open(path: &Path, direction: Direction, nonblocking: bool) -> Result<Self, DeviceError> {
        let mut flags = OFlags::RDWR | OFlags::CLOEXEC;
        if nonblocking {
            flags |= OFlags::NONBLOCK;
        }
        let fd =
            rustix::fs::open(path, flags, Mode::empty()).map_err(|errno| DeviceError::Open {
                path: path.to_path_buf(),
                errno,
            })?;
        let caps = sys::querycap(fd.as_fd())
            .map_err(|errno| ioctl_error(path, "VIDIOC_QUERYCAP", errno))?;
        let device_caps = if caps.capabilities & V4L2_CAP_DEVICE_CAPS != 0 {
            caps.device_caps
        } else {
            caps.capabilities
        };
        if device_caps & V4L2_CAP_STREAMING == 0 {
            return Err(DeviceError::MissingCapability {
                path: path.to_path_buf(),
                needed: "V4L2_CAP_STREAMING",
                caps: device_caps,
            });
        }
        let (cap_bit, cap_name) = direction.cap_bit();
        if device_caps & cap_bit == 0 {
            return Err(DeviceError::MissingCapability {
                path: path.to_path_buf(),
                needed: cap_name,
                caps: device_caps,
            });
        }
        Ok(Self {
            path: path.to_path_buf(),
            fd,
            direction,
            buffers: Vec::new(),
        })
    }

    fn unmap_all(&mut self) {
        for buf in self.buffers.drain(..) {
            // SAFETY: ptr and len came from one successful mmap of this device, and drain removes each mapping so it is unmapped once.
            let _ = unsafe { rustix::mm::munmap(buf.ptr, buf.len) };
        }
    }
}

impl Drop for V4l2Device {
    fn drop(&mut self) {
        self.unmap_all();
    }
}

impl Device for V4l2Device {
    fn path(&self) -> &Path {
        &self.path
    }

    fn set_format(
        &mut self,
        width: u32,
        height: u32,
        fourcc: u32,
        fps: u32,
    ) -> Result<Format, DeviceError> {
        let buf_type = self.direction.buf_type();

        let mut fmt = V4l2Format::zeroed();
        fmt.type_ = buf_type;
        fmt.fmt.pix = V4l2PixFormat {
            width,
            height,
            pixelformat: fourcc,
            field: V4L2_FIELD_NONE,
            bytesperline: 0,
            sizeimage: 0,
            colorspace: V4L2_COLORSPACE_SRGB,
            priv_: 0,
            flags: 0,
            ycbcr_enc: 0,
            quantization: 0,
            xfer_func: 0,
        };
        sys::s_fmt(self.fd.as_fd(), &mut fmt)
            .map_err(|errno| ioctl_error(&self.path, "VIDIOC_S_FMT", errno))?;
        // SAFETY: S_FMT succeeded, so the kernel wrote the pix variant of the union for a video capture or output buffer type; every field of V4l2PixFormat is an integer, so any bit pattern is valid.
        let pix = unsafe { fmt.fmt.pix };

        let timeperframe = V4l2Fract {
            numerator: 1,
            denominator: fps,
        };
        let mut parm = V4l2Streamparm::zeroed();
        parm.type_ = buf_type;
        match self.direction {
            Direction::Capture => parm.parm.capture.timeperframe = timeperframe,
            Direction::Output => parm.parm.output.timeperframe = timeperframe,
        }
        sys::s_parm(self.fd.as_fd(), &mut parm)
            .map_err(|errno| ioctl_error(&self.path, "VIDIOC_S_PARM", errno))?;

        Ok(Format {
            width: pix.width,
            height: pix.height,
            fourcc: pix.pixelformat,
            bytes_per_line: pix.bytesperline,
            size_image: pix.sizeimage,
        })
    }

    fn request_buffers(&mut self, count: u32) -> Result<u32, DeviceError> {
        self.unmap_all();
        let buf_type = self.direction.buf_type();

        let mut req = V4l2RequestBuffers::zeroed();
        req.count = count;
        req.type_ = buf_type;
        req.memory = V4L2_MEMORY_MMAP;
        sys::reqbufs(self.fd.as_fd(), &mut req)
            .map_err(|errno| ioctl_error(&self.path, "VIDIOC_REQBUFS", errno))?;

        for index in 0..req.count {
            let mut buf = V4l2Buffer::zeroed();
            buf.index = index;
            buf.type_ = buf_type;
            buf.memory = V4L2_MEMORY_MMAP;
            sys::querybuf(self.fd.as_fd(), &mut buf)
                .map_err(|errno| ioctl_error(&self.path, "VIDIOC_QUERYBUF", errno))?;

            let len = usize::try_from(buf.length).map_err(|_| DeviceError::BufferTooLarge {
                path: self.path.clone(),
                index,
                length: buf.length,
            })?;
            // SAFETY: QUERYBUF succeeded for MMAP memory, so the offset member of the union is the one the kernel filled.
            let offset = u64::from(unsafe { buf.m.offset });
            // SAFETY: the fd is an open V4L2 device and offset/len come from QUERYBUF; the kernel validates the range and a new mapping does not alias existing Rust memory.
            let ptr = unsafe {
                rustix::mm::mmap(
                    std::ptr::null_mut(),
                    len,
                    ProtFlags::READ | ProtFlags::WRITE,
                    MapFlags::SHARED,
                    self.fd.as_fd(),
                    offset,
                )
            }
            .map_err(|errno| DeviceError::Mmap {
                path: self.path.clone(),
                index,
                errno,
            })?;
            self.buffers.push(MappedBuffer { ptr, len });
        }
        Ok(req.count)
    }

    fn buffer(&self, index: u32) -> Option<&[u8]> {
        let buf = self.buffers.get(usize::try_from(index).ok()?)?;
        // SAFETY: ptr..ptr+len is a live read-write mapping owned by self, and the returned borrow cannot outlive &self.
        Some(unsafe { core::slice::from_raw_parts(buf.ptr.cast::<u8>(), buf.len) })
    }

    fn buffer_mut(&mut self, index: u32) -> Option<&mut [u8]> {
        let buf = self.buffers.get(usize::try_from(index).ok()?)?;
        // SAFETY: ptr..ptr+len is a live read-write mapping owned by self, and &mut self makes this the only Rust borrow of it.
        Some(unsafe { core::slice::from_raw_parts_mut(buf.ptr.cast::<u8>(), buf.len) })
    }

    fn dequeue(&mut self) -> Result<Option<Dequeued>, DeviceError> {
        let mut buf = V4l2Buffer::zeroed();
        buf.type_ = self.direction.buf_type();
        buf.memory = V4L2_MEMORY_MMAP;
        match sys::dqbuf(self.fd.as_fd(), &mut buf) {
            Ok(()) => Ok(Some(Dequeued {
                index: buf.index,
                bytes_used: buf.bytesused,
            })),
            Err(Errno::AGAIN) => Ok(None),
            Err(errno) => Err(ioctl_error(&self.path, "VIDIOC_DQBUF", errno)),
        }
    }

    fn queue(&mut self, index: u32, bytes_used: u32) -> Result<(), DeviceError> {
        let mut buf = V4l2Buffer::zeroed();
        buf.index = index;
        buf.type_ = self.direction.buf_type();
        buf.memory = V4L2_MEMORY_MMAP;
        buf.field = V4L2_FIELD_NONE;
        if self.direction == Direction::Output {
            buf.bytesused = bytes_used;
        }
        sys::qbuf(self.fd.as_fd(), &mut buf)
            .map_err(|errno| ioctl_error(&self.path, "VIDIOC_QBUF", errno))
    }

    fn stream_on(&mut self) -> Result<(), DeviceError> {
        sys::streamon(self.fd.as_fd(), self.direction.buf_type())
            .map_err(|errno| ioctl_error(&self.path, "VIDIOC_STREAMON", errno))
    }

    fn stream_off(&mut self) -> Result<(), DeviceError> {
        sys::streamoff(self.fd.as_fd(), self.direction.buf_type())
            .map_err(|errno| ioctl_error(&self.path, "VIDIOC_STREAMOFF", errno))
    }

    fn poll_fd(&self) -> Option<BorrowedFd<'_>> {
        Some(self.fd.as_fd())
    }

    fn watch_readers(&mut self) -> Result<(), DeviceError> {
        let sub = V4l2EventSubscription {
            type_: V4L2_EVENT_PRI_CLIENT_USAGE,
            id: 0,
            flags: V4L2_EVENT_SUB_FL_SEND_INITIAL,
            reserved: [0; 5],
        };
        sys::subscribe_event(self.fd.as_fd(), sub)
            .map_err(|errno| ioctl_error(&self.path, "VIDIOC_SUBSCRIBE_EVENT", errno))
    }

    fn reader_change(&mut self) -> Result<Option<bool>, DeviceError> {
        match sys::dqevent(self.fd.as_fd()) {
            // The driver keeps only the newest event of a type, so one read is the current state.
            Ok(event) if event.type_ == V4L2_EVENT_PRI_CLIENT_USAGE => {
                let [readers, ..] = event.payload.words;
                Ok(Some(readers != 0))
            }
            Ok(_) | Err(Errno::NOENT) => Ok(None),
            Err(errno) => Err(ioctl_error(&self.path, "VIDIOC_DQEVENT", errno)),
        }
    }
}

#[cfg(test)]
#[allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)] // Test setup panics loudly on bad fixtures; no production arithmetic here.
mod tests {
    use super::*;
    use rustix::io::Errno;
    use std::path::Path;

    fn scratch_file(name: &str) -> PathBuf {
        let path =
            std::env::temp_dir().join(format!("camera-fanout-{}-{name}", std::process::id()));
        std::fs::write(&path, b"not a video device").expect("scratch file must be writable");
        path
    }

    #[test]
    fn open_nonexistent_path_reports_enoent_with_path() {
        let path = Path::new("/nonexistent/camera-fanout-test-device");
        let err = V4l2Device::open(path, Direction::Capture, false)
            .err()
            .unwrap();
        assert_eq!(
            err,
            DeviceError::Open {
                path: path.to_path_buf(),
                errno: Errno::NOENT
            }
        );
    }

    #[test]
    fn querycap_on_regular_file_reports_enotty() {
        let path = scratch_file("querycap");
        let err = V4l2Device::open(&path, Direction::Capture, false)
            .err()
            .unwrap();
        std::fs::remove_file(&path).expect("scratch file must be removable");
        assert_eq!(
            err,
            DeviceError::Ioctl {
                path: path.clone(),
                op: "VIDIOC_QUERYCAP",
                errno: Errno::NOTTY
            }
        );
    }

    #[test]
    fn errno_returns_inner_errno_for_each_variant() {
        let path = PathBuf::from("/dev/video0");
        let cases = [
            (
                DeviceError::Open {
                    path: path.clone(),
                    errno: Errno::NOENT,
                },
                Some(Errno::NOENT),
            ),
            (
                DeviceError::Ioctl {
                    path: path.clone(),
                    op: "VIDIOC_DQBUF",
                    errno: Errno::NODEV,
                },
                Some(Errno::NODEV),
            ),
            (
                DeviceError::Mmap {
                    path: path.clone(),
                    index: 2,
                    errno: Errno::NOMEM,
                },
                Some(Errno::NOMEM),
            ),
            (
                DeviceError::MissingCapability {
                    path: path.clone(),
                    needed: "V4L2_CAP_STREAMING",
                    caps: 1,
                },
                None,
            ),
            (
                DeviceError::BufferTooLarge {
                    path,
                    index: 0,
                    length: u32::MAX,
                },
                None,
            ),
        ];
        for (err, expected) in cases {
            assert_eq!(err.errno(), expected, "errno for {err:?}");
        }
    }

    #[test]
    fn display_contains_path_and_op() {
        let err = DeviceError::Ioctl {
            path: PathBuf::from("/dev/video9"),
            op: "VIDIOC_S_FMT",
            errno: Errno::BUSY,
        };
        let text = err.to_string();
        assert!(text.contains("/dev/video9"), "missing path in {text:?}");
        assert!(text.contains("VIDIOC_S_FMT"), "missing op in {text:?}");
    }

    const _: fn(&mut V4l2Device) = |device| {
        let _: &mut dyn Device = device;
    };
}
