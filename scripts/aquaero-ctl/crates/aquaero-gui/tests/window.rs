// Panicking on a bad fixture is the correct failure inside a test.
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects,
    clippy::panic
)]

//! The window drawn headless and clicked through, against the fake device.

mod common;

use std::time::{Duration, Instant};

use aquaero::editor::session::Screen;
use aquaero::live_feed::sample_opener;
use aquaero_gui::GuiApp;
use common::rig;
use egui_kittest::kittest::Queryable;
use egui_kittest::Harness;

fn harness(hide: bool) -> (Harness<'static, GuiApp>, common::Rig) {
    let (model, rig) = rig(&[], hide);
    let harness = Harness::builder()
        .with_size([900.0, 1000.0])
        .build_ui_state(|ui, app: &mut GuiApp| app.show(ui), GuiApp::new(model));
    (harness, rig)
}

fn screen(harness: &Harness<'_, GuiApp>) -> Screen {
    harness.state().model().session().unwrap().screen().clone()
}

/// Opens the editor and types fan 4's minimum 1 % lower.
fn edited(harness: &mut Harness<'_, GuiApp>) -> i64 {
    open_fan(harness, 4);
    harness.run();
    assert!(matches!(screen(harness), Screen::Edit));
    let before = draft_min(harness);
    harness
        .get_by_label("minimum fan power")
        .set_value_accesskit((before - 100) as f64 / 100.0);
    harness.run();
    assert_eq!(draft_min(harness), before - 100);
    before - 100
}

fn draft_min(harness: &Harness<'_, GuiApp>) -> i64 {
    let session = harness.state().model().session().unwrap();
    session.draft().unwrap().min
}

#[test]
fn a_typed_point_is_snapped_into_the_draft() {
    let (mut harness, _rig) = harness(false);
    open_fan(&mut harness, 4);
    harness.run();

    harness
        .get_by_label("point 1 fan power")
        .set_value_accesskit(12.4);
    harness.run();

    let session = harness.state().model().session().unwrap();
    assert_eq!(session.draft().unwrap().points[0].1, 1200);
}

#[test]
fn the_overview_lists_the_fans_and_says_live_readings_are_off() {
    let (harness, _rig) = harness(false);

    harness.get_by_label("fan 4");
    harness.get_by_label("Live readings");
    harness.get_by_label("live readings are not being read");
}

#[test]
fn the_overview_shows_live_readings_from_the_background_reader() {
    let (model, _rig) = rig(&[], false);
    let app = GuiApp::new(model).with_live(Box::new(|_| sample_opener()));
    let mut harness = Harness::builder()
        .with_size([900.0, 1000.0])
        .build_ui_state(|ui, app: &mut GuiApp| app.show(ui), app);

    let deadline = Instant::now() + Duration::from_secs(5);
    while harness
        .state()
        .live_state()
        .and_then(|state| state.readings)
        .is_none()
    {
        assert!(Instant::now() < deadline, "no live reading arrived");
        std::thread::sleep(Duration::from_millis(20));
    }
    harness.step();

    harness.get_by_label_contains("12 V present");
    harness.get_by_label("sensor 1 35.29 °C");
    harness.get_by_label_contains("fan 4 897 rpm 12.08 V");
}

#[test]
fn a_reviewed_change_is_written_once_after_the_button_is_clicked() {
    let (mut harness, rig) = harness(false);
    let _ = edited(&mut harness);

    harness.get_by_label("Review the change").click();
    harness.run();
    assert!(matches!(screen(&harness), Screen::Review(_)));
    assert_eq!(rig.writes.get(), 0);

    harness.get_by_label("Write these changes").click();
    harness.run();

    assert_eq!(rig.writes.get(), 1);
    assert!(matches!(screen(&harness), Screen::Overview));
    harness.get_by_label_contains("backed up at");
}

#[test]
fn backing_out_of_the_review_writes_nothing() {
    let (mut harness, rig) = harness(false);
    let _ = edited(&mut harness);
    harness.get_by_label("Review the change").click();
    harness.run();

    harness.get_by_label("Back").click();
    harness.run();

    assert!(matches!(screen(&harness), Screen::Edit));
    assert_eq!(rig.writes.get(), 0);
}

#[test]
fn a_plan_that_would_change_unlisted_bytes_offers_no_write() {
    let (mut harness, rig) = harness(true);
    let _ = edited(&mut harness);
    harness.get_by_label("Review the change").click();
    harness.run();

    harness.get_by_label_contains("not shown");
    harness.get_by_label("Write these changes").click();
    harness.run();

    assert_eq!(rig.writes.get(), 0);
    assert!(matches!(screen(&harness), Screen::Review(_)));
}

#[test]
fn the_device_curve_marks_the_live_temperature_of_its_sensor() {
    // pwm-controlled.bin drives fan 4 from curve 1, which reads sensor 1.
    let (model, _rig) = common::rig_from("pwm-controlled.bin", &[], false);
    let app = GuiApp::new(model).with_live(Box::new(|_| sample_opener()));
    let mut harness = Harness::builder()
        .with_size([900.0, 1000.0])
        .build_ui_state(|ui, app: &mut GuiApp| app.show(ui), app);

    let deadline = Instant::now() + Duration::from_secs(5);
    while harness
        .state()
        .live_state()
        .and_then(|state| state.readings)
        .is_none()
    {
        assert!(Instant::now() < deadline, "no live reading arrived");
        std::thread::sleep(Duration::from_millis(20));
    }
    harness.step();

    harness.get_by_label_contains("now 35.29 °C, output ");
}

#[test]
fn the_device_curve_has_no_live_mark_without_live_readings() {
    let (model, _rig) = common::rig_from("pwm-controlled.bin", &[], false);
    let harness = Harness::builder()
        .with_size([900.0, 1000.0])
        .build_ui_state(|ui, app: &mut GuiApp| app.show(ui), GuiApp::new(model));

    harness.get_by_label_contains("curve controller 1, from sensor 1");
    assert!(harness.query_by_label_contains("now ").is_none());
}

/// Picks `fan` on the overview and opens its editor.
fn open_fan(harness: &mut Harness<'_, GuiApp>, fan: usize) {
    harness.get_by_label(&format!("fan {fan}")).click();
    harness.run();
    harness
        .get_by_label(&format!("Edit the fan {fan} curve"))
        .click();
    harness.run();
}

#[test]
fn every_fan_opens_the_editor() {
    let (mut harness, _rig) = harness(false);
    for fan in 1..=4 {
        open_fan(&mut harness, fan);
        assert!(matches!(screen(&harness), Screen::Edit));
        assert_eq!(draft_fan(&harness), fan);
        harness.get_by_label("Back").click();
        harness.run();
    }
}

#[test]
fn the_mode_button_is_offered_only_on_a_pwm_fan() {
    let (mut harness, _rig) = harness(false);
    open_fan(&mut harness, 1);
    harness.get_by_label("Switch PWM / power").click();
    harness.run();
    let mode = harness
        .state()
        .model()
        .session()
        .unwrap()
        .draft()
        .unwrap()
        .mode;
    assert_ne!(mode, Some(aquaero::curve::FanMode::Pwm));
    harness.get_by_label("Back").click();
    harness.run();

    open_fan(&mut harness, 4);
    harness.get_by_label("Switch PWM / power").click();
    harness.run();
    let session = harness.state().model().session().unwrap();
    assert_eq!(
        session.draft().unwrap().mode,
        Some(aquaero::curve::FanMode::Pwm)
    );
}

#[test]
fn the_controller_button_moves_to_the_next_controller() {
    let (mut harness, _rig) = harness(false);
    open_fan(&mut harness, 2);
    let before = draft_of(&harness).controller;
    harness.get_by_label("Next controller").click();
    harness.run();
    assert_ne!(draft_of(&harness).controller, before);
}

fn draft_fan(harness: &Harness<'_, GuiApp>) -> usize {
    harness
        .state()
        .model()
        .session()
        .unwrap()
        .draft()
        .unwrap()
        .fan
}

fn draft_of(harness: &Harness<'_, GuiApp>) -> aquaero::editor::draft::Draft {
    let session = harness.state().model().session().unwrap();
    session.draft().unwrap().clone()
}
