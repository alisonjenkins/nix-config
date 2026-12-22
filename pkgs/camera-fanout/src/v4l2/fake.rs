use std::collections::VecDeque;
use std::os::fd::BorrowedFd;
use std::path::{Path, PathBuf};

use rustix::io::Errno;

use super::{Dequeued, Device, DeviceError, Direction, Format};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Step {
    Frame(Vec<u8>),
    Again,
    NoDevice,
    Io,
    Silence,
}

pub struct FakeDevice {
    path: PathBuf,
    direction: Direction,
    buffer_len: usize,
    size_image: Option<u32>,
    buffers: Vec<Vec<u8>>,
    queued: VecDeque<(u32, u32)>,
    script: VecDeque<Step>,
    written: Vec<(u32, u32, Vec<u8>)>,
    format: Option<Format>,
    streaming: bool,
    loopback: bool,
    reports_readers: bool,
    reader_change: Option<Result<bool, Errno>>,
}

impl FakeDevice {
    pub fn new(path: PathBuf, direction: Direction, buffer_len: usize) -> Self {
        Self {
            path,
            direction,
            buffer_len,
            size_image: None,
            buffers: Vec::new(),
            queued: VecDeque::new(),
            script: VecDeque::new(),
            written: Vec::new(),
            format: None,
            streaming: false,
            loopback: false,
            reports_readers: false,
            reader_change: None,
        }
    }

    /// Model a v4l2loopback OUTPUT device: VIDIOC_DQBUF never reports
    /// "nothing to dequeue", it always hands back a buffer.
    pub fn loopback(mut self) -> Self {
        self.loopback = true;
        self
    }

    /// Report readers starting and stopping, as v4l2loopback does. Nobody reads at first.
    pub fn reporting_readers(mut self) -> Self {
        self.reports_readers = true;
        self
    }

    pub fn set_reader(&mut self, streaming: bool) {
        self.reader_change = Some(Ok(streaming));
    }

    pub fn fail_reader_report(&mut self) {
        self.reader_change = Some(Err(Errno::IO));
    }

    /// Report this `sizeimage` from `set_format` instead of the buffer length,
    /// to model a driver whose format and mmapped buffers disagree.
    pub fn with_size_image(mut self, size_image: u32) -> Self {
        self.size_image = Some(size_image);
        self
    }

    pub fn push(&mut self, step: Step) {
        self.script.push_back(step);
    }

    pub fn is_silent(&self) -> bool {
        matches!(self.script.front(), Some(Step::Silence))
    }

    pub fn written(&self) -> &[(u32, u32, Vec<u8>)] {
        &self.written
    }

    pub fn format(&self) -> Option<Format> {
        self.format
    }

    pub fn streaming(&self) -> bool {
        self.streaming
    }
}

fn ioctl_error(path: &Path, op: &'static str, errno: Errno) -> DeviceError {
    DeviceError::Ioctl {
        path: path.to_path_buf(),
        op,
        errno,
    }
}

fn len_u32(len: usize) -> u32 {
    u32::try_from(len).unwrap_or(u32::MAX)
}

impl Device for FakeDevice {
    fn path(&self) -> &Path {
        &self.path
    }

    fn set_format(
        &mut self,
        width: u32,
        height: u32,
        fourcc: u32,
        _fps: u32,
    ) -> Result<Format, DeviceError> {
        let fmt = Format {
            width,
            height,
            fourcc,
            bytes_per_line: 0,
            size_image: self.size_image.unwrap_or_else(|| len_u32(self.buffer_len)),
        };
        self.format = Some(fmt);
        Ok(fmt)
    }

    fn request_buffers(&mut self, count: u32) -> Result<u32, DeviceError> {
        let len = self.buffer_len;
        self.buffers = (0..count).map(|_| vec![0; len]).collect();
        self.queued.clear();
        Ok(count)
    }

    fn buffer(&self, index: u32) -> Option<&[u8]> {
        self.buffers
            .get(usize::try_from(index).ok()?)
            .map(Vec::as_slice)
    }

    fn buffer_mut(&mut self, index: u32) -> Option<&mut [u8]> {
        self.buffers
            .get_mut(usize::try_from(index).ok()?)
            .map(Vec::as_mut_slice)
    }

    fn dequeue(&mut self) -> Result<Option<Dequeued>, DeviceError> {
        let front = self.script.front().cloned();
        match (self.direction, front) {
            (Direction::Capture, None) => Ok(None),
            (_, Some(Step::Again)) | (Direction::Capture, Some(Step::Silence)) => {
                self.script.pop_front();
                Ok(None)
            }
            (_, Some(Step::NoDevice)) => {
                self.script.pop_front();
                Err(ioctl_error(&self.path, "VIDIOC_DQBUF", Errno::NODEV))
            }
            (_, Some(Step::Io)) => {
                self.script.pop_front();
                Err(ioctl_error(&self.path, "VIDIOC_DQBUF", Errno::IO))
            }
            (Direction::Capture, Some(Step::Frame(bytes))) => {
                let Some((index, _)) = self.queued.pop_front() else {
                    return Ok(None);
                };
                self.script.pop_front();
                let copied = bytes.len().min(self.buffer_len);
                let Some(buffer) = usize::try_from(index)
                    .ok()
                    .and_then(|i| self.buffers.get_mut(i))
                else {
                    return Ok(None);
                };
                buffer
                    .iter_mut()
                    .zip(bytes.iter())
                    .for_each(|(dst, src)| *dst = *src);
                Ok(Some(Dequeued {
                    index,
                    bytes_used: len_u32(copied),
                }))
            }
            (Direction::Output, _) => {
                let Some((index, bytes_used)) = self.queued.pop_front() else {
                    return Ok(self.loopback.then_some(Dequeued {
                        index: 0,
                        bytes_used: 0,
                    }));
                };
                Ok(Some(Dequeued { index, bytes_used }))
            }
        }
    }

    fn queue(&mut self, index: u32, bytes_used: u32) -> Result<(), DeviceError> {
        let contents = usize::try_from(index)
            .ok()
            .and_then(|i| self.buffers.get(i))
            .cloned();
        let Some(contents) = contents else {
            return Err(ioctl_error(&self.path, "VIDIOC_QBUF", Errno::INVAL));
        };
        if self.direction == Direction::Output {
            self.written.push((index, bytes_used, contents));
        }
        self.queued.push_back((index, bytes_used));
        Ok(())
    }

    fn stream_on(&mut self) -> Result<(), DeviceError> {
        self.streaming = true;
        Ok(())
    }

    fn stream_off(&mut self) -> Result<(), DeviceError> {
        self.streaming = false;
        Ok(())
    }

    fn poll_fd(&self) -> Option<BorrowedFd<'_>> {
        None
    }

    fn watch_readers(&mut self) -> Result<(), DeviceError> {
        if !self.reports_readers {
            return Err(ioctl_error(
                &self.path,
                "VIDIOC_SUBSCRIBE_EVENT",
                Errno::NOTTY,
            ));
        }
        self.reader_change = Some(Ok(false));
        Ok(())
    }

    fn reader_change(&mut self) -> Result<Option<bool>, DeviceError> {
        self.reader_change
            .take()
            .transpose()
            .map_err(|errno| ioctl_error(&self.path, "VIDIOC_DQEVENT", errno))
    }
}

#[cfg(test)]
#[allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)] // Test fixtures panic loudly on bad setup; no production arithmetic here.
mod tests {
    use super::*;
    use rustix::io::Errno;

    fn capture(buffer_len: usize) -> FakeDevice {
        FakeDevice::new(
            PathBuf::from("/dev/fake-video0"),
            Direction::Capture,
            buffer_len,
        )
    }

    #[test]
    fn capture_replays_two_frames_in_order() {
        let mut dev = capture(8);
        dev.request_buffers(2).unwrap();
        dev.queue(0, 0).unwrap();
        dev.queue(1, 0).unwrap();
        dev.push(Step::Frame(vec![1, 2, 3]));
        dev.push(Step::Frame(vec![4, 5]));

        assert_eq!(
            dev.dequeue().unwrap(),
            Some(Dequeued {
                index: 0,
                bytes_used: 3
            })
        );
        assert_eq!(dev.buffer(0), Some(&[1, 2, 3, 0, 0, 0, 0, 0][..]));

        assert_eq!(
            dev.dequeue().unwrap(),
            Some(Dequeued {
                index: 1,
                bytes_used: 2
            })
        );
        assert_eq!(dev.buffer(1), Some(&[4, 5, 0, 0, 0, 0, 0, 0][..]));
    }

    #[test]
    fn again_returns_none_then_next_frame_arrives() {
        let mut dev = capture(4);
        dev.request_buffers(1).unwrap();
        dev.queue(0, 0).unwrap();
        dev.push(Step::Again);
        dev.push(Step::Frame(vec![9]));

        assert_eq!(dev.dequeue().unwrap(), None);
        assert_eq!(
            dev.dequeue().unwrap(),
            Some(Dequeued {
                index: 0,
                bytes_used: 1
            })
        );
        assert_eq!(dev.buffer(0).unwrap()[0], 9);
    }

    #[test]
    fn frame_waits_at_front_without_queued_buffer() {
        let mut dev = capture(4);
        dev.request_buffers(1).unwrap();
        dev.push(Step::Frame(vec![7]));

        assert_eq!(dev.dequeue().unwrap(), None);
        dev.queue(0, 0).unwrap();
        assert_eq!(
            dev.dequeue().unwrap(),
            Some(Dequeued {
                index: 0,
                bytes_used: 1
            })
        );
    }

    #[test]
    fn no_device_and_io_return_ioctl_errors() {
        let mut dev = capture(4);
        dev.request_buffers(1).unwrap();
        dev.queue(0, 0).unwrap();
        dev.push(Step::NoDevice);
        dev.push(Step::Io);

        let err = dev.dequeue().unwrap_err();
        assert_eq!(err.errno(), Some(Errno::NODEV));
        assert_eq!(
            err,
            DeviceError::Ioctl {
                path: PathBuf::from("/dev/fake-video0"),
                op: "VIDIOC_DQBUF",
                errno: Errno::NODEV
            }
        );

        let err = dev.dequeue().unwrap_err();
        assert_eq!(err.errno(), Some(Errno::IO));
        assert_eq!(
            err,
            DeviceError::Ioctl {
                path: PathBuf::from("/dev/fake-video0"),
                op: "VIDIOC_DQBUF",
                errno: Errno::IO
            }
        );
    }

    #[test]
    fn silence_is_reported_then_consumed() {
        let mut dev = capture(4);
        dev.request_buffers(1).unwrap();
        dev.queue(0, 0).unwrap();
        dev.push(Step::Silence);

        assert!(dev.is_silent());
        assert_eq!(dev.dequeue().unwrap(), None);
        assert!(!dev.is_silent());
    }

    #[test]
    fn empty_script_returns_none() {
        let mut dev = capture(4);
        dev.request_buffers(1).unwrap();
        dev.queue(0, 0).unwrap();
        assert_eq!(dev.dequeue().unwrap(), None);
    }

    #[test]
    fn output_queue_records_written_bytes_and_returns_fifo() {
        let mut dev = FakeDevice::new(PathBuf::from("/dev/fake-video1"), Direction::Output, 8);
        dev.request_buffers(2).unwrap();
        dev.buffer_mut(0).unwrap()[..3].copy_from_slice(&[7, 8, 9]);
        dev.buffer_mut(1).unwrap()[..2].copy_from_slice(&[5, 6]);
        dev.queue(0, 3).unwrap();
        dev.queue(1, 2).unwrap();

        assert_eq!(
            dev.written(),
            &[
                (0, 3, vec![7, 8, 9, 0, 0, 0, 0, 0]),
                (1, 2, vec![5, 6, 0, 0, 0, 0, 0, 0]),
            ]
        );
        assert_eq!(
            dev.dequeue().unwrap(),
            Some(Dequeued {
                index: 0,
                bytes_used: 3
            })
        );
        assert_eq!(
            dev.dequeue().unwrap(),
            Some(Dequeued {
                index: 1,
                bytes_used: 2
            })
        );
        assert_eq!(dev.dequeue().unwrap(), None);
    }

    #[test]
    fn output_no_device_step_fails_dequeue() {
        let mut dev = FakeDevice::new(PathBuf::from("/dev/fake-video1"), Direction::Output, 8);
        dev.request_buffers(1).unwrap();
        dev.queue(0, 0).unwrap();
        dev.push(Step::NoDevice);

        assert_eq!(dev.dequeue().unwrap_err().errno(), Some(Errno::NODEV));
    }

    #[test]
    fn queue_out_of_range_index_is_einval() {
        let mut dev = capture(4);
        dev.request_buffers(2).unwrap();
        let err = dev.queue(2, 0).unwrap_err();
        assert_eq!(
            err,
            DeviceError::Ioctl {
                path: PathBuf::from("/dev/fake-video0"),
                op: "VIDIOC_QBUF",
                errno: Errno::INVAL
            }
        );
    }

    #[test]
    fn set_format_is_recorded_and_returned() {
        let mut dev = capture(4);
        let fmt = dev.set_format(640, 480, 0x5659_5559, 30).unwrap();
        assert_eq!(fmt.width, 640);
        assert_eq!(fmt.height, 480);
        assert_eq!(fmt.fourcc, 0x5659_5559);
        assert_eq!(dev.format(), Some(fmt));
    }

    #[test]
    fn streaming_toggles() {
        let mut dev = capture(4);
        assert!(!dev.streaming());
        dev.stream_on().unwrap();
        assert!(dev.streaming());
        dev.stream_off().unwrap();
        assert!(!dev.streaming());
    }
}
