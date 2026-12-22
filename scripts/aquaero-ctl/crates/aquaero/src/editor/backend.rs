//! Where the interface reads and writes: a real device found through sysfs,
//! or one device held open, such as the fake device.

use std::error::Error;
use std::path::PathBuf;

use crate::access::{self, Attempt, Locator, NodesError};
use crate::curve::FanCurve;
use crate::error::ApplyError;
use crate::hid::{read_config, HidDevice};
use crate::plan::{Plan, Sharing};
use crate::snapshot::ConfigBytes;
use crate::timestamp::UtcTimestamp;
use crate::workflow::{apply_desired, plan_for_device, Outcome, WorkflowError};

/// An error and its whole cause chain, on one line for the status bar.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
#[error("{0}")]
pub struct BackendError(pub String);

impl BackendError {
    pub fn from_error(error: &dyn Error) -> Self {
        let mut text = error.to_string();
        let mut source = error.source();
        while let Some(cause) = source {
            text.push_str(": ");
            text.push_str(&cause.to_string());
            source = cause.source();
        }
        Self(text)
    }
}

pub trait Backend {
    /// What names the device on screen.
    fn label(&self) -> String;
    fn read(&mut self) -> Result<ConfigBytes, BackendError>;
    /// Reads the device and plans the change. Writes nothing.
    fn plan(&mut self, curve: &FanCurve) -> Result<Plan, BackendError>;
    /// Backs up, writes, saves and reads back, through the lib's one write path.
    fn write(&mut self, curve: &FanCurve) -> Result<Outcome, BackendError>;
}

/// One device already open.
pub struct HeldDevice<D> {
    device: D,
    label: String,
    backup_dir: PathBuf,
}

impl<D: HidDevice> HeldDevice<D> {
    pub fn new(device: D, label: impl Into<String>, backup_dir: PathBuf) -> Self {
        Self {
            device,
            label: label.into(),
            backup_dir,
        }
    }

    pub fn device(&self) -> &D {
        &self.device
    }
}

impl<D: HidDevice> Backend for HeldDevice<D> {
    fn label(&self) -> String {
        self.label.clone()
    }

    fn read(&mut self) -> Result<ConfigBytes, BackendError> {
        read_config(&mut self.device).map_err(|error| BackendError::from_error(&error))
    }

    fn plan(&mut self, curve: &FanCurve) -> Result<Plan, BackendError> {
        plan_for_device(
            &mut self.device,
            std::slice::from_ref(curve),
            Sharing::Refuse,
        )
        .map(|(_, plan)| plan)
        .map_err(|error| BackendError::from_error(&error))
    }

    fn write(&mut self, curve: &FanCurve) -> Result<Outcome, BackendError> {
        apply_desired(
            &mut self.device,
            std::slice::from_ref(curve),
            Sharing::Refuse,
            false,
            &self.backup_dir,
            UtcTimestamp::now(),
        )
        .map_err(|error| BackendError::from_error(&error))
    }
}

/// A real device, found again and locked for each operation, as the CLI does.
pub struct SystemDevice {
    locator: Locator,
    serial: Option<String>,
    backup_dir: PathBuf,
}

impl SystemDevice {
    pub fn new(locator: Locator, serial: Option<String>, backup_dir: PathBuf) -> Self {
        Self {
            locator,
            serial,
            backup_dir,
        }
    }

    fn run<T>(
        &self,
        mut operation: impl FnMut(&mut dyn HidDevice) -> Result<T, WorkflowError>,
    ) -> Result<T, BackendError> {
        let nodes = self
            .locator
            .select_nodes(self.serial.as_deref())
            .map_err(|error| BackendError::from_error(&error))?;
        let mut lock = self
            .locator
            .acquire_lock()
            .map_err(|error| BackendError::from_error(&error))?;
        access::with_nodes(nodes, &mut lock, |_, device| {
            operation(device).map_err(attempt)
        })
        .map(|(_, value)| value)
        .map_err(|error| match error {
            NodesError::NoNodeAnswered { failures } => BackendError(format!(
                "no hidraw node of the aquaero answered: {}",
                failures
                    .iter()
                    .map(|failure| BackendError::from_error(failure).0)
                    .collect::<Vec<_>>()
                    .join("; ")
            )),
            NodesError::Fatal(error) => BackendError::from_error(&error),
        })
    }
}

/// A node that cannot be read may be the wrong interface: try the next one.
fn attempt(error: WorkflowError) -> Attempt<WorkflowError> {
    match error {
        WorkflowError::Read { source }
        | WorkflowError::Apply {
            source: ApplyError::Read { source },
        } => Attempt::NextNode(source),
        other => Attempt::Fatal(other),
    }
}

impl Backend for SystemDevice {
    fn label(&self) -> String {
        self.serial.clone().unwrap_or_else(|| "aquaero".to_string())
    }

    fn read(&mut self) -> Result<ConfigBytes, BackendError> {
        self.run(|device| read_config(device).map_err(|source| WorkflowError::Read { source }))
    }

    fn plan(&mut self, curve: &FanCurve) -> Result<Plan, BackendError> {
        self.run(|device| {
            plan_for_device(device, std::slice::from_ref(curve), Sharing::Refuse)
                .map(|(_, plan)| plan)
        })
    }

    fn write(&mut self, curve: &FanCurve) -> Result<Outcome, BackendError> {
        let backup_dir = self.backup_dir.clone();
        self.run(|device| {
            apply_desired(
                device,
                std::slice::from_ref(curve),
                Sharing::Refuse,
                false,
                &backup_dir,
                UtcTimestamp::now(),
            )
        })
    }
}
