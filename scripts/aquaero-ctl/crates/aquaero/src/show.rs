//! The in-scope settings of a stored configuration, for the `show` command.

use std::fmt::Write as _;

use serde_json::{json, Value};

use crate::curve::along;
use crate::error::ProfileError;
use crate::identity::data_version;
use crate::live::LiveReadings;
use crate::profile::Profile;
use crate::snapshot::ConfigBytes;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ShownFan {
    pub fan: usize,
    pub min_hundredths: u16,
    pub max_hundredths: u16,
    pub controller: String,
    /// The control mode in words.
    pub mode: String,
    pub hold_min_power: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ShownCurve {
    pub slot: usize,
    pub data_source: String,
    /// The temperature sensor (1-based) the curve reads, when its source is one.
    pub sensor: Option<usize>,
    pub start_hundredths: u16,
    /// (temperature, controller output), both in hundredths.
    pub points: Vec<(u16, u16)>,
}

/// Where a curve stands now: its source's live temperature and the output
/// the curve gives for it, both in hundredths.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LivePoint {
    pub temp_hundredths: u16,
    pub output_hundredths: u16,
}

impl LivePoint {
    /// One short line for a curve view, such as "now 34.17 °C, output 27.4 %".
    pub fn caption(&self) -> String {
        format!(
            "now {:.2} °C, output {:.1} %",
            units(self.temp_hundredths),
            units(self.output_hundredths)
        )
    }
}

impl ShownCurve {
    /// The point on this curve at its sensor's live temperature, with
    /// straight lines between the points. `None` when the curve does not
    /// read a temperature sensor or that sensor has no reading.
    pub fn live_point(&self, readings: &LiveReadings) -> Option<LivePoint> {
        let index = self.sensor?.checked_sub(1)?;
        let temp = (*readings.sensors.get(index)?)?;
        let points: Vec<(f64, f64)> = self
            .points
            .iter()
            .map(|(t, o)| (f64::from(*t), f64::from(*o)))
            .collect();
        let output = along(&points, f64::from(temp)).round();
        Some(LivePoint {
            temp_hundredths: temp,
            output_hundredths: output.clamp(0.0, f64::from(u16::MAX)) as u16,
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Shown {
    pub data_version: u32,
    pub verified_firmware: u32,
    pub fans: Vec<ShownFan>,
    pub curves: Vec<ShownCurve>,
}

/// Decodes every fan and curve slot the configuration's own profile knows.
pub fn show(config: &ConfigBytes) -> Result<Shown, ProfileError> {
    let profile = Profile::for_data_version(data_version(config))?;
    let fans = (1..=profile.fan_count())
        .map(|fan| {
            let s = profile.fan_settings(config, fan)?;
            Ok(ShownFan {
                fan,
                min_hundredths: s.min_hundredths,
                max_hundredths: s.max_hundredths,
                controller: profile.describe_source(s.source),
                mode: profile.describe_mode(s.mode),
                hold_min_power: s.hold_min_power,
            })
        })
        .collect::<Result<Vec<_>, ProfileError>>()?;
    let curves = (1..=profile.curve_slots())
        .map(|slot| {
            let s = profile.curve_settings(config, slot)?;
            Ok(ShownCurve {
                slot,
                data_source: profile.describe_source(s.source),
                sensor: profile.sensor_of_source(s.source),
                start_hundredths: s.start_hundredths,
                points: s
                    .temperatures_hundredths
                    .into_iter()
                    .zip(s.outputs_hundredths)
                    .collect(),
            })
        })
        .collect::<Result<Vec<_>, ProfileError>>()?;
    Ok(Shown {
        data_version: profile.data_version(),
        verified_firmware: profile.firmware(),
        fans,
        curves,
    })
}

fn units(hundredths: u16) -> f64 {
    f64::from(hundredths) / 100.0
}

pub fn render_text(shown: &Shown) -> String {
    let mut out = String::new();
    // Writing to a String cannot fail.
    let _ = writeln!(
        out,
        "data version {} (layout verified on firmware {})",
        shown.data_version, shown.verified_firmware
    );
    for fan in &shown.fans {
        let _ = writeln!(
            out,
            "fan {}: minimum {:.2} %, maximum {:.2} %, controller: {}, mode: {}, hold minimum power: {}",
            fan.fan,
            units(fan.min_hundredths),
            units(fan.max_hundredths),
            fan.controller,
            fan.mode,
            if fan.hold_min_power { "on" } else { "off" }
        );
    }
    for curve in &shown.curves {
        let _ = writeln!(
            out,
            "curve controller {}: data source: {}, start {:.2} °C",
            curve.slot,
            curve.data_source,
            units(curve.start_hundredths)
        );
        for (temperature, output) in &curve.points {
            let _ = writeln!(
                out,
                "  {:.2} °C -> {:.2} %",
                units(*temperature),
                units(*output)
            );
        }
    }
    out
}

pub fn to_json(shown: &Shown) -> Value {
    let fans: Vec<Value> = shown
        .fans
        .iter()
        .map(|fan| {
            json!({
                "fan": fan.fan,
                "min_percent": units(fan.min_hundredths),
                "max_percent": units(fan.max_hundredths),
                "controller": fan.controller,
                "mode": fan.mode,
                "hold_min_power": fan.hold_min_power,
            })
        })
        .collect();
    let curves: Vec<Value> = shown
        .curves
        .iter()
        .map(|curve| {
            let points: Vec<Value> = curve
                .points
                .iter()
                .map(|(t, o)| json!({"temperature": units(*t), "output_percent": units(*o)}))
                .collect();
            json!({
                "slot": curve.slot,
                "data_source": curve.data_source,
                "start_temperature": units(curve.start_hundredths),
                "points": points,
            })
        })
        .collect();
    json!({
        "data_version": shown.data_version,
        "verified_firmware": shown.verified_firmware,
        "fans": fans,
        "curves": curves,
    })
}
