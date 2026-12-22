//! Live readings kept current on a thread of their own, for interfaces that
//! must not block on the device: the thread reads every status report as it
//! comes, so the latest one is never a stale report left in the queue.

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use crate::access::Locator;
use crate::hid::ReportSource;
use crate::live::{hundredths, next_readings, LiveReadings};

/// The device sends a status report about once a second.
pub const READ_TIMEOUT: Duration = Duration::from_secs(3);
/// Readings older than this are shown as stale.
pub const STALE_AFTER: Duration = Duration::from_secs(5);
/// Wait before opening the device again after it failed or vanished.
const RETRY_AFTER: Duration = Duration::from_secs(2);
/// Keeps a source that answers at once, such as the fake, from spinning.
const MIN_GAP: Duration = Duration::from_millis(500);

/// Opens the source to read; the error is shown as it is.
pub type Opener = Box<dyn FnMut() -> Result<Box<dyn ReportSource + Send>, String> + Send>;

#[derive(Debug, Clone, Default, PartialEq)]
pub struct LiveState {
    pub readings: Option<LiveReadings>,
    pub received: Option<Instant>,
    /// The node the readings come from.
    pub source: Option<PathBuf>,
    /// Why the latest attempt gave no readings.
    pub error: Option<String>,
}

impl LiveState {
    pub fn is_stale(&self, now: Instant) -> bool {
        self.received
            .is_none_or(|at| now.saturating_duration_since(at) > STALE_AFTER)
    }

    /// The readings, unless they are stale.
    pub fn fresh_readings(&self, now: Instant) -> Option<&LiveReadings> {
        if self.is_stale(now) {
            return None;
        }
        self.readings.as_ref()
    }

    /// Three short lines for a live panel: state, temperatures, fans.
    pub fn summary(&self, now: Instant) -> [String; 3] {
        let Some(readings) = &self.readings else {
            let state = match &self.error {
                Some(error) => format!("no live readings: {error}"),
                None => "waiting for the first status report".to_string(),
            };
            return [state, String::new(), String::new()];
        };
        let mut state = readings.supply().describe().to_string();
        if let Some(path) = &self.source {
            state.push_str(&format!(", from {}", path.display()));
        }
        if self.is_stale(now) {
            let age = self
                .received
                .map_or(0, |at| now.saturating_duration_since(at).as_secs());
            state = format!("STALE, last reading {age} s ago: {state}");
            if let Some(error) = &self.error {
                state.push_str(&format!(" ({error})"));
            }
        }
        let sensors: Vec<String> = readings
            .sensors
            .iter()
            .enumerate()
            .filter_map(|(i, value)| {
                value.map(|v| format!("sensor {} {}", i.saturating_add(1), hundredths(v, "°C")))
            })
            .collect();
        let sensors = if sensors.is_empty() {
            "no temperature sensor connected".to_string()
        } else {
            sensors.join("   ")
        };
        let fans: Vec<String> = readings
            .fans
            .iter()
            .enumerate()
            .map(|(i, fan)| {
                format!(
                    "fan {} {} rpm {}",
                    i.saturating_add(1),
                    fan.rpm,
                    hundredths(fan.volts_hundredths, "V")
                )
            })
            .collect();
        [state, sensors, fans.join("   ")]
    }
}

/// Stops its thread when dropped; the thread notices within one read.
pub struct LiveFeed {
    state: Arc<Mutex<LiveState>>,
    stop: Arc<AtomicBool>,
}

impl std::fmt::Debug for LiveFeed {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("LiveFeed")
            .field("state", &self.state())
            .finish_non_exhaustive()
    }
}

impl LiveFeed {
    /// Starts reading; `notify` runs after every change, e.g. to repaint.
    pub fn spawn(mut open: Opener, notify: impl Fn() + Send + 'static) -> Self {
        let state = Arc::new(Mutex::new(LiveState::default()));
        let stop = Arc::new(AtomicBool::new(false));
        let shared = Arc::clone(&state);
        let stopping = Arc::clone(&stop);
        thread::spawn(move || {
            let update = |change: &dyn Fn(&mut LiveState)| {
                change(&mut shared.lock().unwrap_or_else(PoisonError::into_inner));
                notify();
            };
            while !stopping.load(Ordering::Relaxed) {
                match open() {
                    Ok(mut source) => {
                        let path = source.path().to_path_buf();
                        update(&|state| state.source = Some(path.clone()));
                        while !stopping.load(Ordering::Relaxed) {
                            let started = Instant::now();
                            match next_readings(&mut *source, READ_TIMEOUT) {
                                Ok(readings) => update(&|state| {
                                    state.readings = Some(readings.clone());
                                    state.received = Some(Instant::now());
                                    state.error = None;
                                }),
                                Err(error) => {
                                    let message = error.to_string();
                                    update(&|state| state.error = Some(message.clone()));
                                    break;
                                }
                            }
                            thread::sleep(MIN_GAP.saturating_sub(started.elapsed()));
                        }
                    }
                    Err(message) => update(&|state| state.error = Some(message.clone())),
                }
                if !stopping.load(Ordering::Relaxed) {
                    thread::sleep(RETRY_AFTER);
                }
            }
        });
        Self { state, stop }
    }

    pub fn state(&self) -> LiveState {
        self.state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone()
    }
}

impl Drop for LiveFeed {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
    }
}

/// Opens the aquaero's status interface read-only, as [`Locator::open_live`]
/// finds it.
pub fn device_opener(locator: Locator, serial: Option<String>) -> Opener {
    Box::new(move || {
        locator
            .open_live(serial.as_deref(), READ_TIMEOUT)
            .map(|(reader, _)| Box::new(reader) as Box<dyn ReportSource + Send>)
            .map_err(|error| error.to_string())
    })
}

/// Live readings for development without a device: the sample status
/// report, sent over and over by a fake device.
#[cfg(feature = "fake")]
pub fn sample_opener() -> Opener {
    use crate::fake::{FakeDevice, ManualClock};
    use crate::live::{encode, sample_readings};
    use crate::snapshot::{ConfigBytes, CONFIG_LEN};

    Box::new(|| {
        let config = ConfigBytes::new(vec![0; CONFIG_LEN]).map_err(|error| error.to_string())?;
        let device = FakeDevice::new(config, Arc::new(ManualClock::new()))
            .with_input_reports(vec![encode(&sample_readings(true))], true);
        Ok(Box::new(device) as Box<dyn ReportSource + Send>)
    })
}
