//! Mirrors of the Linux V4L2 UAPI (`linux/videodev2.h`) with the 64-bit x86_64 layout.

use core::ffi::c_void;
use core::mem::{align_of, size_of};
use std::os::fd::BorrowedFd;

use rustix::ioctl::{self, opcode, Getter, Opcode, Setter, Updater};

pub const V4L2_BUF_TYPE_VIDEO_CAPTURE: u32 = 1;
pub const V4L2_BUF_TYPE_VIDEO_OUTPUT: u32 = 2;
pub const V4L2_MEMORY_MMAP: u32 = 1;
pub const V4L2_FIELD_NONE: u32 = 1;
pub const V4L2_CAP_VIDEO_CAPTURE: u32 = 0x0000_0001;
pub const V4L2_CAP_VIDEO_OUTPUT: u32 = 0x0000_0002;
pub const V4L2_CAP_STREAMING: u32 = 0x0400_0000;
pub const V4L2_CAP_DEVICE_CAPS: u32 = 0x8000_0000;
pub const V4L2_COLORSPACE_SRGB: u32 = 8;

pub const V4L2_PIX_FMT_MJPEG: u32 = fourcc(b'M', b'J', b'P', b'G');
pub const V4L2_PIX_FMT_YUYV: u32 = fourcc(b'Y', b'U', b'Y', b'V');

/// v4l2loopback's private event: a reader started or stopped streaming.
/// `V4L2_EVENT_PRIVATE_START + 0x08E00000 + 1` in `v4l2loopback.c`.
pub const V4L2_EVENT_PRI_CLIENT_USAGE: u32 = 0x10E0_0001;
/// Asks for one event with the current state as soon as the subscription is made.
pub const V4L2_EVENT_SUB_FL_SEND_INITIAL: u32 = 1;

/// Packs four ASCII bytes into a V4L2 pixel format code, `a` in the low byte.
pub const fn fourcc(a: u8, b: u8, c: u8, d: u8) -> u32 {
    u32::from_le_bytes([a, b, c, d])
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct V4l2Capability {
    pub driver: [u8; 16],
    pub card: [u8; 32],
    pub bus_info: [u8; 32],
    pub version: u32,
    pub capabilities: u32,
    pub device_caps: u32,
    pub reserved: [u32; 3],
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct V4l2PixFormat {
    pub width: u32,
    pub height: u32,
    pub pixelformat: u32,
    pub field: u32,
    pub bytesperline: u32,
    pub sizeimage: u32,
    pub colorspace: u32,
    pub priv_: u32,
    pub flags: u32,
    pub ycbcr_enc: u32,
    pub quantization: u32,
    pub xfer_func: u32,
}

// The kernel union holds `struct v4l2_window`, which contains pointers, so it is 8-byte aligned.
#[repr(C, align(8))]
#[derive(Clone, Copy)]
pub union V4l2FormatUnion {
    pub pix: V4l2PixFormat,
    pub raw_data: [u8; 200],
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct V4l2Format {
    pub type_: u32,
    pub fmt: V4l2FormatUnion,
}

impl V4l2Format {
    pub fn zeroed() -> Self {
        // SAFETY: every field is an integer, a byte array or a union of those, and the all-zero bit pattern is valid for each.
        unsafe { core::mem::zeroed() }
    }
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct V4l2Fract {
    pub numerator: u32,
    pub denominator: u32,
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct V4l2Captureparm {
    pub capability: u32,
    pub capturemode: u32,
    pub timeperframe: V4l2Fract,
    pub extendedmode: u32,
    pub readbuffers: u32,
    pub reserved: [u32; 4],
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct V4l2Outputparm {
    pub capability: u32,
    pub outputmode: u32,
    pub timeperframe: V4l2Fract,
    pub extendedmode: u32,
    pub writebuffers: u32,
    pub reserved: [u32; 4],
}

#[repr(C)]
#[derive(Clone, Copy)]
pub union V4l2StreamparmUnion {
    pub capture: V4l2Captureparm,
    pub output: V4l2Outputparm,
    pub raw_data: [u8; 200],
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct V4l2Streamparm {
    pub type_: u32,
    pub parm: V4l2StreamparmUnion,
}

impl V4l2Streamparm {
    pub fn zeroed() -> Self {
        // SAFETY: every field is an integer, a byte array or a union of those, and the all-zero bit pattern is valid for each.
        unsafe { core::mem::zeroed() }
    }
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct V4l2RequestBuffers {
    pub count: u32,
    pub type_: u32,
    pub memory: u32,
    pub capabilities: u32,
    pub flags: u8,
    pub reserved: [u8; 3],
}

impl V4l2RequestBuffers {
    pub fn zeroed() -> Self {
        // SAFETY: every field is an integer or a byte array, and the all-zero bit pattern is valid for each.
        unsafe { core::mem::zeroed() }
    }
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct V4l2Timecode {
    pub type_: u32,
    pub flags: u32,
    pub frames: u8,
    pub seconds: u8,
    pub minutes: u8,
    pub hours: u8,
    pub userbits: [u8; 4],
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct V4l2Timeval {
    pub tv_sec: i64,
    pub tv_usec: i64,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub union V4l2BufferM {
    pub offset: u32,
    pub userptr: u64,
    pub planes: *mut c_void,
    pub fd: i32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub union V4l2BufferRequest {
    pub request_fd: i32,
    pub reserved: u32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct V4l2Buffer {
    pub index: u32,
    pub type_: u32,
    pub bytesused: u32,
    pub flags: u32,
    pub field: u32,
    pub timestamp: V4l2Timeval,
    pub timecode: V4l2Timecode,
    pub sequence: u32,
    pub memory: u32,
    pub m: V4l2BufferM,
    pub length: u32,
    pub reserved2: u32,
    pub request: V4l2BufferRequest,
}

impl V4l2Buffer {
    pub fn zeroed() -> Self {
        // SAFETY: every field is an integer, a timestamp of integers, a raw pointer or a union of those, and the all-zero bit pattern is valid for each.
        unsafe { core::mem::zeroed() }
    }
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct V4l2EventSubscription {
    pub type_: u32,
    pub id: u32,
    pub flags: u32,
    pub reserved: [u32; 5],
}

// The kernel union holds 64-bit control values, so it is 8-byte aligned.
#[repr(C, align(8))]
#[derive(Clone, Copy, Debug)]
pub struct V4l2EventPayload {
    pub words: [u32; 16],
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct V4l2Event {
    pub type_: u32,
    pub payload: V4l2EventPayload,
    pub pending: u32,
    pub sequence: u32,
    pub timestamp: V4l2Timeval,
    pub id: u32,
    pub reserved: [u32; 8],
}

pub const VIDIOC_QUERYCAP: Opcode = opcode::read::<V4l2Capability>(b'V', 0);
pub const VIDIOC_G_FMT: Opcode = opcode::read_write::<V4l2Format>(b'V', 4);
pub const VIDIOC_S_FMT: Opcode = opcode::read_write::<V4l2Format>(b'V', 5);
pub const VIDIOC_REQBUFS: Opcode = opcode::read_write::<V4l2RequestBuffers>(b'V', 8);
pub const VIDIOC_QUERYBUF: Opcode = opcode::read_write::<V4l2Buffer>(b'V', 9);
pub const VIDIOC_QBUF: Opcode = opcode::read_write::<V4l2Buffer>(b'V', 15);
pub const VIDIOC_DQBUF: Opcode = opcode::read_write::<V4l2Buffer>(b'V', 17);
pub const VIDIOC_STREAMON: Opcode = opcode::write::<u32>(b'V', 18);
pub const VIDIOC_STREAMOFF: Opcode = opcode::write::<u32>(b'V', 19);
pub const VIDIOC_S_PARM: Opcode = opcode::read_write::<V4l2Streamparm>(b'V', 22);
pub const VIDIOC_DQEVENT: Opcode = opcode::read::<V4l2Event>(b'V', 89);
pub const VIDIOC_SUBSCRIBE_EVENT: Opcode = opcode::write::<V4l2EventSubscription>(b'V', 90);

const _: () = assert!(size_of::<V4l2Capability>() == 104);
const _: () = assert!(size_of::<V4l2PixFormat>() == 48);
const _: () = assert!(size_of::<V4l2Format>() == 208);
const _: () = assert!(align_of::<V4l2Format>() == 8);
const _: () = assert!(size_of::<V4l2Fract>() == 8);
const _: () = assert!(size_of::<V4l2Captureparm>() == 40);
const _: () = assert!(size_of::<V4l2Outputparm>() == 40);
const _: () = assert!(size_of::<V4l2Streamparm>() == 204);
const _: () = assert!(size_of::<V4l2RequestBuffers>() == 20);
const _: () = assert!(size_of::<V4l2Timecode>() == 16);
const _: () = assert!(size_of::<V4l2Buffer>() == 88);
const _: () = assert!(align_of::<V4l2Buffer>() == 8);
const _: () = assert!(size_of::<V4l2EventSubscription>() == 32);
const _: () = assert!(size_of::<V4l2Event>() == 136);

#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_QUERYCAP == 0x8068_5600);
#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_G_FMT == 0xc0d0_5604);
#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_S_FMT == 0xc0d0_5605);
#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_REQBUFS == 0xc014_5608);
#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_QUERYBUF == 0xc058_5609);
#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_QBUF == 0xc058_560f);
#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_DQBUF == 0xc058_5611);
#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_STREAMON == 0x4004_5612);
#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_STREAMOFF == 0x4004_5613);
#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_S_PARM == 0xc0cc_5616);
#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_DQEVENT == 0x8088_5659);
#[cfg(target_arch = "x86_64")]
const _: () = assert!(VIDIOC_SUBSCRIBE_EVENT == 0x4020_565a);

pub fn querycap(fd: BorrowedFd<'_>) -> rustix::io::Result<V4l2Capability> {
    // SAFETY: VIDIOC_QUERYCAP writes a `struct v4l2_capability`, which is V4l2Capability.
    unsafe { ioctl::ioctl(fd, Getter::<VIDIOC_QUERYCAP, V4l2Capability>::new()) }
}

pub fn g_fmt(fd: BorrowedFd<'_>, fmt: &mut V4l2Format) -> rustix::io::Result<()> {
    // SAFETY: VIDIOC_G_FMT reads and writes a `struct v4l2_format`, which is V4l2Format.
    unsafe { ioctl::ioctl(fd, Updater::<VIDIOC_G_FMT, V4l2Format>::new(fmt)) }
}

pub fn s_fmt(fd: BorrowedFd<'_>, fmt: &mut V4l2Format) -> rustix::io::Result<()> {
    // SAFETY: VIDIOC_S_FMT reads and writes a `struct v4l2_format`, which is V4l2Format.
    unsafe { ioctl::ioctl(fd, Updater::<VIDIOC_S_FMT, V4l2Format>::new(fmt)) }
}

pub fn s_parm(fd: BorrowedFd<'_>, parm: &mut V4l2Streamparm) -> rustix::io::Result<()> {
    // SAFETY: VIDIOC_S_PARM reads and writes a `struct v4l2_streamparm`, which is V4l2Streamparm.
    unsafe { ioctl::ioctl(fd, Updater::<VIDIOC_S_PARM, V4l2Streamparm>::new(parm)) }
}

pub fn reqbufs(fd: BorrowedFd<'_>, req: &mut V4l2RequestBuffers) -> rustix::io::Result<()> {
    // SAFETY: VIDIOC_REQBUFS reads and writes a `struct v4l2_requestbuffers`, which is V4l2RequestBuffers.
    unsafe { ioctl::ioctl(fd, Updater::<VIDIOC_REQBUFS, V4l2RequestBuffers>::new(req)) }
}

pub fn querybuf(fd: BorrowedFd<'_>, buf: &mut V4l2Buffer) -> rustix::io::Result<()> {
    // SAFETY: VIDIOC_QUERYBUF reads and writes a `struct v4l2_buffer`, which is V4l2Buffer.
    unsafe { ioctl::ioctl(fd, Updater::<VIDIOC_QUERYBUF, V4l2Buffer>::new(buf)) }
}

pub fn qbuf(fd: BorrowedFd<'_>, buf: &mut V4l2Buffer) -> rustix::io::Result<()> {
    // SAFETY: VIDIOC_QBUF reads and writes a `struct v4l2_buffer`, which is V4l2Buffer.
    unsafe { ioctl::ioctl(fd, Updater::<VIDIOC_QBUF, V4l2Buffer>::new(buf)) }
}

pub fn dqbuf(fd: BorrowedFd<'_>, buf: &mut V4l2Buffer) -> rustix::io::Result<()> {
    // SAFETY: VIDIOC_DQBUF reads and writes a `struct v4l2_buffer`, which is V4l2Buffer.
    unsafe { ioctl::ioctl(fd, Updater::<VIDIOC_DQBUF, V4l2Buffer>::new(buf)) }
}

pub fn streamon(fd: BorrowedFd<'_>, buf_type: u32) -> rustix::io::Result<()> {
    // SAFETY: VIDIOC_STREAMON takes a pointer to an `enum v4l2_buf_type`, which is a u32; Setter passes a pointer to `buf_type`.
    unsafe { ioctl::ioctl(fd, Setter::<VIDIOC_STREAMON, u32>::new(buf_type)) }
}

pub fn streamoff(fd: BorrowedFd<'_>, buf_type: u32) -> rustix::io::Result<()> {
    // SAFETY: VIDIOC_STREAMOFF takes a pointer to an `enum v4l2_buf_type`, which is a u32; Setter passes a pointer to `buf_type`.
    unsafe { ioctl::ioctl(fd, Setter::<VIDIOC_STREAMOFF, u32>::new(buf_type)) }
}

pub fn subscribe_event(fd: BorrowedFd<'_>, sub: V4l2EventSubscription) -> rustix::io::Result<()> {
    // SAFETY: VIDIOC_SUBSCRIBE_EVENT takes a pointer to a `struct v4l2_event_subscription`, which is V4l2EventSubscription; Setter passes a pointer to `sub`.
    unsafe {
        ioctl::ioctl(
            fd,
            Setter::<VIDIOC_SUBSCRIBE_EVENT, V4l2EventSubscription>::new(sub),
        )
    }
}

pub fn dqevent(fd: BorrowedFd<'_>) -> rustix::io::Result<V4l2Event> {
    // SAFETY: VIDIOC_DQEVENT writes a `struct v4l2_event`, which is V4l2Event; every field is an integer, so any bit pattern is valid.
    unsafe { ioctl::ioctl(fd, Getter::<VIDIOC_DQEVENT, V4l2Event>::new()) }
}

#[cfg(test)]
#[allow(clippy::expect_used)] // Test setup opens a fixed repo file; failing to open it should fail the test loudly.
mod tests {
    use super::*;
    use rustix::io::Errno;

    #[test]
    fn fourcc_yuyv_matches_kernel_value() {
        assert_eq!(fourcc(b'Y', b'U', b'Y', b'V'), 0x5659_5559);
        assert_eq!(V4L2_PIX_FMT_YUYV, 0x5659_5559);
    }

    #[test]
    fn fourcc_mjpg_matches_kernel_value() {
        assert_eq!(fourcc(b'M', b'J', b'P', b'G'), 0x4750_4a4d);
        assert_eq!(V4L2_PIX_FMT_MJPEG, 0x4750_4a4d);
    }

    #[test]
    fn querycap_on_regular_file_reports_enotty() {
        let file = std::fs::File::open(concat!(env!("CARGO_MANIFEST_DIR"), "/Cargo.toml"))
            .expect("Cargo.toml is part of the crate and must be readable");
        let err = querycap(std::os::fd::AsFd::as_fd(&file)).err();
        assert_eq!(err, Some(Errno::NOTTY));
    }
}
