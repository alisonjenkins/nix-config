//! One editing session on one device: what it holds, the curve being edited,
//! and the steps from a draft to a confirmed write. A front end calls these
//! methods from its own input; the safety checks before a write live here so
//! every front end gets the same ones.

use crate::curve::FanMode;
use crate::error::PlanError;
use crate::identity::data_version;
use crate::plan::{managed_curve, plan_fans, Plan, Shared, Sharing};
use crate::profile::Profile;
use crate::show::{show, Shown, ShownCurve, ShownFan};
use crate::snapshot::ConfigBytes;
use crate::workflow::Outcome;

use super::backend::{Backend, BackendError};
use super::draft::Draft;

/// A confirm must cover every byte the write changes, so a plan that would
/// also change bytes outside its listed changes is never written from here.
pub const UNLISTED_BYTES: &str =
    "this write would also change bytes not shown in the review; nothing was written. Compare with aquaero-ctl diff";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Screen {
    Overview,
    Edit,
    /// The plan the owner is looking at, before any write.
    Review(Plan),
    /// Confirmed: the write runs on the next [`Session::tick`], after one
    /// redraw shows that it is under way.
    Writing(Plan),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Status {
    Info(String),
    Error(String),
}

#[derive(Debug)]
pub struct Session {
    label: String,
    profile: Profile,
    config: ConfigBytes,
    shown: Shown,
    selected: usize,
    /// One draft per fan in [`Shown::fans`], in the same order, or why that
    /// fan's curve could not be read.
    drafts: Vec<Result<Draft, String>>,
    screen: Screen,
    status: Option<Status>,
}

impl Session {
    pub fn load(backend: &mut dyn Backend) -> Result<Self, BackendError> {
        let config = backend.read()?;
        let (profile, shown, drafts) = decode(&config)?;
        let selected = shown
            .fans
            .iter()
            .position(|fan| on_curve(&profile, &config, fan.fan))
            .unwrap_or(0);
        Ok(Self {
            label: backend.label(),
            profile,
            config,
            shown,
            selected,
            drafts,
            screen: Screen::Overview,
            status: None,
        })
    }

    pub fn label(&self) -> &str {
        &self.label
    }

    pub fn shown(&self) -> &Shown {
        &self.shown
    }

    /// The index into [`Shown::fans`] of the selected fan.
    pub fn selected(&self) -> usize {
        self.selected
    }

    pub fn selected_fan(&self) -> Option<&ShownFan> {
        self.shown.fans.get(self.selected)
    }

    /// Selects a fan by its index into [`Shown::fans`], on the overview only.
    pub fn select(&mut self, index: usize) {
        if self.screen == Screen::Overview && index < self.shown.fans.len() {
            self.selected = index;
        }
    }

    /// The curve controller that drives `fan`, if one does.
    pub fn curve_for(&self, fan: usize) -> Option<&ShownCurve> {
        let source = self.profile.fan_settings(&self.config, fan).ok()?.source;
        self.shown.curves.iter().find(|curve| {
            self.profile
                .curve_source(curve.slot)
                .is_ok_and(|slot_source| slot_source == source)
        })
    }

    /// The selected fan's draft.
    pub fn draft(&self) -> Result<&Draft, &str> {
        match self.drafts.get(self.selected) {
            Some(draft) => draft.as_ref().map_err(String::as_str),
            None => Err("no fan is selected"),
        }
    }

    /// The selected fan's draft to change, only while the editor is open.
    pub fn draft_mut(&mut self) -> Option<&mut Draft> {
        match self.screen {
            Screen::Edit => self.drafts.get_mut(self.selected)?.as_mut().ok(),
            _ => None,
        }
    }

    /// How many curve controllers the device has, numbered from 1.
    pub fn controllers(&self) -> usize {
        self.profile.curve_slots()
    }

    /// True when `fan` can send a PWM signal.
    pub fn can_pwm(&self, fan: usize) -> bool {
        self.profile.supports_pwm(fan)
    }

    /// Switches the draft to the next curve controller, from the last back to
    /// the first, only while the editor is open.
    pub fn next_controller(&mut self) {
        let count = self.controllers();
        if let Some(draft) = self.draft_mut() {
            let next = draft
                .controller
                .and_then(|slot| slot.checked_rem(count))
                .map_or(1, |slot| slot.saturating_add(1));
            draft.controller = Some(next);
        }
    }

    /// Switches the draft between PWM and power control, only while the
    /// editor is open and only on a fan that can send PWM.
    pub fn toggle_mode(&mut self) {
        let Some(fan) = self.draft().ok().map(|draft| draft.fan) else {
            return;
        };
        if !self.can_pwm(fan) {
            self.status = Some(Status::Error(format!(
                "fan {fan} cannot send a PWM signal; it stays power controlled"
            )));
            return;
        }
        if let Some(draft) = self.draft_mut() {
            draft.mode = Some(match draft.mode {
                Some(FanMode::Pwm) => FanMode::Power,
                Some(FanMode::Power) | None => FanMode::Pwm,
            });
        }
    }

    /// The other fans whose speed the draft would change, because they follow
    /// the curve controller it rewrites. Works on the copy in memory.
    pub fn draft_sharing(&self) -> Option<String> {
        self.plan_draft()?
            .ok()
            .and_then(|plan| sharing_text(&plan.shared))
    }

    pub fn screen(&self) -> &Screen {
        &self.screen
    }

    pub fn status(&self) -> Option<&Status> {
        self.status.as_ref()
    }

    /// True while work is waiting for [`Session::tick`].
    pub fn busy(&self) -> bool {
        matches!(self.screen, Screen::Writing(_))
    }

    /// Why the draft cannot be planned on the configuration last read, if it
    /// cannot. Works on the copy in memory; reads nothing from the device.
    pub fn draft_problem(&self) -> Option<String> {
        self.plan_draft()?
            .err()
            .map(|error| BackendError::from_error(&error).0)
    }

    fn plan_draft(&self) -> Option<Result<Plan, PlanError>> {
        let curve = self.draft().ok()?.to_curve();
        Some(plan_fans(
            &self.config,
            &[curve],
            &self.profile,
            Sharing::Allow,
        ))
    }

    /// Opens the editor on the selected fan.
    pub fn edit(&mut self) {
        if self.screen != Screen::Overview {
            return;
        }
        let Some(fan) = self.selected_fan().map(|fan| fan.fan) else {
            return;
        };
        match self.draft() {
            Ok(_) => {
                self.screen = Screen::Edit;
                self.status = None;
            }
            Err(reason) => {
                self.status = Some(Status::Error(format!(
                    "fan {fan}'s curve cannot be edited: {reason}"
                )));
            }
        }
    }

    /// Plans the draft against the device and shows the plan. Writes nothing.
    pub fn review(&mut self, backend: &mut dyn Backend) {
        if self.screen != Screen::Edit {
            return;
        }
        let Ok(draft) = self.draft() else {
            self.screen = Screen::Overview;
            return;
        };
        match backend.plan(&draft.to_curve()) {
            Ok(plan) if plan.already_applied => {
                self.status = Some(Status::Info(
                    "the device already holds this curve; nothing to write".to_string(),
                ));
            }
            Ok(plan) => {
                self.screen = Screen::Review(plan);
                self.status = None;
            }
            Err(error) => {
                self.status = Some(Status::Error(format!("cannot plan: {error}")));
            }
        }
    }

    /// Confirms the plan under review. Counts only on the review screen, and
    /// never for a plan whose review would not show every byte it changes.
    pub fn confirm(&mut self) {
        let Screen::Review(plan) = &self.screen else {
            return;
        };
        if !plan.untouched_equal {
            self.status = Some(Status::Error(UNLISTED_BYTES.to_string()));
            return;
        }
        self.screen = Screen::Writing(plan.clone());
        self.status = Some(Status::Info("writing…".to_string()));
    }

    /// One step back: review to editor, editor to overview.
    pub fn back(&mut self) {
        match self.screen {
            Screen::Review(_) => {
                self.screen = Screen::Edit;
                self.status = None;
            }
            Screen::Edit => self.screen = Screen::Overview,
            Screen::Overview | Screen::Writing(_) => {}
        }
    }

    /// Reads the device again, from the overview. The draft starts over from
    /// what it holds.
    pub fn reload(&mut self, backend: &mut dyn Backend) {
        if self.screen != Screen::Overview {
            return;
        }
        self.status = Some(match self.read_again(backend) {
            Ok(()) => Status::Info("read the device again".to_string()),
            Err(error) => Status::Error(format!("reading failed: {error}")),
        });
    }

    /// Runs a confirmed write. It plans again first and writes only if the
    /// device would get the same change the owner confirmed.
    pub fn tick(&mut self, backend: &mut dyn Backend) {
        let Screen::Writing(confirmed) = self.screen.clone() else {
            return;
        };
        let Ok(curve) = self.draft().map(Draft::to_curve) else {
            self.screen = Screen::Overview;
            return;
        };
        match backend.plan(&curve) {
            Ok(fresh) if !fresh.untouched_equal => {
                self.screen = Screen::Review(fresh);
                self.status = Some(Status::Error(UNLISTED_BYTES.to_string()));
                return;
            }
            Ok(fresh) if same_change(&fresh, &confirmed) => {}
            Ok(fresh) => {
                self.screen = Screen::Review(fresh);
                self.status = Some(Status::Error(
                    "the device changed since this review; nothing was written. Check the plan again"
                        .to_string(),
                ));
                return;
            }
            Err(error) => {
                self.screen = Screen::Review(confirmed);
                self.status = Some(Status::Error(format!("nothing was written: {error}")));
                return;
            }
        }
        self.status = Some(match backend.write(&curve) {
            Ok(Outcome::Applied { backup, .. }) => Status::Info(format!(
                "written, saved and read back; the previous configuration is backed up at {}",
                backup.bin.display()
            )),
            Ok(Outcome::AlreadyApplied { .. }) => {
                Status::Info("the device already holds this curve; nothing written".to_string())
            }
            Ok(Outcome::Drift { .. }) => {
                Status::Error("the write ran in check mode; nothing written".to_string())
            }
            Err(error) => Status::Error(format!("write failed: {error}")),
        });
        self.screen = Screen::Overview;
        if let Err(error) = self.read_again(backend) {
            self.status = Some(Status::Error(format!(
                "{}; then reading the device again failed: {error}",
                status_text(self.status.as_ref())
            )));
        }
    }

    fn read_again(&mut self, backend: &mut dyn Backend) -> Result<(), BackendError> {
        let config = backend.read()?;
        let (profile, shown, drafts) = decode(&config)?;
        self.profile = profile;
        self.shown = shown;
        self.config = config;
        self.drafts = drafts;
        self.selected = self.selected.min(self.shown.fans.len().saturating_sub(1));
        Ok(())
    }
}

type Decoded = (Profile, Shown, Vec<Result<Draft, String>>);

fn decode(config: &ConfigBytes) -> Result<Decoded, BackendError> {
    let profile = Profile::for_data_version(data_version(config))
        .map_err(|error| BackendError::from_error(&error))?;
    let shown = show(config).map_err(|error| BackendError::from_error(&error))?;
    let drafts = shown
        .fans
        .iter()
        .map(|fan| {
            managed_curve(config, &profile, fan.fan)
                .map(|curve| Draft::from_curve(&curve))
                .map_err(|error| BackendError::from_error(&error).0)
        })
        .collect();
    Ok((profile, shown, drafts))
}

/// The same bytes end up on the device, and each was the same before: a
/// change to a field the plan rewrites shows only in its old value.
fn same_change(fresh: &Plan, confirmed: &Plan) -> bool {
    fresh.intended == confirmed.intended && fresh.changes == confirmed.changes
}

fn status_text(status: Option<&Status>) -> &str {
    match status {
        Some(Status::Info(text) | Status::Error(text)) => text,
        None => "",
    }
}

/// True when `fan` follows one of the curve controllers now.
fn on_curve(profile: &Profile, config: &ConfigBytes, fan: usize) -> bool {
    profile
        .fan_settings(config, fan)
        .is_ok_and(|settings| profile.curve_of_source(settings.source).is_some())
}

/// What the owner is told before a write that moves other fans too.
pub fn sharing_text(shared: &[Shared]) -> Option<String> {
    let lines: Vec<String> = shared
        .iter()
        .map(|share| {
            let fans: Vec<String> = share.fans.iter().map(|fan| format!("fan {fan}")).collect();
            let verb = if share.fans.len() == 1 {
                "follows"
            } else {
                "follow"
            };
            format!(
                "{} also {verb} curve controller {}, so this changes {} speed too",
                fans.join(", "),
                share.slot,
                if share.fans.len() == 1 {
                    "its"
                } else {
                    "their"
                }
            )
        })
        .collect();
    (!lines.is_empty()).then(|| lines.join("; "))
}
