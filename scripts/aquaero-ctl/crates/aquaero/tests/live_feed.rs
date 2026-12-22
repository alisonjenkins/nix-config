// Panicking on a bad fixture is the correct failure inside a test.
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects,
    clippy::panic
)]

mod common;

use std::path::PathBuf;
use std::sync::{mpsc, Arc};
use std::time::{Duration, Instant};

use aquaero::fake::{FakeDevice, ManualClock};
use aquaero::hid::ReportSource;
use aquaero::live::{encode, sample_readings};
use aquaero::live_feed::{LiveFeed, LiveState, STALE_AFTER};

fn wait_for(feed: &LiveFeed, changed: &mpsc::Receiver<()>, done: impl Fn(&LiveState) -> bool) {
    let deadline = Instant::now() + Duration::from_secs(10);
    while !done(&feed.state()) {
        let left = deadline.saturating_duration_since(Instant::now());
        assert!(
            !left.is_zero(),
            "feed never reached the state: {:?}",
            feed.state()
        );
        let _ = changed.recv_timeout(left);
    }
}

#[test]
fn the_feed_publishes_readings_from_its_thread() {
    let (tx, rx) = mpsc::channel();
    let feed = LiveFeed::spawn(
        Box::new(|| {
            let fake = FakeDevice::new(common::config(0), Arc::new(ManualClock::new()))
                .with_input_reports(vec![encode(&sample_readings(true))], true);
            Ok(Box::new(fake) as Box<dyn ReportSource + Send>)
        }),
        move || {
            let _ = tx.send(());
        },
    );
    wait_for(&feed, &rx, |state| state.readings.is_some());
    let state = feed.state();
    assert_eq!(state.readings, Some(sample_readings(true)));
    assert_eq!(state.source, Some(PathBuf::from("/dev/fake-hidraw0")));
    assert!(!state.is_stale(Instant::now()));
    assert!(state.is_stale(Instant::now() + STALE_AFTER + Duration::from_secs(1)));
    assert!(state.fresh_readings(Instant::now()).is_some());
    assert!(state
        .fresh_readings(Instant::now() + STALE_AFTER + Duration::from_secs(1))
        .is_none());
}

#[test]
fn the_feed_reports_why_it_cannot_open_the_device() {
    let (tx, rx) = mpsc::channel();
    let feed = LiveFeed::spawn(
        Box::new(|| Err("no aquaero found".to_string())),
        move || {
            let _ = tx.send(());
        },
    );
    wait_for(&feed, &rx, |state| state.error.is_some());
    let state = feed.state();
    assert_eq!(state.error.as_deref(), Some("no aquaero found"));
    assert!(state.is_stale(Instant::now()));
}

#[test]
fn the_summary_shows_sensors_fans_and_supply() {
    let now = Instant::now();
    let state = LiveState {
        readings: Some(sample_readings(true)),
        received: Some(now),
        source: Some(PathBuf::from("/dev/hidraw19")),
        error: None,
    };
    let [head, sensors, fans] = state.summary(now);
    assert_eq!(head, "12 V present, from /dev/hidraw19");
    assert_eq!(sensors, "sensor 1 35.29 °C");
    assert!(fans.starts_with("fan 1 0 rpm 11.99 V"), "{fans}");
    assert!(fans.ends_with("fan 4 897 rpm 12.08 V"), "{fans}");
}

#[test]
fn the_summary_marks_old_readings_stale_with_the_reason() {
    let then = Instant::now();
    let state = LiveState {
        readings: Some(sample_readings(false)),
        received: Some(then),
        source: None,
        error: Some("device unplugged".to_string()),
    };
    let [head, ..] = state.summary(then + Duration::from_secs(9));
    assert_eq!(
        head,
        "STALE, last reading 9 s ago: no 12 V detected (standby) (device unplugged)"
    );
}

#[test]
fn the_summary_before_any_reading_says_why() {
    let waiting = LiveState::default().summary(Instant::now());
    assert_eq!(waiting[0], "waiting for the first status report");
    let failed = LiveState {
        error: Some("no aquaero is connected".to_string()),
        ..LiveState::default()
    };
    assert_eq!(
        failed.summary(Instant::now())[0],
        "no live readings: no aquaero is connected"
    );
}

#[test]
fn the_sample_opener_serves_the_sample_readings() {
    let mut open = aquaero::live_feed::sample_opener();
    let mut source = open().unwrap();
    let readings = aquaero::live::next_readings(source.as_mut(), Duration::from_secs(1)).unwrap();
    assert_eq!(readings, sample_readings(true));
}
