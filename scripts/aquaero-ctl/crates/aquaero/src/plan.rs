//! What it would take to make the device match desired curves: the intended
//! configuration, and each change with its old and new value and the bytes it
//! touches. Building a plan never touches the device.

use std::ops::Range;

use crate::curve::{FanCurve, FanMode, Point};
use crate::diff::{diff, VolatileSet};
use crate::error::{PlanError, ProfileError};
use crate::profile::{Profile, NO_SOURCE};
use crate::snapshot::ConfigBytes;

/// The sensor a curve controller with no source is read as following, so an
/// unused controller can be edited.
const DEFAULT_SENSOR: usize = 1;

/// The smallest controller output the device accepts without treating it as
/// "off" (0.01 %), so a curve that reaches its floor never stops the fan.
const MIN_OUTPUT_HUNDREDTHS: i64 = 1;
const FULL_OUTPUT_HUNDREDTHS: i64 = 10_000;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Change {
    pub name: String,
    pub old: String,
    pub new: String,
    /// The byte positions this change touches.
    pub positions: Vec<Range<usize>>,
}

/// Fans outside the change that follow a curve controller it rewrites: their
/// speed changes too.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Shared {
    pub slot: usize,
    pub fans: Vec<usize>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Plan {
    pub changes: Vec<Change>,
    /// True when every byte outside the changes is as it was.
    pub untouched_equal: bool,
    /// True when the device already holds this state: no changes, no write.
    pub already_applied: bool,
    /// The whole configuration to write.
    pub intended: ConfigBytes,
    /// Other fans the rewritten curve controllers also drive.
    pub shared: Vec<Shared>,
}

/// What to do when a curve controller the change rewrites also drives a fan
/// the change does not include.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Sharing {
    /// Refuse: nobody is there to read a warning (desired state files).
    Refuse,
    /// Plan it, and name those fans in [`Plan::shared`] (the editor).
    Allow,
}

/// One curve controller's new contents.
#[derive(Debug, Clone, PartialEq, Eq)]
struct CurveWrite {
    sensor_source: u16,
    temperatures: Vec<u16>,
    outputs: Vec<u16>,
}

/// One fan's curve, refusing to take a controller from a fan it leaves out.
pub fn build_plan(
    snapshot: &ConfigBytes,
    desired: &FanCurve,
    profile: &Profile,
) -> Result<Plan, PlanError> {
    plan_fans(
        snapshot,
        std::slice::from_ref(desired),
        profile,
        Sharing::Refuse,
    )
}

/// Every fan in `desired` at once, as one write.
pub fn plan_fans(
    snapshot: &ConfigBytes,
    desired: &[FanCurve],
    profile: &Profile,
    sharing: Sharing,
) -> Result<Plan, PlanError> {
    let on_profile = |source| PlanError::Profile { source };
    for (index, curve) in desired.iter().enumerate() {
        curve
            .validate(profile.curve_points())
            .map_err(|source| PlanError::Curve { source })?;
        profile.fan_offsets(curve.fan).map_err(on_profile)?;
        if desired
            .iter()
            .take(index)
            .any(|other| other.fan == curve.fan)
        {
            return Err(PlanError::FanTwice { fan: curve.fan });
        }
    }
    let slots = choose_controllers(snapshot, desired, profile)?;
    let requested: Vec<usize> = desired.iter().map(|curve| curve.fan).collect();

    let mut unique_slots: Vec<usize> = slots.clone();
    unique_slots.sort_unstable();
    unique_slots.dedup();
    let mut shared = Vec::new();
    for slot in &unique_slots {
        let others = fans_on_controller(snapshot, profile, *slot)?
            .into_iter()
            .filter(|fan| !requested.contains(fan))
            .collect::<Vec<_>>();
        if let Some(first) = others.first() {
            if sharing == Sharing::Refuse {
                return Err(PlanError::CurveInUse {
                    slot: *slot,
                    fan: *first,
                });
            }
            shared.push(Shared {
                slot: *slot,
                fans: others,
            });
        }
    }

    let mut bytes = snapshot.as_slice().to_vec();
    let mut changes = Vec::new();
    let mut written: Vec<(usize, usize, CurveWrite)> = Vec::new();
    for (curve, slot) in desired.iter().zip(&slots) {
        let write = plan_fan(snapshot, &mut bytes, &mut changes, curve, *slot, profile)?;
        match written.iter().find(|(done, _, _)| done == slot) {
            Some((_, _, earlier)) if *earlier == write => {}
            Some((_, first, _)) => {
                return Err(PlanError::ControllerConflict {
                    slot: *slot,
                    first: *first,
                    second: curve.fan,
                });
            }
            None => {
                write_curve(snapshot, &mut bytes, &mut changes, *slot, &write, profile)?;
                written.push((*slot, curve.fan, write));
            }
        }
    }
    let intended = ConfigBytes::new(bytes).map_err(|_| PlanError::Profile {
        source: ProfileError::OutOfRange { offset: 0 },
    })?;

    let untouched_equal = diff(snapshot, &intended, &VolatileSet::none())
        .iter()
        .all(|run| {
            (run.offset..run.offset.saturating_add(run.before.len())).all(|at| {
                changes
                    .iter()
                    .any(|change| change.positions.iter().any(|range| range.contains(&at)))
            })
        });

    Ok(Plan {
        already_applied: changes.is_empty(),
        changes,
        untouched_equal,
        intended,
        shared,
    })
}

/// The fans (1-based) that follow curve controller `slot`.
pub fn fans_on_controller(
    config: &ConfigBytes,
    profile: &Profile,
    slot: usize,
) -> Result<Vec<usize>, PlanError> {
    let on_profile = |source| PlanError::Profile { source };
    let source = profile.curve_source(slot).map_err(on_profile)?;
    let mut fans = Vec::new();
    for fan in 1..=profile.fan_count() {
        if profile
            .fan_settings(config, fan)
            .map_err(on_profile)?
            .source
            == source
        {
            fans.push(fan);
        }
    }
    Ok(fans)
}

/// The controller each curve uses: the one it names, else the one its fan
/// follows now, else the lowest one no fan follows and no other curve here
/// takes. Curves are given free controllers in fan order.
fn choose_controllers(
    snapshot: &ConfigBytes,
    desired: &[FanCurve],
    profile: &Profile,
) -> Result<Vec<usize>, PlanError> {
    let on_profile = |source| PlanError::Profile { source };
    let mut chosen: Vec<Option<usize>> = Vec::with_capacity(desired.len());
    for curve in desired {
        let slot = match curve.controller {
            Some(slot) => {
                profile.curve_source(slot).map_err(on_profile)?;
                Some(slot)
            }
            None => current_controller(snapshot, profile, curve.fan)?,
        };
        chosen.push(slot);
    }
    let mut order: Vec<usize> = (0..desired.len()).collect();
    order.sort_by_key(|index| desired.get(*index).map(|curve| curve.fan));
    for index in order {
        if chosen.get(index).copied().flatten().is_some() {
            continue;
        }
        let fan = desired.get(index).map_or(0, |curve| curve.fan);
        let taken: Vec<usize> = chosen.iter().copied().flatten().collect();
        let free = free_controller(snapshot, profile, &taken)?
            .ok_or(PlanError::NoFreeController { fan })?;
        if let Some(slot) = chosen.get_mut(index) {
            *slot = Some(free);
        }
    }
    Ok(chosen.into_iter().flatten().collect())
}

/// The curve controller fan `fan` follows now, if it follows one.
fn current_controller(
    config: &ConfigBytes,
    profile: &Profile,
    fan: usize,
) -> Result<Option<usize>, PlanError> {
    let source = profile
        .fan_settings(config, fan)
        .map_err(|source| PlanError::Profile { source })?
        .source;
    Ok(profile.curve_of_source(source))
}

/// The lowest curve controller no fan follows and not in `taken`.
fn free_controller(
    config: &ConfigBytes,
    profile: &Profile,
    taken: &[usize],
) -> Result<Option<usize>, PlanError> {
    for slot in 1..=profile.curve_slots() {
        if !taken.contains(&slot) && fans_on_controller(config, profile, slot)?.is_empty() {
            return Ok(Some(slot));
        }
    }
    Ok(None)
}

/// The control mode byte the fan gets.
fn mode_for(curve: &FanCurve, now: u8, profile: &Profile) -> Result<u8, PlanError> {
    let fan = curve.fan;
    match curve.mode {
        Some(FanMode::Pwm) if profile.supports_pwm(fan) => Ok(profile.pwm_mode()),
        Some(FanMode::Pwm) => Err(PlanError::PwmNotSupported { fan }),
        Some(FanMode::Power) => Ok(profile.power_mode()),
        // PWM where the fan can send it: the radiator fans on fan 4 are
        // powered from elsewhere, and the aquaero only sends the signal.
        None if profile.supports_pwm(fan) => Ok(profile.pwm_mode()),
        None if now == profile.power_mode() => Ok(now),
        None => Err(PlanError::ModeNotEditable {
            fan,
            mode: profile.describe_mode(now),
        }),
    }
}

/// Writes fan `curve.fan`'s own settings into `bytes` and returns what its
/// curve controller must hold.
fn plan_fan(
    snapshot: &ConfigBytes,
    bytes: &mut [u8],
    changes: &mut Vec<Change>,
    curve: &FanCurve,
    slot: usize,
    profile: &Profile,
) -> Result<CurveWrite, PlanError> {
    let on_profile = |source| PlanError::Profile { source };
    let fan = curve.fan;
    let fan_offsets = profile.fan_offsets(fan).map_err(on_profile)?;
    let fan_now = profile.fan_settings(snapshot, fan).map_err(on_profile)?;
    let curve_source = profile.curve_source(slot).map_err(on_profile)?;
    let sensor_source = profile.sensor_source(curve.sensor).map_err(on_profile)?;
    let mode = mode_for(curve, fan_now.mode, profile)?;

    // The fan's own range is what the controller's 0 to 100 % maps onto.
    let min = to_hundredths(curve.min_percent);
    let max = i64::from(fan_now.max_hundredths);
    if max <= min {
        return Err(PlanError::NoFanRange {
            min: curve.min_percent,
            max: hundredths_to_percent(max),
        });
    }
    for (index, point) in curve.points.iter().enumerate() {
        if to_hundredths(point.percent) > max {
            return Err(PlanError::PercentAboveFanMaximum {
                index,
                value: point.percent,
                max: hundredths_to_percent(max),
            });
        }
    }

    let expanded = curve
        .expand(profile.curve_points())
        .map_err(|source| PlanError::Curve { source })?;
    let temperatures: Vec<u16> = expanded.iter().map(|(temp, _)| clamp_u16(*temp)).collect();
    let outputs: Vec<u16> = expanded
        .iter()
        .map(|(_, percent)| clamp_u16(output_for(*percent, min, max)))
        .collect();

    // Hold minimum power: the fan never switches off. Other flags stay as they are.
    let flags_now = byte_at(snapshot.as_slice(), fan_offsets.settings)?;
    put_byte(
        bytes,
        fan_offsets.settings,
        flags_now | profile.hold_min_power_flag(),
    )?;
    put_byte(bytes, fan_offsets.mode, mode)?;
    put(bytes, fan_offsets.min, clamp_u16(min))?;
    put(bytes, fan_offsets.source, curve_source)?;

    let mut add = |name: String, old: String, new: String, positions: Vec<Range<usize>>| {
        if old != new {
            changes.push(Change {
                name,
                old,
                new,
                positions,
            });
        }
    };
    add(
        format!("fan {fan} minimum power"),
        percent_text(i64::from(fan_now.min_hundredths)),
        percent_text(min),
        vec![span(fan_offsets.min, 2)],
    );
    add(
        format!("fan {fan} control mode"),
        profile.describe_mode(fan_now.mode),
        profile.describe_mode(mode),
        vec![span(fan_offsets.mode, 1)],
    );
    add(
        format!("fan {fan} hold minimum power"),
        on_off(fan_now.hold_min_power),
        on_off(true),
        vec![span(fan_offsets.settings, 1)],
    );
    add(
        format!("fan {fan} controller"),
        profile.describe_source(fan_now.source),
        profile.describe_source(curve_source),
        vec![span(fan_offsets.source, 2)],
    );
    Ok(CurveWrite {
        sensor_source,
        temperatures,
        outputs,
    })
}

/// Writes curve controller `slot` into `bytes`.
fn write_curve(
    snapshot: &ConfigBytes,
    bytes: &mut [u8],
    changes: &mut Vec<Change>,
    slot: usize,
    write: &CurveWrite,
    profile: &Profile,
) -> Result<(), PlanError> {
    let on_profile = |source| PlanError::Profile { source };
    let offsets = profile.curve_offsets(slot).map_err(on_profile)?;
    let now = profile.curve_settings(snapshot, slot).map_err(on_profile)?;
    put(bytes, offsets.source, write.sensor_source)?;
    put(bytes, offsets.start, 0)?;
    for (index, value) in write.temperatures.iter().enumerate() {
        put(bytes, nth_u16(offsets.temperatures, index), *value)?;
    }
    for (index, value) in write.outputs.iter().enumerate() {
        put(bytes, nth_u16(offsets.outputs, index), *value)?;
    }

    let mut add = |name: String, old: String, new: String, positions: Vec<Range<usize>>| {
        if old != new {
            changes.push(Change {
                name,
                old,
                new,
                positions,
            });
        }
    };
    add(
        format!("curve controller {slot} data source"),
        profile.describe_source(now.source),
        profile.describe_source(write.sensor_source),
        vec![span(offsets.source, 2)],
    );
    add(
        format!("curve controller {slot} start temperature"),
        temperature_text(i64::from(now.start_hundredths)),
        temperature_text(0),
        vec![span(offsets.start, 2)],
    );
    add(
        format!("curve controller {slot} points"),
        points_text(&now.temperatures_hundredths, &now.outputs_hundredths),
        points_text(&write.temperatures, &write.outputs),
        vec![
            span(
                offsets.temperatures,
                write.temperatures.len().saturating_mul(2),
            ),
            span(offsets.outputs, write.outputs.len().saturating_mul(2)),
        ],
    );
    Ok(())
}

/// The curve the device holds for `fan`, in the terms `build_plan` takes:
/// the fan's minimum, mode and curve controller, and that controller's
/// sensor and points, each output mapped back onto the fan's min to max
/// range. A fan on no curve controller gets the first free one. Planning it
/// again on a configuration this tool wrote changes nothing. It is not
/// validated: a factory curve can fail [`FanCurve::validate`].
pub fn managed_curve(
    snapshot: &ConfigBytes,
    profile: &Profile,
    fan: usize,
) -> Result<FanCurve, PlanError> {
    let on_profile = |source| PlanError::Profile { source };
    let fan_now = profile.fan_settings(snapshot, fan).map_err(on_profile)?;
    let slot = match current_controller(snapshot, profile, fan)? {
        Some(slot) => slot,
        None => {
            free_controller(snapshot, profile, &[])?.ok_or(PlanError::NoFreeController { fan })?
        }
    };
    let curve_now = profile.curve_settings(snapshot, slot).map_err(on_profile)?;
    let sensor = match profile.sensor_of_source(curve_now.source) {
        Some(sensor) => sensor,
        None if curve_now.source == NO_SOURCE => DEFAULT_SENSOR,
        None => {
            return Err(PlanError::CurveSourceNotSensor {
                slot,
                source_name: profile.describe_source(curve_now.source),
            })
        }
    };
    let mode = if fan_now.mode == profile.pwm_mode() {
        Some(FanMode::Pwm)
    } else if fan_now.mode == profile.power_mode() {
        Some(FanMode::Power)
    } else {
        None
    };
    let min = i64::from(fan_now.min_hundredths);
    let max = i64::from(fan_now.max_hundredths);
    let points = curve_now
        .temperatures_hundredths
        .iter()
        .zip(&curve_now.outputs_hundredths)
        .map(|(temp, output)| Point {
            temp: hundredths_to_percent(i64::from(*temp)),
            percent: hundredths_to_percent(percent_for(i64::from(*output), min, max)),
        })
        .collect();
    Ok(FanCurve {
        fan,
        sensor,
        controller: Some(slot),
        mode,
        min_percent: hundredths_to_percent(min),
        points,
    })
}

fn byte_at(bytes: &[u8], offset: usize) -> Result<u8, PlanError> {
    bytes.get(offset).copied().ok_or(PlanError::Profile {
        source: ProfileError::OutOfRange { offset },
    })
}

fn put_byte(bytes: &mut [u8], offset: usize, value: u8) -> Result<(), PlanError> {
    let byte = bytes.get_mut(offset).ok_or(PlanError::Profile {
        source: ProfileError::OutOfRange { offset },
    })?;
    *byte = value;
    Ok(())
}

fn put(bytes: &mut [u8], offset: usize, value: u16) -> Result<(), PlanError> {
    let end = offset.checked_add(2).ok_or(PlanError::Profile {
        source: ProfileError::OutOfRange { offset },
    })?;
    match bytes.get_mut(offset..end) {
        Some([hi, lo]) => {
            let [a, b] = value.to_be_bytes();
            *hi = a;
            *lo = b;
            Ok(())
        }
        _ => Err(PlanError::Profile {
            source: ProfileError::OutOfRange { offset },
        }),
    }
}

/// The inverse of [`output_for`], rounded to the hundredth the plan works in.
fn percent_for(output: i64, min: i64, max: i64) -> i64 {
    // The floor output is `output_for`'s clamp of the fan's minimum.
    if output <= MIN_OUTPUT_HUNDREDTHS {
        return min;
    }
    let range = (max.saturating_sub(min)) as f64;
    let offset = (output as f64 / FULL_OUTPUT_HUNDREDTHS as f64 * range).round() as i64;
    min.saturating_add(offset)
}

/// The controller output (hundredths of a percent) that makes the fan run at
/// `percent` (hundredths): the fan's min to max range is spread over the
/// controller's 0 to 100 %. Never 0, which would let the fan switch off.
fn output_for(percent: i64, min: i64, max: i64) -> i64 {
    let range = (max.saturating_sub(min)) as f64;
    let output = ((percent.saturating_sub(min)) as f64 / range * FULL_OUTPUT_HUNDREDTHS as f64)
        .round() as i64;
    output.clamp(MIN_OUTPUT_HUNDREDTHS, FULL_OUTPUT_HUNDREDTHS)
}

fn to_hundredths(value: f64) -> i64 {
    (value * 100.0).round() as i64
}

fn hundredths_to_percent(value: i64) -> f64 {
    value as f64 / 100.0
}

fn clamp_u16(value: i64) -> u16 {
    u16::try_from(value.clamp(0, i64::from(u16::MAX))).unwrap_or(u16::MAX)
}

fn nth_u16(first: usize, index: usize) -> usize {
    first.saturating_add(index.saturating_mul(2))
}

fn span(start: usize, len: usize) -> Range<usize> {
    start..start.saturating_add(len)
}

fn on_off(value: bool) -> String {
    if value { "on" } else { "off" }.to_string()
}

fn percent_text(hundredths: i64) -> String {
    format!("{:.2} %", hundredths_to_percent(hundredths))
}

fn temperature_text(hundredths: i64) -> String {
    format!("{:.2} °C", hundredths as f64 / 100.0)
}

fn points_text(temperatures: &[u16], outputs: &[u16]) -> String {
    temperatures
        .iter()
        .zip(outputs)
        .map(|(t, o)| {
            format!(
                "{} -> {}",
                temperature_text(i64::from(*t)),
                percent_text(i64::from(*o))
            )
        })
        .collect::<Vec<_>>()
        .join(", ")
}
