//! The fake device as the GUI's tests open it.

// Each test binary uses its own part of this module.
#![allow(dead_code)]

use std::cell::{Cell, RefCell};
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::Arc;

use aquaero::curve::FanCurve;
use aquaero::editor::backend::{Backend, BackendError, HeldDevice};
use aquaero::fake::{FakeDevice, ManualClock};
use aquaero::plan::Plan;
use aquaero::snapshot::ConfigBytes;
use aquaero::workflow::Outcome;
use aquaero_gui::model::{Model, Opener};

pub fn fixture(name: &str) -> ConfigBytes {
    let path = format!(
        "{}/../aquaero/tests/fixtures/{name}",
        env!("CARGO_MANIFEST_DIR")
    );
    ConfigBytes::new(std::fs::read(path).unwrap()).unwrap()
}

/// The fake device, counting writes and, when `hide` is set, planning as if
/// bytes outside the listed changes would change too.
pub struct Fake {
    inner: HeldDevice<FakeDevice>,
    writes: Rc<Cell<usize>>,
    hide: bool,
}

impl Backend for Fake {
    fn label(&self) -> String {
        self.inner.label()
    }
    fn read(&mut self) -> Result<ConfigBytes, BackendError> {
        self.inner.read()
    }
    fn plan(&mut self, curve: &FanCurve) -> Result<Plan, BackendError> {
        let mut plan = self.inner.plan(curve)?;
        if self.hide {
            plan.untouched_equal = false;
        }
        Ok(plan)
    }
    fn write(&mut self, curve: &FanCurve) -> Result<Outcome, BackendError> {
        self.writes.set(self.writes.get() + 1);
        self.inner.write(curve)
    }
}

pub struct Rig {
    pub writes: Rc<Cell<usize>>,
    pub opened: Rc<RefCell<Vec<Option<String>>>>,
    _backups: tempfile::TempDir,
}

pub fn rig(devices: &[&str], hide: bool) -> (Model, Rig) {
    rig_from("after-reflash.bin", devices, hide)
}

/// A rig whose fake device starts from the snapshot fixture `name`.
pub fn rig_from(name: &'static str, devices: &[&str], hide: bool) -> (Model, Rig) {
    let backups = tempfile::tempdir().unwrap();
    let dir: PathBuf = backups.path().to_path_buf();
    let writes = Rc::new(Cell::new(0));
    let opened = Rc::new(RefCell::new(Vec::new()));
    let opener: Opener = {
        let writes = Rc::clone(&writes);
        let opened = Rc::clone(&opened);
        Box::new(move |serial| {
            opened.borrow_mut().push(serial.map(str::to_owned));
            let device = FakeDevice::new(fixture(name), Arc::new(ManualClock::new()));
            Box::new(Fake {
                inner: HeldDevice::new(device, "fake", dir.clone()),
                writes: Rc::clone(&writes),
                hide,
            })
        })
    };
    let devices = devices.iter().map(|label| (*label).to_owned()).collect();
    let model = Model::new(devices, opener);
    (
        model,
        Rig {
            writes,
            opened,
            _backups: backups,
        },
    )
}
