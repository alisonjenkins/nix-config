// Panicking on a bad fixture is the correct failure inside a test.
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects,
    clippy::panic
)]

//! The window's state, driven against the fake device.

mod common;

use aquaero::curve::FanCurve;
use aquaero::editor::backend::{Backend, BackendError};
use aquaero::editor::session::{Screen, Status};
use aquaero::plan::Plan;
use aquaero::snapshot::ConfigBytes;
use aquaero::workflow::Outcome;
use aquaero_gui::model::{Model, Opener};
use common::rig;

struct Unplugged;

impl Backend for Unplugged {
    fn label(&self) -> String {
        "unplugged".into()
    }
    fn read(&mut self) -> Result<ConfigBytes, BackendError> {
        Err(BackendError("no such device".into()))
    }
    fn plan(&mut self, _: &FanCurve) -> Result<Plan, BackendError> {
        Err(BackendError("no such device".into()))
    }
    fn write(&mut self, _: &FanCurve) -> Result<Outcome, BackendError> {
        Err(BackendError("no such device".into()))
    }
}

/// Opens the editor on fan 4, lowers its minimum by 1 % and asks for review.
fn reviewed(model: &mut Model) {
    model.act(|session, _| session.edit());
    model.act(|session, _| {
        let min = session.draft().unwrap().min;
        session
            .draft_mut()
            .unwrap()
            .set_min((min - 100) as f64 / 100.0);
    });
    model.act(|session, backend| session.review(backend));
    assert!(matches!(
        model.session().unwrap().screen(),
        Screen::Review(_)
    ));
}

#[test]
fn one_device_opens_without_a_choice() {
    let (model, rig) = rig(&["only"], false);

    assert!(model.devices().is_empty());
    assert!(model.session().is_some());
    assert_eq!(*rig.opened.borrow(), vec![None]);
}

#[test]
fn several_devices_wait_for_a_choice() {
    let (mut model, rig) = rig(&["b", "a", "b"], false);

    assert_eq!(model.devices(), ["a", "b"]);
    assert!(model.session().is_none());

    model.open(Some("b"));

    assert!(model.session().is_some());
    assert_eq!(*rig.opened.borrow(), vec![Some("b".to_owned())]);

    model.close();
    assert!(model.session().is_none());
}

#[test]
fn a_device_that_cannot_be_read_is_reported_and_left_closed() {
    let opener: Opener = Box::new(|_| Box::new(Unplugged));
    let model = Model::new(Vec::new(), opener);

    assert!(model.session().is_none());
    assert!(model.error().unwrap().contains("no such device"));
}

#[test]
fn a_confirmed_write_runs_once_on_the_frame_after_it_is_shown() {
    let (mut model, rig) = rig(&[], false);
    reviewed(&mut model);

    assert!(!model.frame());
    assert_eq!(rig.writes.get(), 0);

    model.act(|session, _| session.confirm());
    assert!(model.busy());

    assert!(model.frame());
    assert_eq!(rig.writes.get(), 0);

    assert!(!model.frame());
    assert_eq!(rig.writes.get(), 1);

    let session = model.session().unwrap();
    assert!(matches!(session.screen(), Screen::Overview));
    assert!(matches!(session.status(), Some(Status::Info(text)) if text.contains("backed up")));

    assert!(!model.frame());
    assert_eq!(rig.writes.get(), 1);
}

#[test]
fn a_plan_that_would_change_unlisted_bytes_is_never_written() {
    let (mut model, rig) = rig(&[], true);
    reviewed(&mut model);

    model.act(|session, _| session.confirm());
    model.frame();
    model.frame();

    assert_eq!(rig.writes.get(), 0);
    let session = model.session().unwrap();
    assert!(matches!(session.screen(), Screen::Review(_)));
    assert!(matches!(session.status(), Some(Status::Error(text)) if text.contains("not shown")));
}

#[test]
fn closing_waits_for_a_confirmed_write() {
    let (mut model, rig) = rig(&["a", "b"], false);
    model.open(Some("a"));
    reviewed(&mut model);
    model.act(|session, _| session.confirm());

    model.close();

    assert!(model.session().is_some());
    model.frame();
    model.frame();
    assert_eq!(rig.writes.get(), 1);
}
