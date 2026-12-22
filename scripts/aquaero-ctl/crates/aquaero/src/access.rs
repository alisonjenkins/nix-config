//! Reaching a real device: find its hidraw nodes, take the lock, and run one
//! operation on the first node that answers. Which node carries the
//! configuration report is not visible in sysfs, so each is tried in turn.

use std::ffi::OsString;
use std::path::{Path, PathBuf};
use std::time::Duration;

use crate::error::{HidError, LiveAccessError, LockError, SelectError};
use crate::hid::{HidDevice, SystemClock};
use crate::hidraw::{HidrawDevice, HidrawReader, UNKNOWN_SERIAL};
use crate::live::{next_readings, LiveReadings};
use crate::lock::{default_lock_path, DeviceLock, SpacedDevice};
use crate::select::{choose, discover};

/// How the aquaero's vendor interface descriptor opens: Usage Page 0xFF00.
const VENDOR_USAGE_PAGE: [u8; 3] = [0x06, 0x00, 0xff];

/// Each hidraw node of the chosen device with the serial it reports.
pub type Nodes = Vec<(PathBuf, String)>;

/// Where to look for the device and its lock.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Locator {
    pub sysfs_root: PathBuf,
    pub dev_dir: PathBuf,
    /// Use this hidraw node instead of looking for one.
    pub hidraw: Option<PathBuf>,
    /// The lock file; `None` means [`default_lock_path`] for this session.
    pub lock_file: Option<PathBuf>,
}

impl Default for Locator {
    fn default() -> Self {
        Self {
            sysfs_root: PathBuf::from("/sys"),
            dev_dir: PathBuf::from("/dev"),
            hidraw: None,
            lock_file: None,
        }
    }
}

/// Why an operation did not finish on a node.
#[derive(Debug)]
pub enum Attempt<E> {
    /// This node did not answer; another node of the device may.
    NextNode(HidError),
    /// Stop here: trying another node would not help, or would be unsafe.
    Fatal(E),
}

#[derive(Debug)]
pub enum NodesError<E> {
    /// Every node was tried and none answered.
    NoNodeAnswered {
        failures: Vec<HidError>,
    },
    Fatal(E),
}

impl Locator {
    /// The nodes of one device: the one given with `hidraw`, else all nodes
    /// of the only aquaero present or of the one with `serial`.
    pub fn select_nodes(&self, serial: Option<&str>) -> Result<Nodes, SelectError> {
        match &self.hidraw {
            Some(path) => {
                let serial = discover(&self.sysfs_root, &self.dev_dir)
                    .ok()
                    .and_then(|nodes| nodes.into_iter().find(|n| &n.dev_path == path))
                    .and_then(|n| n.serial)
                    .unwrap_or_else(|| UNKNOWN_SERIAL.to_string());
                Ok(vec![(path.clone(), serial)])
            }
            None => {
                let nodes = discover(&self.sysfs_root, &self.dev_dir)
                    .and_then(|nodes| choose(nodes, serial))?;
                Ok(nodes
                    .into_iter()
                    .map(|n| {
                        let serial = n.serial.clone().unwrap_or_else(|| n.device_label());
                        (n.dev_path, serial)
                    })
                    .collect())
            }
        }
    }

    /// The node that sends the status report, opened read-only, with the
    /// first readings it gave. Nodes whose report descriptor starts with the
    /// vendor usage page are tried first, so the keyboard and consumer
    /// interfaces, which send nothing, cost no wait unless the vendor one
    /// fails. Takes no lock: input reports are read on a file descriptor of
    /// their own and cannot interleave with a write.
    pub fn open_live(
        &self,
        serial: Option<&str>,
        timeout: Duration,
    ) -> Result<(HidrawReader, LiveReadings), LiveAccessError> {
        let mut nodes = self.select_nodes(serial)?;
        nodes.sort_by_key(|(path, _)| !self.is_vendor_interface(path));
        let mut failures = Vec::new();
        for (path, _) in nodes {
            let mut reader = match HidrawReader::open(&path) {
                Ok(reader) => reader,
                Err(error) => {
                    failures.push(error.into());
                    continue;
                }
            };
            match next_readings(&mut reader, timeout) {
                Ok(readings) => return Ok((reader, readings)),
                Err(error) => failures.push(error),
            }
        }
        Err(LiveAccessError::NoNodeAnswered { failures })
    }

    fn is_vendor_interface(&self, node: &Path) -> bool {
        let Some(name) = node.file_name() else {
            return false;
        };
        let descriptor = self
            .sysfs_root
            .join("class/hidraw")
            .join(name)
            .join("device/report_descriptor");
        std::fs::read(descriptor).is_ok_and(|bytes| bytes.starts_with(&VENDOR_USAGE_PAGE))
    }

    pub fn lock_path(&self) -> PathBuf {
        self.lock_file.clone().unwrap_or_else(|| {
            let runtime_dir = std::env::var_os("XDG_RUNTIME_DIR").map(PathBuf::from);
            default_lock_path(runtime_dir.as_deref())
        })
    }

    pub fn acquire_lock(&self) -> Result<DeviceLock, LockError> {
        DeviceLock::acquire(&self.lock_path())
    }
}

/// Tries each node, holding `lock`, until one answers; returns that node's
/// path with the result.
pub fn with_nodes<T, E>(
    nodes: Nodes,
    lock: &mut DeviceLock,
    mut operation: impl FnMut(&Path, &mut dyn HidDevice) -> Result<T, Attempt<E>>,
) -> Result<(PathBuf, T), NodesError<E>> {
    let clock = SystemClock::new();
    let mut failures = Vec::new();
    for (path, serial) in nodes {
        let device = match HidrawDevice::open(&path) {
            Ok(device) => device.with_serial(&serial),
            Err(error) => {
                failures.push(error);
                continue;
            }
        };
        let mut spaced = SpacedDevice::new(device, lock, &clock);
        match operation(&path, &mut spaced) {
            Ok(value) => return Ok((path, value)),
            Err(Attempt::NextNode(error)) => failures.push(error),
            Err(Attempt::Fatal(error)) => return Err(NodesError::Fatal(error)),
        }
    }
    Err(NodesError::NoNodeAnswered { failures })
}

/// `$STATE_DIRECTORY/backups` under systemd, else
/// `$XDG_STATE_HOME/aquaero-ctl/backups`, else
/// `$HOME/.local/state/aquaero-ctl/backups`.
pub fn default_backup_dir() -> Option<PathBuf> {
    let set = |name: &str| std::env::var_os(name).filter(|value| !value.is_empty());
    backup_dir_from(set("STATE_DIRECTORY"), set("XDG_STATE_HOME"), set("HOME"))
}

pub fn backup_dir_from(
    state_directory: Option<OsString>,
    xdg_state_home: Option<OsString>,
    home: Option<OsString>,
) -> Option<PathBuf> {
    if let Some(dir) = state_directory {
        // systemd gives a colon-separated list when a unit has several.
        let first = dir
            .to_string_lossy()
            .split(':')
            .next()
            .unwrap_or_default()
            .to_string();
        return Some(PathBuf::from(first).join("backups"));
    }
    if let Some(dir) = xdg_state_home {
        return Some(PathBuf::from(dir).join("aquaero-ctl/backups"));
    }
    home.map(|dir| PathBuf::from(dir).join(".local/state/aquaero-ctl/backups"))
}
