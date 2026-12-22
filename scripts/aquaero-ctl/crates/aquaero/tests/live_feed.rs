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
