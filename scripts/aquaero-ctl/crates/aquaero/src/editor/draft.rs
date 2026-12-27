//! The curve being edited. Values are kept in hundredths, as the device
//! stores them, so repeated steps add up exactly.

use crate::curve::{FanCurve, FanMode, Point};

/// Highest temperature (100 °C) and percentage (100 %), in hundredths.
pub const MAX_HUNDREDTHS: i64 = 10_000;

/// One step of the left/right value keys.
pub const TEMP_STEP: i64 = 50;
pub const PERCENT_STEP: i64 = 100;
/// How many steps the larger keys move.
pub const BIG_STEPS: i64 = 10;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Column {
    Temperature,
    Percent,
}

/// A row of the editor: the fan's minimum power, or one curve point.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Row {
    Minimum,
    Point(usize),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Draft {
    pub fan: usize,
    pub sensor: usize,
    /// The curve controller the fan follows, and how it is driven.
    pub controller: Option<usize>,
    pub mode: Option<FanMode>,
    pub min: i64,
    /// (temperature, fan power), both in hundredths.
    pub points: Vec<(i64, i64)>,
}

impl Draft {
    pub fn from_curve(curve: &FanCurve) -> Self {
        Self {
            fan: curve.fan,
            sensor: curve.sensor,
            controller: curve.controller,
            mode: curve.mode,
            min: hundredths(curve.min_percent),
            points: curve
                .points
                .iter()
                .map(|point| (hundredths(point.temp), hundredths(point.percent)))
                .collect(),
        }
    }

    pub fn to_curve(&self) -> FanCurve {
        FanCurve {
            fan: self.fan,
            sensor: self.sensor,
            controller: self.controller,
            mode: self.mode,
            min_percent: units(self.min),
            points: self
                .points
                .iter()
                .map(|(temp, percent)| Point {
                    temp: units(*temp),
                    percent: units(*percent),
                })
                .collect(),
        }
    }

    /// The rows in editor order: the minimum, then each point.
    pub fn rows(&self) -> usize {
        self.points.len().saturating_add(1)
    }

    pub fn row(&self, index: usize) -> Row {
        match index.checked_sub(1) {
            None => Row::Minimum,
            Some(point) => Row::Point(point),
        }
    }

    /// Moves one value by `steps` of its column's step, kept within 0 to 100.
    /// The minimum row has one value, whichever column is picked.
    pub fn adjust(&mut self, row: Row, column: Column, steps: i64) {
        let step = match (row, column) {
            (Row::Point(_), Column::Temperature) => TEMP_STEP,
            _ => PERCENT_STEP,
        };
        let delta = step.saturating_mul(steps);
        let value = match (row, column) {
            (Row::Minimum, _) => Some(&mut self.min),
            (Row::Point(index), Column::Temperature) => {
                self.points.get_mut(index).map(|(temp, _)| temp)
            }
            (Row::Point(index), Column::Percent) => {
                self.points.get_mut(index).map(|(_, percent)| percent)
            }
        };
        if let Some(value) = value {
            *value = value.saturating_add(delta).clamp(0, MAX_HUNDREDTHS);
        }
    }

    /// Moves point `index` to a temperature (°C) and power (%), snapped to
    /// the editor's steps and kept within 0 to 100.
    pub fn set_point(&mut self, index: usize, temp: f64, percent: f64) {
        if let Some(point) = self.points.get_mut(index) {
            *point = (snapped(temp, TEMP_STEP), snapped(percent, PERCENT_STEP));
        }
    }

    /// Sets the fan's minimum power (%), snapped and kept within 0 to 100.
    pub fn set_min(&mut self, percent: f64) {
        self.min = snapped(percent, PERCENT_STEP);
    }
}

/// `value` in hundredths, rounded to a multiple of `step` and kept within
/// 0 to 100.
fn snapped(value: f64, step: i64) -> i64 {
    let steps = (value * 100.0 / step as f64).round() as i64;
    steps.saturating_mul(step).clamp(0, MAX_HUNDREDTHS)
}

fn hundredths(value: f64) -> i64 {
    (value * 100.0).round() as i64
}

fn units(hundredths: i64) -> f64 {
    hundredths as f64 / 100.0
}

/// How a draft's mode reads on screen.
pub fn mode_name(mode: Option<FanMode>) -> &'static str {
    match mode {
        Some(FanMode::Pwm) => "PWM signal",
        Some(FanMode::Power) => "fan power",
        None => "unchanged",
    }
}
