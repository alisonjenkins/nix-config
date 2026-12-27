// Panicking on a bad fixture is the correct failure inside a test.
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects,
    clippy::panic
)]

//! The interface's state and keys, driven against the fake device.

use std::sync::Arc;

use aquaero::curve::{FanCurve, FanMode};
use aquaero::editor::backend::{Backend, BackendError, HeldDevice};
use aquaero::editor::draft::{Column, Row};
use aquaero::fake::{FakeDevice, ManualClock};
use aquaero::plan::Plan;
use aquaero::snapshot::ConfigBytes;
use aquaero::workflow::Outcome;
use aquaero_tui::app::{Action, App, Screen, Status};

fn fixture(name: &str) -> ConfigBytes {
    let path = format!(
        "{}/../aquaero/tests/fixtures/{name}",
        env!("CARGO_MANIFEST_DIR")
    );
    ConfigBytes::new(std::fs::read(path).unwrap()).unwrap()
}

struct Rig {
    backend: HeldDevice<FakeDevice>,
    _backups: tempfile::TempDir,
}

impl Rig {
    fn new(config: ConfigBytes) -> Self {
        let backups = tempfile::tempdir().unwrap();
        let device = FakeDevice::new(config, Arc::new(ManualClock::new()));
        Self {
            backend: HeldDevice::new(device, "fake", backups.path().to_path_buf()),
            _backups: backups,
        }
    }

    fn writes(&self) -> usize {
        self.backend.device().writes_applied()
    }
}

fn press(app: &mut App, rig: &mut Rig, actions: &[Action]) {
    for action in actions {
        app.update(*action, &mut rig.backend);
        app.tick(&mut rig.backend);
    }
}

/// Opens the editor on fan 4 and lowers its minimum power by 1 %.
fn edited(rig: &mut Rig) -> App {
    let mut app = App::load(&mut rig.backend).unwrap();
    press(
        &mut app,
        rig,
        &[
            Action::Down,
            Action::Down,
            Action::Down,
            Action::Edit,
            Action::Decrease,
        ],
    );
    assert_eq!(app.draft().unwrap().fan, 4);
    assert_eq!(*app.screen(), Screen::Edit);
    app
}

fn reviewed_plan(app: &App) -> Plan {
    match app.screen() {
        Screen::Review(plan) => plan.clone(),
        other => panic!("expected the review screen, got {other:?}"),
    }
}

#[test]
fn loading_shows_every_fan_and_selects_the_first() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let app = App::load(&mut rig.backend).unwrap();

    assert_eq!(app.shown().fans.len(), 4);
    assert_eq!(app.selected_fan().unwrap().fan, 1);
    assert!(app.draft().is_ok());
    assert_eq!(*app.screen(), Screen::Overview);
    assert_eq!(rig.writes(), 0);
}

#[test]
fn loading_selects_a_fan_already_on_a_curve() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = edited(&mut rig);
    press(&mut app, &mut rig, &[Action::Review, Action::Confirm]);
    assert_eq!(rig.writes(), 1);

    let app = App::load(&mut rig.backend).unwrap();
    assert_eq!(app.selected_fan().unwrap().fan, 4);
    assert!(app.curve_for(4).is_some());
}

#[test]
fn every_fan_opens_the_editor_on_its_own_draft() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = App::load(&mut rig.backend).unwrap();

    for fan in 1..=4 {
        press(&mut app, &mut rig, &[Action::Edit]);
        assert_eq!(*app.screen(), Screen::Edit, "fan {fan}");
        assert_eq!(app.draft().unwrap().fan, fan);
        press(&mut app, &mut rig, &[Action::Back, Action::Down]);
    }
    assert_eq!(rig.writes(), 0);
}

#[test]
fn the_controller_key_cycles_through_every_curve_controller() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = App::load(&mut rig.backend).unwrap();
    press(&mut app, &mut rig, &[Action::Edit]);
    let first = app.draft().unwrap().controller.unwrap();

    let mut seen = vec![first];
    for _ in 0..4 {
        press(&mut app, &mut rig, &[Action::Controller]);
        seen.push(app.draft().unwrap().controller.unwrap());
    }

    assert_eq!(seen.last(), Some(&first));
    let mut slots = seen[..4].to_vec();
    slots.sort_unstable();
    assert_eq!(slots, vec![1, 2, 3, 4]);
}

#[test]
fn the_mode_key_switches_pwm_only_on_a_fan_that_can_send_it() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = App::load(&mut rig.backend).unwrap();

    press(&mut app, &mut rig, &[Action::Edit, Action::Mode]);
    assert_ne!(app.draft().unwrap().mode, Some(FanMode::Pwm));
    assert!(
        matches!(app.status(), Some(Status::Error(text)) if text.contains("fan 1 cannot send a PWM"))
    );

    press(
        &mut app,
        &mut rig,
        &[
            Action::Back,
            Action::Down,
            Action::Down,
            Action::Down,
            Action::Edit,
            Action::Mode,
        ],
    );
    assert_eq!(app.draft().unwrap().fan, 4);
    assert_eq!(app.draft().unwrap().mode, Some(FanMode::Pwm));
    assert!(app.draft_problem().is_none());
}

#[test]
fn after_a_write_the_next_fan_defaults_to_a_free_controller() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = edited(&mut rig);
    press(&mut app, &mut rig, &[Action::Review, Action::Confirm]);
    assert_eq!(rig.writes(), 1);
    let slot = app.curve_for(4).unwrap().slot;

    press(&mut app, &mut rig, &[Action::Up, Action::Up, Action::Edit]);

    assert_eq!(app.draft().unwrap().fan, 2);
    assert_ne!(app.draft().unwrap().controller, Some(slot));
    assert!(app.draft_sharing().is_none());
    assert!(app.draft_problem().is_none());
}

#[test]
fn sharing_a_controller_warns_and_names_the_other_fan() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = edited(&mut rig);
    press(&mut app, &mut rig, &[Action::Review, Action::Confirm]);
    let mut app = App::load(&mut rig.backend).unwrap();
    let slot = app.curve_for(4).unwrap().slot;

    press(&mut app, &mut rig, &[Action::Up, Action::Up, Action::Up]);
    assert_eq!(app.selected_fan().unwrap().fan, 1);
    press(&mut app, &mut rig, &[Action::Edit]);
    assert_ne!(app.draft().unwrap().controller, Some(slot));
    assert!(app.draft_sharing().is_none());
    while app.draft().unwrap().controller != Some(slot) {
        press(&mut app, &mut rig, &[Action::Controller]);
    }

    let warning = app.draft_sharing().unwrap();
    assert!(warning.contains("fan 4"), "{warning}");
    assert!(
        warning.contains(&format!("curve controller {slot}")),
        "{warning}"
    );
    assert!(app.draft_problem().is_none());

    press(&mut app, &mut rig, &[Action::Review]);
    let plan = reviewed_plan(&app);
    assert_eq!(plan.shared.len(), 1);
    assert_eq!(plan.shared[0].fans, vec![4]);
    assert_eq!(rig.writes(), 1);
}

#[test]
fn edits_change_the_draft_in_steps_and_stay_in_range() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = App::load(&mut rig.backend).unwrap();
    let before = app.draft().unwrap().clone();

    press(
        &mut app,
        &mut rig,
        &[Action::Edit, Action::Down, Action::Increase],
    );
    let after = app.draft().unwrap();
    assert_eq!(app.cursor(), (1, Column::Temperature));
    assert_eq!(after.points[0].0, before.points[0].0 + 50);

    for _ in 0..30 {
        press(&mut app, &mut rig, &[Action::DecreaseMore]);
    }
    assert_eq!(app.draft().unwrap().points[0].0, 0);
    assert_eq!(rig.writes(), 0);
}

#[test]
fn the_minimum_row_moves_the_fans_minimum_power() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = App::load(&mut rig.backend).unwrap();
    let before = app.draft().unwrap().min;

    press(&mut app, &mut rig, &[Action::Edit, Action::Increase]);

    assert_eq!(app.draft().unwrap().row(0), Row::Minimum);
    assert_eq!(app.draft().unwrap().min, (before + 100).min(10_000));
}

#[test]
fn reviewing_and_backing_out_writes_nothing() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = edited(&mut rig);

    press(&mut app, &mut rig, &[Action::Review]);
    let plan = reviewed_plan(&app);
    assert!(!plan.changes.is_empty());

    press(
        &mut app,
        &mut rig,
        &[Action::Back, Action::Back, Action::Quit],
    );
    assert!(app.should_quit());
    assert_eq!(rig.writes(), 0);
}

#[test]
fn confirm_only_counts_on_the_review_screen() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = edited(&mut rig);

    press(&mut app, &mut rig, &[Action::Confirm]);
    let mut app2 = App::load(&mut rig.backend).unwrap();
    press(&mut app2, &mut rig, &[Action::Confirm]);

    assert_eq!(rig.writes(), 0);
}

#[test]
fn confirming_the_review_writes_once_and_the_device_then_holds_the_draft() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = edited(&mut rig);
    let draft = app.draft().unwrap().clone();

    press(&mut app, &mut rig, &[Action::Review, Action::Confirm]);

    assert_eq!(rig.writes(), 1);
    assert_eq!(*app.screen(), Screen::Overview);
    assert!(
        matches!(app.status(), Some(Status::Info(text)) if text.contains("backed up at")),
        "{:?}",
        app.status()
    );
    assert!(rig.backend.plan(&draft.to_curve()).unwrap().already_applied);
    assert_eq!(*app.draft().unwrap(), draft);
}

#[test]
fn the_write_waits_for_a_tick_after_confirm() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = edited(&mut rig);
    press(&mut app, &mut rig, &[Action::Review]);

    app.update(Action::Confirm, &mut rig.backend);
    assert!(app.busy());
    assert_eq!(rig.writes(), 0);

    app.tick(&mut rig.backend);
    assert!(!app.busy());
    assert_eq!(rig.writes(), 1);
}

#[test]
fn an_unchanged_draft_has_nothing_to_review() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = edited(&mut rig);
    press(&mut app, &mut rig, &[Action::Review, Action::Confirm]);
    assert_eq!(rig.writes(), 1);

    press(&mut app, &mut rig, &[Action::Edit, Action::Review]);

    assert_eq!(*app.screen(), Screen::Edit);
    assert!(matches!(app.status(), Some(Status::Info(text)) if text.contains("already holds")));
    assert_eq!(rig.writes(), 1);
}

#[test]
fn an_invalid_draft_is_named_and_cannot_be_reviewed() {
    let mut rig = Rig::new(fixture("after-reflash.bin"));
    let mut app = App::load(&mut rig.backend).unwrap();
    // Push the first point's temperature past the second's.
    press(&mut app, &mut rig, &[Action::Edit, Action::Down]);
    for _ in 0..30 {
        press(&mut app, &mut rig, &[Action::IncreaseMore]);
    }

    assert!(app.draft_problem().is_some());
    press(&mut app, &mut rig, &[Action::Review]);

    assert_eq!(*app.screen(), Screen::Edit);
    assert!(matches!(app.status(), Some(Status::Error(text)) if text.starts_with("cannot plan")));
    assert_eq!(rig.writes(), 0);
}

/// A device whose configuration someone else changes after the review.
struct ChangesUnderfoot {
    inner: HeldDevice<FakeDevice>,
    other: FanCurve,
    plans: usize,
}

impl Backend for ChangesUnderfoot {
    fn label(&self) -> String {
        self.inner.label()
    }
    fn read(&mut self) -> Result<ConfigBytes, BackendError> {
        self.inner.read()
    }
    fn plan(&mut self, curve: &FanCurve) -> Result<Plan, BackendError> {
        self.plans += 1;
        if self.plans == 2 {
            self.inner.write(&self.other)?;
        }
        self.inner.plan(curve)
    }
    fn write(&mut self, curve: &FanCurve) -> Result<Outcome, BackendError> {
        self.inner.write(curve)
    }
}

#[test]
fn a_device_changed_since_the_review_is_not_written() {
    let backups = tempfile::tempdir().unwrap();
    let device = FakeDevice::new(fixture("after-reflash.bin"), Arc::new(ManualClock::new()));
    let mut inner = HeldDevice::new(device, "fake", backups.path().to_path_buf());
    let mut app = App::load(&mut inner).unwrap();
    let mut other = app.draft().unwrap().clone();
    other.min = (other.min + 500).min(other.points[0].1);
    let mut backend = ChangesUnderfoot {
        inner,
        other: other.to_curve(),
        plans: 0,
    };

    for action in [
        Action::Edit,
        Action::Decrease,
        Action::Review,
        Action::Confirm,
    ] {
        app.update(action, &mut backend);
        app.tick(&mut backend);
    }

    assert_eq!(
        backend.inner.device().writes_applied(),
        1,
        "only the other write"
    );
    assert!(matches!(app.screen(), Screen::Review(_)));
    assert!(matches!(app.status(), Some(Status::Error(text)) if text.contains("changed")));
}

/// A backend whose plans claim bytes outside the listed changes would change.
struct HiddenBytes(HeldDevice<FakeDevice>);

impl Backend for HiddenBytes {
    fn label(&self) -> String {
        self.0.label()
    }
    fn read(&mut self) -> Result<ConfigBytes, BackendError> {
        self.0.read()
    }
    fn plan(&mut self, curve: &FanCurve) -> Result<Plan, BackendError> {
        let mut plan = self.0.plan(curve)?;
        plan.untouched_equal = false;
        Ok(plan)
    }
    fn write(&mut self, curve: &FanCurve) -> Result<Outcome, BackendError> {
        self.0.write(curve)
    }
}

#[test]
fn a_plan_that_would_change_unlisted_bytes_cannot_be_confirmed() {
    let backups = tempfile::tempdir().unwrap();
    let device = FakeDevice::new(fixture("after-reflash.bin"), Arc::new(ManualClock::new()));
    let mut backend = HiddenBytes(HeldDevice::new(
        device,
        "fake",
        backups.path().to_path_buf(),
    ));
    let mut app = App::load(&mut backend).unwrap();

    for action in [
        Action::Edit,
        Action::Decrease,
        Action::Review,
        Action::Confirm,
    ] {
        app.update(action, &mut backend);
        app.tick(&mut backend);
    }

    assert_eq!(backend.0.device().writes_applied(), 0);
    assert!(matches!(app.screen(), Screen::Review(_)));
    assert!(matches!(app.status(), Some(Status::Error(text)) if text.contains("not shown")));
}
