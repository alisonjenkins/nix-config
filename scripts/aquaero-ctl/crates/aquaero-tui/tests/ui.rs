// Panicking on a bad fixture is the correct failure inside a test.
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects,
    clippy::panic
)]

//! The live readings panel, drawn into an off-screen buffer.

use std::path::PathBuf;
use std::sync::Arc;
use std::time::Instant;

use ratatui::backend::TestBackend;
use ratatui::Terminal;

use aquaero::editor::backend::HeldDevice;
use aquaero::fake::{FakeDevice, ManualClock};
use aquaero::live::sample_readings;
use aquaero::live_feed::LiveState;
use aquaero::snapshot::ConfigBytes;
use aquaero_tui::app::App;
use aquaero_tui::ui;

fn screen(live: &LiveState) -> String {
    screen_from(FIXTURE, live)
}

fn screen_from(fixture: &str, live: &LiveState) -> String {
    let path = format!(
        "{}/../aquaero/tests/fixtures/{}",
        env!("CARGO_MANIFEST_DIR"),
        fixture
    );
    let config = ConfigBytes::new(std::fs::read(path).unwrap()).unwrap();
    let backups = tempfile::tempdir().unwrap();
    let device = FakeDevice::new(config, Arc::new(ManualClock::new()));
    let mut backend = HeldDevice::new(device, "fake", backups.path().to_path_buf());
    let app = App::load(&mut backend).unwrap();
    let mut terminal = Terminal::new(TestBackend::new(120, 30)).unwrap();
    terminal.draw(|frame| ui::draw(frame, &app, live)).unwrap();
    let buffer = terminal.backend().buffer().clone();
    (0..buffer.area.height)
        .map(|y| {
            (0..buffer.area.width)
                .map(|x| buffer[(x, y)].symbol().to_string())
                .collect::<String>()
        })
        .collect::<Vec<_>>()
        .join("\n")
}

const FIXTURE: &str = "after-reflash.bin";

#[test]
fn the_live_panel_shows_temperatures_and_fans() {
    let state = LiveState {
        readings: Some(sample_readings(true)),
        received: Some(Instant::now()),
        source: Some(PathBuf::from("/dev/hidraw19")),
        error: None,
    };
    let text = screen(&state);
    assert!(text.contains("12 V present, from /dev/hidraw19"), "{text}");
    assert!(text.contains("sensor 1 35.29 °C"), "{text}");
    assert!(text.contains("fan 4 897 rpm 12.08 V"), "{text}");
    assert!(!text.contains("not decoded yet"), "{text}");
}

#[test]
fn the_live_panel_says_why_there_are_no_readings() {
    let state = LiveState {
        error: Some("no aquaero is connected".to_string()),
        ..LiveState::default()
    };
    assert!(screen(&state).contains("no live readings: no aquaero is connected"));
}

fn live_now() -> LiveState {
    LiveState {
        readings: Some(sample_readings(true)),
        received: Some(Instant::now()),
        source: Some(PathBuf::from("/dev/hidraw19")),
        error: None,
    }
}

#[test]
fn the_curve_view_shows_where_the_live_temperature_stands() {
    // pwm-controlled.bin drives fan 4 from curve 1, which reads sensor 1.
    let text = screen_from("pwm-controlled.bin", &live_now());
    assert!(text.contains("curve controller 1, from sensor 1"), "{text}");
    assert!(text.contains("now 35.29 °C, output "), "{text}");
}

#[test]
fn the_curve_view_has_no_live_line_without_readings() {
    let text = screen_from("pwm-controlled.bin", &LiveState::default());
    assert!(text.contains("curve controller 1, from sensor 1"), "{text}");
    assert!(!text.contains("now "), "{text}");
}
