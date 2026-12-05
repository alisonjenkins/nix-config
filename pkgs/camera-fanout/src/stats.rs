use std::path::Path;

use thiserror::Error;

/// Upper bucket edges in microseconds, ascending. 100 us steps up to 10 ms keep
/// a 60 fps decode (a few ms) to 0.1 ms resolution; coarser steps above that
/// only need to show a stall. Values above the last edge go to an overflow bucket.
pub const BUCKET_EDGES_US: &[u64] = &[
    100, 200, 300, 400, 500, 600, 700, 800, 900, 1000, 1100, 1200, 1300, 1400, 1500, 1600, 1700,
    1800, 1900, 2000, 2100, 2200, 2300, 2400, 2500, 2600, 2700, 2800, 2900, 3000, 3100, 3200, 3300,
    3400, 3500, 3600, 3700, 3800, 3900, 4000, 4100, 4200, 4300, 4400, 4500, 4600, 4700, 4800, 4900,
    5000, 5100, 5200, 5300, 5400, 5500, 5600, 5700, 5800, 5900, 6000, 6100, 6200, 6300, 6400, 6500,
    6600, 6700, 6800, 6900, 7000, 7100, 7200, 7300, 7400, 7500, 7600, 7700, 7800, 7900, 8000, 8100,
    8200, 8300, 8400, 8500, 8600, 8700, 8800, 8900, 9000, 9100, 9200, 9300, 9400, 9500, 9600, 9700,
    9800, 9900, 10000, 20000, 50000, 100_000, 200_000, 500_000, 1_000_000,
];

/// The overflow bucket reports the last edge, so its percentile reads as "at least this long".
const OVERFLOW_US: u64 = 1_000_000;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Histogram {
    counts: Vec<u64>,
}

impl Default for Histogram {
    fn default() -> Self {
        Self::new()
    }
}

impl Histogram {
    pub fn new() -> Self {
        Self {
            counts: vec![0; BUCKET_EDGES_US.len().saturating_add(1)],
        }
    }

    pub fn record(&mut self, micros: u64) {
        let index = BUCKET_EDGES_US.partition_point(|&edge| edge < micros);
        if let Some(count) = self.counts.get_mut(index) {
            *count = count.saturating_add(1);
        }
    }

    pub fn percentile(&self, p: u8) -> u64 {
        let total = self.count();
        if total == 0 {
            return 0;
        }
        let rank = total
            .saturating_mul(u64::from(p.min(100)))
            .div_ceil(100)
            .max(1);
        let mut seen = 0u64;
        for (index, count) in self.counts.iter().enumerate() {
            seen = seen.saturating_add(*count);
            if seen >= rank {
                return BUCKET_EDGES_US.get(index).copied().unwrap_or(OVERFLOW_US);
            }
        }
        OVERFLOW_US
    }

    pub fn count(&self) -> u64 {
        self.counts
            .iter()
            .fold(0u64, |total, count| total.saturating_add(*count))
    }

    pub fn reset(&mut self) {
        self.counts.fill(0);
    }
}

/// Renders a value in tenths as `N.D`.
fn tenths(value: u64) -> String {
    format!(
        "{}.{}",
        value.checked_div(10).unwrap_or(0),
        value.checked_rem(10).unwrap_or(0)
    )
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum StatsError {
    #[error("slot index {index} is out of range for {slots} slots")]
    NoSuchSlot { index: usize, slots: usize },
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct SlotCounters {
    label: String,
    written: u64,
    skipped: u64,
    oversize: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Stats {
    frames_in: u64,
    reopens: u64,
    decode: Histogram,
    slots: Vec<SlotCounters>,
}

impl Stats {
    /// Slots are labelled by their file name, so `/dev/video11` prints as `video11`.
    pub fn new<S: AsRef<str>>(slot_paths: &[S]) -> Self {
        let slots = slot_paths
            .iter()
            .map(|path| {
                let path = path.as_ref();
                let label = Path::new(path).file_name().map_or_else(
                    || path.to_owned(),
                    |name| name.to_string_lossy().into_owned(),
                );
                SlotCounters {
                    label,
                    written: 0,
                    skipped: 0,
                    oversize: 0,
                }
            })
            .collect();
        Self {
            frames_in: 0,
            reopens: 0,
            decode: Histogram::new(),
            slots,
        }
    }

    pub fn record_frame(&mut self) {
        self.frames_in = self.frames_in.saturating_add(1);
    }

    pub fn record_decode(&mut self, micros: u64) {
        self.decode.record(micros);
    }

    pub fn record_reopen(&mut self) {
        self.reopens = self.reopens.saturating_add(1);
    }

    pub fn record_slot(&mut self, index: usize, written: bool) -> Result<(), StatsError> {
        let slots = self.slots.len();
        let slot = self
            .slots
            .get_mut(index)
            .ok_or(StatsError::NoSuchSlot { index, slots })?;
        let counter = if written {
            &mut slot.written
        } else {
            &mut slot.skipped
        };
        *counter = counter.saturating_add(1);
        Ok(())
    }

    /// A JPEG too large for a passthrough slot's buffers; it was dropped, not written.
    pub fn record_oversize(&mut self, index: usize) -> Result<(), StatsError> {
        let slots = self.slots.len();
        let slot = self
            .slots
            .get_mut(index)
            .ok_or(StatsError::NoSuchSlot { index, slots })?;
        slot.oversize = slot.oversize.saturating_add(1);
        Ok(())
    }

    /// `window_ms` is the wall-clock length of the window the counters cover.
    pub fn format_line(&self, window_ms: u64) -> String {
        let fps_tenths = self
            .frames_in
            .saturating_mul(10_000)
            .checked_div(window_ms)
            .unwrap_or(0);
        let p50_tenths = self.decode.percentile(50).checked_div(100).unwrap_or(0);
        let p99_tenths = self.decode.percentile(99).checked_div(100).unwrap_or(0);
        let mut line = format!(
            "stats input_fps={} decode_ms_p50={} decode_ms_p99={} reopens={}",
            tenths(fps_tenths),
            tenths(p50_tenths),
            tenths(p99_tenths),
            self.reopens,
        );
        for slot in &self.slots {
            line.push_str(&format!(
                " {}={}/{}",
                slot.label, slot.written, slot.skipped
            ));
            // Only passthrough slots can drop oversize frames; others keep the two-field form.
            if slot.oversize > 0 {
                line.push_str(&format!("/{}", slot.oversize));
            }
        }
        line
    }

    pub fn reset(&mut self) {
        self.frames_in = 0;
        self.reopens = 0;
        self.decode.reset();
        for slot in &mut self.slots {
            slot.written = 0;
            slot.skipped = 0;
            slot.oversize = 0;
        }
    }
}

#[cfg(test)]
// Test code panics on bad setup by design, and its indices and counters are fixed literals.
#[allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)]
mod tests {
    use super::*;

    /// Deterministic pseudo-random values (LCG), so the reference distribution is fixed.
    fn lcg_values(n: usize, modulus: u64) -> Vec<u64> {
        let mut state: u64 = 42;
        (0..n)
            .map(|_| {
                state = state
                    .wrapping_mul(6_364_136_223_846_793_005)
                    .wrapping_add(1_442_695_040_888_963_407);
                (state >> 33) % modulus
            })
            .collect()
    }

    fn bucket_index(micros: u64) -> usize {
        BUCKET_EDGES_US.partition_point(|&edge| edge < micros)
    }

    fn nearest_rank(sorted: &[u64], p: u8) -> u64 {
        let n = sorted.len() as u64;
        let rank = (n * u64::from(p)).div_ceil(100).max(1);
        sorted[(rank - 1) as usize]
    }

    #[test]
    fn percentiles_are_within_one_bucket_of_sorted_reference() {
        let values = lcg_values(1000, 20_000);
        let mut hist = Histogram::new();
        for &v in &values {
            hist.record(v);
        }
        let mut sorted = values.clone();
        sorted.sort_unstable();
        for p in [50u8, 99] {
            let reference = nearest_rank(&sorted, p);
            let got = hist.percentile(p);
            let got_bucket = bucket_index(got);
            let ref_bucket = bucket_index(reference);
            assert!(
                got_bucket.abs_diff(ref_bucket) <= 1,
                "p{p}: histogram returned {got} us (bucket {got_bucket}), \
                 sorted reference {reference} us (bucket {ref_bucket})"
            );
        }
    }

    #[test]
    fn empty_histogram_percentile_is_zero() {
        let hist = Histogram::new();
        assert_eq!(hist.count(), 0);
        assert_eq!(hist.percentile(50), 0);
        assert_eq!(hist.percentile(99), 0);
    }

    #[test]
    fn percentile_of_exact_edge_returns_that_edge() {
        let mut hist = Histogram::new();
        for _ in 0..100 {
            hist.record(3900);
        }
        assert_eq!(hist.percentile(50), 3900);
        assert_eq!(hist.percentile(100), 3900);
    }

    #[test]
    fn overflow_values_land_in_last_bucket() {
        let mut hist = Histogram::new();
        hist.record(5_000_000);
        assert_eq!(hist.count(), 1);
        assert_eq!(hist.counts.last().copied(), Some(1));
        assert_eq!(hist.percentile(99), OVERFLOW_US);
    }

    #[test]
    fn reset_clears_counts() {
        let mut hist = Histogram::new();
        hist.record(500);
        hist.record(9_000_000);
        hist.reset();
        assert_eq!(hist.count(), 0);
        assert_eq!(hist.percentile(50), 0);
    }

    #[test]
    fn record_slot_out_of_range_is_an_error() {
        let mut stats = Stats::new(&["/dev/video11", "/dev/video12"]);
        assert_eq!(
            stats.record_slot(2, true),
            Err(StatsError::NoSuchSlot { index: 2, slots: 2 })
        );
    }

    #[test]
    fn format_line_matches_contract_example() {
        let mut stats = Stats::new(&[
            "/dev/video11",
            "/dev/video12",
            "/dev/video13",
            "/dev/video14",
            "/dev/video15",
        ]);
        for _ in 0..3600 {
            stats.record_frame();
        }
        // 50 decodes at 3.9 ms, 40 at 4.5 ms, 9 at 5.2 ms: p50 = 3.9 ms, p99 = 5.2 ms.
        for _ in 0..50 {
            stats.record_decode(3900);
        }
        for _ in 0..40 {
            stats.record_decode(4500);
        }
        for _ in 0..9 {
            stats.record_decode(5200);
        }
        for _ in 0..1800 {
            stats.record_slot(0, true).unwrap();
            stats.record_slot(1, false).unwrap();
            stats.record_slot(2, true).unwrap();
            stats.record_slot(4, true).unwrap();
        }
        for _ in 0..1800 {
            stats.record_slot(3, true).unwrap();
            stats.record_slot(3, true).unwrap();
        }
        assert_eq!(
            stats.format_line(60_000),
            "stats input_fps=60.0 decode_ms_p50=3.9 decode_ms_p99=5.2 reopens=0 \
             video11=1800/0 video12=0/1800 video13=1800/0 video14=3600/0 video15=1800/0"
        );
    }

    #[test]
    fn format_line_with_zero_window_reports_zero_fps() {
        let stats = Stats::new(&["/dev/video11"]);
        assert_eq!(
            stats.format_line(0),
            "stats input_fps=0.0 decode_ms_p50=0.0 decode_ms_p99=0.0 reopens=0 video11=0/0"
        );
    }

    #[test]
    fn reset_clears_all_counters() {
        let mut stats = Stats::new(&["/dev/video11"]);
        stats.record_frame();
        stats.record_reopen();
        stats.record_decode(2000);
        stats.record_slot(0, false).unwrap();
        stats.reset();
        assert_eq!(
            stats.format_line(60_000),
            "stats input_fps=0.0 decode_ms_p50=0.0 decode_ms_p99=0.0 reopens=0 video11=0/0"
        );
    }

    #[test]
    fn oversize_shows_as_third_field_only_when_seen() {
        let mut stats = Stats::new(&["/dev/video15", "/dev/video16"]);
        stats.record_slot(1, true).unwrap();
        stats.record_oversize(1).unwrap();
        stats.record_oversize(1).unwrap();
        assert_eq!(
            stats.format_line(60_000),
            "stats input_fps=0.0 decode_ms_p50=0.0 decode_ms_p99=0.0 reopens=0 \
             video15=0/0 video16=1/0/2"
        );
        stats.reset();
        assert_eq!(
            stats.format_line(60_000),
            "stats input_fps=0.0 decode_ms_p50=0.0 decode_ms_p99=0.0 reopens=0 \
             video15=0/0 video16=0/0"
        );
    }

    #[test]
    fn record_oversize_out_of_range_is_an_error() {
        let mut stats = Stats::new(&["/dev/video16"]);
        assert_eq!(
            stats.record_oversize(1),
            Err(StatsError::NoSuchSlot { index: 1, slots: 1 })
        );
    }
}
