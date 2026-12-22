//! The desired-state file the NixOS module renders to JSON.

use std::collections::BTreeMap;

use serde::Deserialize;

use crate::curve::{FanCurve, FanMode, Point};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum Mode {
    #[default]
    Apply,
    Check,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DesiredFan {
    pub sensor: usize,
    /// Unset keeps the curve controller the fan follows, or takes one no fan
    /// uses.
    #[serde(default)]
    pub controller: Option<usize>,
    /// Unset means PWM where the fan can send it, power control otherwise.
    #[serde(default)]
    pub mode: Option<FanMode>,
    pub min_percent: f64,
    pub points: Vec<Point>,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DesiredState {
    /// `None` means the only aquaero present.
    #[serde(default)]
    pub device_serial: Option<String>,
    #[serde(default)]
    pub mode: Mode,
    /// Key is the fan number as a string.
    pub fans: BTreeMap<String, DesiredFan>,
}

#[derive(Debug, thiserror::Error)]
pub enum DesiredError {
    #[error("desired state is not valid: {source}")]
    Parse { source: serde_json::Error },
    #[error("desired state has no fans")]
    NoFans,
    #[error("fan key {key:?} is not a positive integer")]
    BadFanKey { key: String },
}

impl DesiredState {
    pub fn from_json(text: &str) -> Result<Self, DesiredError> {
        serde_json::from_str(text).map_err(|source| DesiredError::Parse { source })
    }

    /// One curve per fan, in fan order, each numbered from its key.
    pub fn curves(&self) -> Result<Vec<FanCurve>, DesiredError> {
        if self.fans.is_empty() {
            return Err(DesiredError::NoFans);
        }
        let mut curves = Vec::with_capacity(self.fans.len());
        for (key, fan) in &self.fans {
            let number = match key.parse::<usize>() {
                Ok(n) if n > 0 => n,
                _ => return Err(DesiredError::BadFanKey { key: key.clone() }),
            };
            curves.push(FanCurve {
                fan: number,
                sensor: fan.sensor,
                controller: fan.controller,
                mode: fan.mode,
                min_percent: fan.min_percent,
                points: fan.points.clone(),
            });
        }
        // Keys sort as strings, so "10" would come before "4".
        curves.sort_by_key(|curve| curve.fan);
        Ok(curves)
    }
}
