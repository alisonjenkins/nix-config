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
    let path = format!(
        "{}/../aquaero/tests/fixtures/{}",
        env!("CARGO_MANIFEST_DIR"),
        FIXTURE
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
