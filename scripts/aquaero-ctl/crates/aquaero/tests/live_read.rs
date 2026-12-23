// Panicking on a bad fixture is the correct failure inside a test.
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects,
    clippy::panic
)]

mod common;

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use aquaero::access::Locator;
use aquaero::error::{HidError, LiveAccessError, ReadLiveError};
use aquaero::fake::{FakeDevice, ManualClock};
use aquaero::hid::ReportSource;
use aquaero::live::{encode, next_readings, sample_readings, STATUS_REPORT_ID};
use aquaero::lock::DeviceLock;

const VENDOR_DESCRIPTOR: &[u8] = &[0x06, 0x00, 0xff, 0x09, 0x01, 0xa1, 0x01];
const KEYBOARD_DESCRIPTOR: &[u8] = &[0x05, 0x01, 0x09, 0x06, 0xa1, 0x01];

fn fake_with(reports: Vec<Vec<u8>>) -> FakeDevice {
    FakeDevice::new(common::config(0), Arc::new(ManualClock::new()))
        .with_input_reports(reports, false)
}

#[test]
fn skips_other_reports_until_the_status_report() {
    let other = vec![0x03, 1, 2, 3];
    let mut fake = fake_with(vec![other, encode(&sample_readings(true))]);
    let readings = next_readings(&mut fake, Duration::from_secs(3)).unwrap();
    assert_eq!(readings, sample_readings(true));
}

#[test]
fn reading_live_never_touches_the_feature_reports() {
    let mut fake = fake_with(vec![encode(&sample_readings(true))]);
    next_readings(&mut fake, Duration::from_secs(3)).unwrap();
    assert!(fake.ops().is_empty());
}

#[test]
fn a_short_status_id_report_means_the_wrong_interface() {
    let mut fake = fake_with(vec![vec![STATUS_REPORT_ID, 0, 0]]);
    let error = next_readings(&mut fake, Duration::from_secs(3)).unwrap_err();
    assert!(
        matches!(error, ReadLiveError::NotStatusInterface { .. }),
        "{error}"
    );
}

#[test]
fn no_report_in_time_is_a_timeout() {
    let mut fake = fake_with(Vec::new());
    let error = next_readings(&mut fake, Duration::from_secs(3)).unwrap_err();
    assert!(matches!(error, ReadLiveError::Timeout { .. }), "{error}");
}

/// A sysfs tree and a dev directory whose `hidrawN` files hold the bytes a
/// read returns: one report, then end of file, which reads as unplugged.
struct Tree {
    dir: tempfile::TempDir,
}

impl Tree {
    fn new() -> Self {
        Self {
            dir: tempfile::tempdir().unwrap(),
        }
    }

    fn sysfs(&self) -> PathBuf {
        self.dir.path().join("sys")
    }

    fn dev(&self) -> PathBuf {
        self.dir.path().join("dev")
    }

    fn node(&self, n: u32, descriptor: &[u8], report: &[u8]) {
        let device = self.sysfs().join(format!("class/hidraw/hidraw{n}/device"));
        fs::create_dir_all(&device).unwrap();
        fs::write(
            device.join("uevent"),
            "HID_ID=0003:00000C70:0000F001\nHID_PHYS=usb-1/input0\nHID_UNIQ=21998-56576\n",
        )
        .unwrap();
        fs::write(device.join("report_descriptor"), descriptor).unwrap();
        fs::create_dir_all(self.dev()).unwrap();
        fs::write(self.dev().join(format!("hidraw{n}")), report).unwrap();
    }

    fn locator(&self) -> Locator {
        Locator {
            sysfs_root: self.sysfs(),
            dev_dir: self.dev(),
            hidraw: None,
            lock_file: Some(self.dir.path().join("lock")),
        }
    }
}

fn node_name(path: &Path) -> String {
    path.file_name().unwrap().to_string_lossy().into_owned()
}

#[test]
fn the_vendor_interface_is_read_first() {
    let tree = Tree::new();
    let mut decoy = sample_readings(true);
    decoy.firmware = 1;
    tree.node(17, KEYBOARD_DESCRIPTOR, &encode(&decoy));
    tree.node(19, VENDOR_DESCRIPTOR, &encode(&sample_readings(true)));
    let (reader, readings) = tree
        .locator()
        .open_live(None, Duration::from_secs(1))
        .unwrap();
    assert_eq!(node_name(reader.path()), "hidraw19");
    assert_eq!(readings.firmware, 2104);
}

#[test]
fn other_interfaces_are_tried_when_the_vendor_one_fails() {
    let tree = Tree::new();
    tree.node(17, KEYBOARD_DESCRIPTOR, &[STATUS_REPORT_ID, 0, 0]);
    tree.node(18, VENDOR_DESCRIPTOR, &[]);
    tree.node(19, KEYBOARD_DESCRIPTOR, &encode(&sample_readings(false)));
    let (reader, readings) = tree
        .locator()
        .open_live(None, Duration::from_secs(1))
        .unwrap();
    assert_eq!(node_name(reader.path()), "hidraw19");
    assert_eq!(readings, sample_readings(false));
}

#[test]
fn every_node_failing_lists_each_failure() {
    let tree = Tree::new();
    tree.node(17, KEYBOARD_DESCRIPTOR, &[STATUS_REPORT_ID, 0, 0]);
    tree.node(19, VENDOR_DESCRIPTOR, &[]);
    let error = tree
        .locator()
        .open_live(None, Duration::from_secs(1))
        .unwrap_err();
    let LiveAccessError::NoNodeAnswered { failures } = &error else {
        panic!("{error}");
    };
    assert_eq!(failures.len(), 2);
    assert!(matches!(
        failures[0],
        ReadLiveError::Hid(HidError::Disconnected { .. })
    ));
    assert!(matches!(
        failures[1],
        ReadLiveError::NotStatusInterface { .. }
    ));
}

#[test]
fn live_readings_work_while_another_process_holds_the_lock() {
    let tree = Tree::new();
    tree.node(19, VENDOR_DESCRIPTOR, &encode(&sample_readings(true)));
    let locator = tree.locator();
    let _held = DeviceLock::acquire(&locator.lock_path()).unwrap();
    assert!(locator.open_live(None, Duration::from_secs(1)).is_ok());
}
