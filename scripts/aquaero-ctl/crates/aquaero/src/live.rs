//! Live readings: the status input report the aquaero sends about once a
//! second, decoded with the offsets of the kernel's `aquacomputer_d5next`
//! driver. Reading it never writes to the device.

use std::time::{Duration, Instant};

use serde_json::{json, Value};
use thiserror::Error;

use crate::error::ReadLiveError;
use crate::hid::ReportSource;

/// Input report id of the status report.
pub const STATUS_REPORT_ID: u8 = 0x01;
/// Length of the status report on an aquaero 5, its id byte included, from
/// the report descriptor (902 data bytes).
pub const STATUS_REPORT_LEN: usize = 903;
/// The shortest report that holds every field decoded here: the last fan's
/// power reading ends at 0x195.
pub const MIN_STATUS_LEN: usize = FAN_OFFSETS[3] + FAN_POWER + 2;

const SERIAL: usize = 0x07;
const FIRMWARE: usize = 0x0b;
const SENSORS: usize = 0x65;
const VIRTUAL_SENSORS: usize = 0x85;
const CALCULATED_SENSORS: usize = 0x95;
const FAN_OFFSETS: [usize; FAN_COUNT] = [0x167, 0x173, 0x17f, 0x18b];
const FAN_SPEED: usize = 0x00;
const FAN_VOLTAGE: usize = 0x04;
const FAN_CURRENT: usize = 0x06;
const FAN_POWER: usize = 0x08;
/// What a sensor reads when nothing is connected to it.
const SENSOR_NOT_AVAILABLE: u16 = 0x7fff;

pub const SENSOR_COUNT: usize = 8;
pub const VIRTUAL_SENSOR_COUNT: usize = 8;
pub const CALCULATED_SENSOR_COUNT: usize = 4;
pub const FAN_COUNT: usize = 4;

/// A fan output above this voltage means the controller has its 12 V supply.
/// In standby every output read exactly 0 V; with 12 V each read about 12 V.
pub const SUPPLY_PRESENT_HUNDREDTHS: u16 = 100;

#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum LiveError {
    #[error("input report {got:#04x} is not the status report {STATUS_REPORT_ID:#04x}")]
    WrongReport { got: u8 },
    #[error(
        "status report is {got} bytes, at least {MIN_STATUS_LEN} needed; \
         this node is probably another interface of the aquaero"
    )]
    TooShort { got: usize },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FanReading {
    pub rpm: u16,
    pub volts_hundredths: u16,
    pub milliamps: u16,
    pub watts_hundredths: u16,
}

/// Whether the controller has its 12 V supply. The device reports no such
/// flag: this is inferred from the fan output voltages, so four outputs that
/// are all switched off would also read as [`Supply::NotDetected`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Supply {
    Present,
    NotDetected,
}

impl Supply {
    pub fn describe(self) -> &'static str {
        match self {
            Self::Present => "12 V present",
            Self::NotDetected => "no 12 V detected (standby)",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LiveReadings {
    /// `NNNNN-NNNNN`, as the device reports it over USB.
    pub serial: String,
    pub firmware: u16,
    /// Temperatures in hundredths of a degree Celsius; `None` when no sensor
    /// is connected.
    pub sensors: [Option<u16>; SENSOR_COUNT],
    pub virtual_sensors: [Option<u16>; VIRTUAL_SENSOR_COUNT],
    pub calculated_sensors: [Option<u16>; CALCULATED_SENSOR_COUNT],
    pub fans: [FanReading; FAN_COUNT],
}

/// Big-endian word at `offset`; 0 past the end, which [`decode`] rules out
/// by checking the length first.
fn be16(report: &[u8], offset: usize) -> u16 {
    match report.get(offset..offset.saturating_add(2)) {
        Some([hi, lo]) => u16::from_be_bytes([*hi, *lo]),
        _ => 0,
    }
}

fn sensors<const N: usize>(report: &[u8], start: usize) -> [Option<u16>; N] {
    std::array::from_fn(|i| {
        let value = be16(report, start.saturating_add(i.saturating_mul(2)));
        (value != SENSOR_NOT_AVAILABLE).then_some(value)
    })
}

/// Decodes one status report; `report[0]` is its id.
pub fn decode(report: &[u8]) -> Result<LiveReadings, LiveError> {
    let got = report.first().copied().unwrap_or(0);
    if got != STATUS_REPORT_ID {
        return Err(LiveError::WrongReport { got });
    }
    if report.len() < MIN_STATUS_LEN {
        return Err(LiveError::TooShort { got: report.len() });
    }
    Ok(LiveReadings {
        serial: format!(
            "{:05}-{:05}",
            be16(report, SERIAL),
            be16(report, SERIAL.saturating_add(2))
        ),
        firmware: be16(report, FIRMWARE),
        sensors: sensors(report, SENSORS),
        virtual_sensors: sensors(report, VIRTUAL_SENSORS),
        calculated_sensors: sensors(report, CALCULATED_SENSORS),
        fans: FAN_OFFSETS.map(|base| FanReading {
            rpm: be16(report, base.saturating_add(FAN_SPEED)),
            volts_hundredths: be16(report, base.saturating_add(FAN_VOLTAGE)),
            milliamps: be16(report, base.saturating_add(FAN_CURRENT)),
            watts_hundredths: be16(report, base.saturating_add(FAN_POWER)),
        }),
    })
}

impl LiveReadings {
    pub fn supply(&self) -> Supply {
        if self
            .fans
            .iter()
            .any(|fan| fan.volts_hundredths > SUPPLY_PRESENT_HUNDREDTHS)
        {
            Supply::Present
        } else {
            Supply::NotDetected
        }
    }

    pub fn to_json(&self) -> Value {
        let temps = |values: &[Option<u16>]| -> Vec<Value> {
            values
                .iter()
                .map(|value| value.map_or(Value::Null, |v| json!(f64::from(v) / 100.0)))
                .collect()
        };
        json!({
            "serial": self.serial,
            "firmware": self.firmware,
            "supply": match self.supply() {
                Supply::Present => "present",
                Supply::NotDetected => "not_detected",
            },
            "sensors_c": temps(&self.sensors),
            "virtual_sensors_c": temps(&self.virtual_sensors),
            "calculated_sensors_c": temps(&self.calculated_sensors),
            "fans": self.fans.iter().enumerate().map(|(i, fan)| json!({
                "fan": i.saturating_add(1),
                "rpm": fan.rpm,
                "volts": f64::from(fan.volts_hundredths) / 100.0,
                "milliamps": fan.milliamps,
                "watts": f64::from(fan.watts_hundredths) / 100.0,
            })).collect::<Vec<_>>(),
        })
    }

    /// Human-readable lines: supply state, connected sensors, then each fan.
    pub fn render_text(&self) -> String {
        let mut lines = vec![format!(
            "aquaero {} firmware {}: {}",
            self.serial,
            self.firmware,
            self.supply().describe()
        )];
        for (i, value) in self.sensors.iter().enumerate() {
            if let Some(value) = value {
                lines.push(format!(
                    "Sensor {}: {}",
                    i.saturating_add(1),
                    hundredths(*value, "°C")
                ));
            }
        }
        for (i, fan) in self.fans.iter().enumerate() {
            lines.push(format!(
                "Fan {}: {} rpm, {}, {} mA, {}",
                i.saturating_add(1),
                fan.rpm,
                hundredths(fan.volts_hundredths, "V"),
                fan.milliamps,
                hundredths(fan.watts_hundredths, "W"),
            ));
        }
        lines.join("\n")
    }
}

/// Reads `source` until a status report arrives, skipping other reports.
/// A report with the status id but too short means this is another
/// interface of the aquaero, so it gives up at once instead of waiting.
pub fn next_readings(
    source: &mut dyn ReportSource,
    timeout: Duration,
) -> Result<LiveReadings, ReadLiveError> {
    let started = Instant::now();
    let path = source.path().to_path_buf();
    let timed_out = || ReadLiveError::Timeout {
        path: path.clone(),
        waited: timeout,
    };
    loop {
        let remaining = timeout.saturating_sub(started.elapsed());
        if remaining.is_zero() {
            return Err(timed_out());
        }
        let Some(report) = source.read_report(remaining)? else {
            return Err(timed_out());
        };
        match decode(&report) {
            Ok(readings) => return Ok(readings),
            Err(LiveError::WrongReport { .. }) => continue,
            Err(error @ LiveError::TooShort { .. }) => {
                return Err(ReadLiveError::NotStatusInterface {
                    path,
                    source: error,
                })
            }
        }
    }
}

pub fn hundredths(value: u16, unit: &str) -> String {
    format!("{}.{:02} {unit}", value / 100, value % 100)
}

/// Builds a status report holding `readings`, for tests without a device.
#[cfg(feature = "fake")]
pub fn encode(readings: &LiveReadings) -> Vec<u8> {
    let mut report = vec![0u8; STATUS_REPORT_LEN];
    if let Some(id) = report.first_mut() {
        *id = STATUS_REPORT_ID;
    }
    let mut put = |offset: usize, value: u16| {
        if let Some(word) = report.get_mut(offset..offset.saturating_add(2)) {
            word.copy_from_slice(&value.to_be_bytes());
        }
    };
    let (left, right) = readings.serial.split_once('-').unwrap_or(("0", "0"));
    put(SERIAL, left.parse().unwrap_or(0));
    put(SERIAL.saturating_add(2), right.parse().unwrap_or(0));
    put(FIRMWARE, readings.firmware);
    let groups: [(usize, &[Option<u16>]); 3] = [
        (SENSORS, &readings.sensors),
        (VIRTUAL_SENSORS, &readings.virtual_sensors),
        (CALCULATED_SENSORS, &readings.calculated_sensors),
    ];
    for (start, values) in groups {
        for (i, value) in values.iter().enumerate() {
            put(
                start.saturating_add(i.saturating_mul(2)),
                value.unwrap_or(SENSOR_NOT_AVAILABLE),
            );
        }
    }
    for (base, fan) in FAN_OFFSETS.iter().zip(&readings.fans) {
        put(base.saturating_add(FAN_SPEED), fan.rpm);
        put(base.saturating_add(FAN_VOLTAGE), fan.volts_hundredths);
        put(base.saturating_add(FAN_CURRENT), fan.milliamps);
        put(base.saturating_add(FAN_POWER), fan.watts_hundredths);
    }
    report
}

/// Readings like those of the owner's aquaero on 2026-12-22 with 12 V
/// connected; `supplied: false` zeroes every fan voltage, as in standby.
#[cfg(feature = "fake")]
pub fn sample_readings(supplied: bool) -> LiveReadings {
    let volts = |v: u16| if supplied { v } else { 0 };
    let fan = |rpm, v| FanReading {
        rpm,
        volts_hundredths: volts(v),
        milliamps: 0,
        watts_hundredths: 0,
    };
    let mut sensors = [None; SENSOR_COUNT];
    sensors[0] = Some(3529);
    LiveReadings {
        serial: "21998-56576".to_string(),
        firmware: 2104,
        sensors,
        virtual_sensors: [None; VIRTUAL_SENSOR_COUNT],
        calculated_sensors: [None; CALCULATED_SENSOR_COUNT],
        fans: [fan(0, 1199), fan(0, 1199), fan(0, 1203), fan(897, 1208)],
    }
}
