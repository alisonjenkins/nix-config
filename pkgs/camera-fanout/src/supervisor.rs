use std::time::{Duration, Instant};

use rustix::io::Errno;

// Starts small so a camera that re-enumerates after a USB hiccup is back within a frame or two.
pub const BACKOFF_START: Duration = Duration::from_millis(250);
// Caps the doubling so a long outage still probes the camera every 5 s.
pub const BACKOFF_CAP: Duration = Duration::from_secs(5);
// Past this, the device is treated as gone for good and the daemon exits so systemd restarts it fresh.
pub const GIVE_UP: Duration = Duration::from_secs(60);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum State {
    Opening,
    Streaming,
    Backoff { until: Instant },
    Exit(u8),
}

#[derive(Debug)]
pub struct Supervisor {
    state: State,
    next_backoff: Duration,
    failing_since: Option<Instant>,
}

impl Supervisor {
    pub fn new() -> Self {
        Self {
            state: State::Opening,
            next_backoff: BACKOFF_START,
            failing_since: None,
        }
    }

    pub fn state(&self) -> State {
        self.state
    }

    pub fn on_opened(&mut self, _now: Instant) {
        self.state = State::Streaming;
    }

    pub fn on_frame(&mut self, _now: Instant) {
        self.failing_since = None;
        self.next_backoff = BACKOFF_START;
    }

    // Returns the backoff chosen for the next open, or None when the failures have lasted GIVE_UP.
    pub fn on_failure(&mut self, now: Instant) -> Option<Duration> {
        let since = *self.failing_since.get_or_insert(now);
        if now.saturating_duration_since(since) >= GIVE_UP {
            self.state = State::Exit(1);
            return None;
        }
        let backoff = self.next_backoff;
        self.next_backoff = backoff.saturating_mul(2).min(BACKOFF_CAP);
        self.state = State::Backoff {
            until: now.checked_add(backoff).unwrap_or(now),
        };
        Some(backoff)
    }

    pub fn poll_backoff(&mut self, now: Instant) {
        if matches!(self.state, State::Backoff { until } if now >= until) {
            self.state = State::Opening;
        }
    }

    pub fn failing_for(&self, now: Instant) -> Duration {
        self.failing_since
            .map_or(Duration::ZERO, |since| now.saturating_duration_since(since))
    }
}

pub fn errno_name(errno: Errno) -> String {
    let name = match errno {
        Errno::NODEV => "ENODEV",
        Errno::NOENT => "ENOENT",
        Errno::IO => "EIO",
        Errno::INVAL => "EINVAL",
        Errno::BUSY => "EBUSY",
        Errno::AGAIN => "EAGAIN",
        Errno::NOMEM => "ENOMEM",
        Errno::BADF => "EBADF",
        Errno::INTR => "EINTR",
        Errno::NOTTY => "ENOTTY",
        Errno::PIPE => "EPIPE",
        Errno::NXIO => "ENXIO",
        Errno::ACCESS => "EACCES",
        Errno::PERM => "EPERM",
        Errno::TIMEDOUT => "ETIMEDOUT",
        _ => return format!("errno{}", errno.raw_os_error()),
    };
    name.to_owned()
}

impl Default for Supervisor {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
// Test fixtures panic on bad setup; the durations and instants are literal offsets from one start time.
#[allow(
    clippy::panic,
    clippy::arithmetic_side_effects,
    clippy::unwrap_used,
    clippy::expect_used
)]
mod tests {
    use super::*;

    fn ms(millis: u64) -> Duration {
        Duration::from_millis(millis)
    }

    fn secs(seconds: u64) -> Duration {
        Duration::from_secs(seconds)
    }

    fn next_open(state: State) -> Instant {
        match state {
            State::Backoff { until } => until,
            other => panic!("expected Backoff, got {other:?}"),
        }
    }

    // Fails each open at its backoff expiry while the next open still falls inside `span`.
    // Returns the state after the last failure, which is Backoff with an expiry past the span.
    fn fail_for(sup: &mut Supervisor, from: Instant, span: Duration) -> State {
        let end = from + span;
        let mut now = from;
        loop {
            sup.on_failure(now);
            let state = sup.state();
            let State::Backoff { until } = state else {
                return state;
            };
            if until > end {
                return state;
            }
            sup.poll_backoff(until);
            now = until;
        }
    }

    // Fails every open from `from` until the supervisor gives up; returns the give-up instant.
    fn fail_until_exit(sup: &mut Supervisor, from: Instant) -> Instant {
        let mut now = from;
        loop {
            sup.on_failure(now);
            match sup.state() {
                State::Exit(_) => return now,
                State::Backoff { until } => {
                    sup.poll_backoff(until);
                    now = until;
                }
                other => panic!("unexpected state {other:?}"),
            }
        }
    }

    #[test]
    fn silence_then_reopen() {
        let t0 = Instant::now();
        let mut sup = Supervisor::new();
        sup.on_opened(t0);
        assert_eq!(sup.state(), State::Streaming);
        assert_eq!(sup.on_failure(t0), Some(ms(250)));
        assert_eq!(
            sup.state(),
            State::Backoff {
                until: t0 + ms(250)
            }
        );
        sup.poll_backoff(t0 + ms(249));
        assert!(matches!(sup.state(), State::Backoff { .. }));
        sup.poll_backoff(t0 + ms(250));
        assert_eq!(sup.state(), State::Opening);
    }

    #[test]
    fn backoff_doubles_and_caps() {
        let t0 = Instant::now();
        let mut sup = Supervisor::new();
        sup.on_opened(t0);
        let mut now = t0;
        for expected in [250, 500, 1000, 2000, 4000, 5000, 5000] {
            assert_eq!(sup.on_failure(now), Some(ms(expected)));
            let until = next_open(sup.state());
            sup.poll_backoff(until);
            now = until;
        }
    }

    #[test]
    fn frame_resets_give_up_timer_and_backoff() {
        let t0 = Instant::now();
        let mut sup = Supervisor::new();
        sup.on_opened(t0);
        let open = next_open(fail_for(&mut sup, t0, secs(50)));
        sup.poll_backoff(open);
        sup.on_opened(open);
        sup.on_frame(open);
        assert_eq!(
            sup.on_failure(open),
            Some(ms(250)),
            "first failure after a frame"
        );
        let next = open + ms(250);
        sup.poll_backoff(next);
        let state = fail_for(&mut sup, next, secs(59));
        assert!(matches!(state, State::Backoff { .. }), "state: {state:?}");
    }

    #[test]
    fn sixty_seconds_of_failures_exits_1() {
        let t0 = Instant::now();
        let mut sup = Supervisor::new();
        sup.on_opened(t0);
        let open = next_open(fail_for(&mut sup, t0, secs(60)));
        sup.poll_backoff(open);
        assert_eq!(sup.on_failure(open), None);
        assert_eq!(sup.state(), State::Exit(1));
        assert!(open.saturating_duration_since(t0) >= secs(60));
    }

    #[test]
    fn errno_name_maps_the_logged_codes() {
        assert_eq!(errno_name(Errno::NODEV), "ENODEV");
        assert_eq!(errno_name(Errno::TIMEDOUT), "ETIMEDOUT");
    }

    #[test]
    fn errno_name_falls_back_to_the_number() {
        assert_eq!(
            errno_name(Errno::LOOP),
            format!("errno{}", Errno::LOOP.raw_os_error())
        );
    }

    #[test]
    fn open_without_frame_does_not_reset() {
        let t0 = Instant::now();
        let mut sup = Supervisor::new();
        sup.on_opened(t0);
        let open = next_open(fail_for(&mut sup, t0, secs(30)));
        sup.poll_backoff(open);
        sup.on_opened(open);
        let exit_at = fail_until_exit(&mut sup, open);
        let gave_up_after = exit_at.saturating_duration_since(t0);
        assert!(
            gave_up_after >= GIVE_UP && gave_up_after < GIVE_UP + BACKOFF_CAP,
            "give-up fired at {gave_up_after:?} after the first failure"
        );
    }
}
