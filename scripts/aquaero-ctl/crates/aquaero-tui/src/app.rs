//! What the interface shows and how each key changes it. Nothing here
//! touches the terminal; the device is reached only through [`Backend`].

use aquaero::curve::SUPPORTED_FAN;
use aquaero::identity::data_version;
use aquaero::plan::{build_plan, managed_curve, Plan};
use aquaero::profile::Profile;
use aquaero::show::{show, Shown, ShownCurve, ShownFan};
use aquaero::snapshot::ConfigBytes;
use aquaero::workflow::Outcome;

use aquaero::editor::backend::{Backend, BackendError};
use aquaero::editor::draft::{Column, Draft, BIG_STEPS};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    Up,
    Down,
    Left,
    Right,
    Increase,
    Decrease,
    IncreaseMore,
    DecreaseMore,
    Edit,
    Review,
    Confirm,
    Back,
    Reload,
    Quit,
}

/// A confirm must cover every byte the write changes, so a plan that would
/// also change bytes outside its listed changes is never written from here.
const UNLISTED_BYTES: &str =
    "this write would also change bytes not shown in the review; nothing was written. Compare with aquaero-ctl diff";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Screen {
    Overview,
    Edit,
    /// The plan the owner is looking at, before any write.
    Review(Plan),
    /// Confirmed: the write runs on the next [`App::tick`], after one redraw
    /// shows that it is under way.
    Writing(Plan),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Status {
    Info(String),
    Error(String),
}

#[derive(Debug)]
pub struct App {
    label: String,
    profile: Profile,
    config: ConfigBytes,
    shown: Shown,
    selected: usize,
    /// The curve being edited for the one fan this version writes, or why
    /// the device's curve could not be read.
    draft: Result<Draft, String>,
    row: usize,
    column: Column,
    screen: Screen,
    status: Option<Status>,
    quit: bool,
}

impl App {
    pub fn load(backend: &mut dyn Backend) -> Result<Self, BackendError> {
        let config = backend.read()?;
        let (profile, shown, draft) = decode(&config)?;
        let selected = shown
            .fans
            .iter()
            .position(|fan| fan.fan == SUPPORTED_FAN)
            .unwrap_or(0);
        Ok(Self {
            label: backend.label(),
            profile,
            config,
            shown,
            selected,
            draft,
            row: 0,
            column: Column::Temperature,
            screen: Screen::Overview,
            status: None,
            quit: false,
        })
    }

    pub fn label(&self) -> &str {
        &self.label
    }

    pub fn shown(&self) -> &Shown {
        &self.shown
    }

    pub fn selected(&self) -> usize {
        self.selected
    }

    pub fn selected_fan(&self) -> Option<&ShownFan> {
        self.shown.fans.get(self.selected)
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

    pub fn draft(&self) -> Result<&Draft, &str> {
        self.draft.as_ref().map_err(String::as_str)
    }

    pub fn cursor(&self) -> (usize, Column) {
        (self.row, self.column)
    }

    pub fn screen(&self) -> &Screen {
        &self.screen
    }

    pub fn status(&self) -> Option<&Status> {
        self.status.as_ref()
    }

    pub fn should_quit(&self) -> bool {
        self.quit
    }

    /// True while work is waiting for [`App::tick`].
    pub fn busy(&self) -> bool {
        matches!(self.screen, Screen::Writing(_))
    }

    /// Why the draft cannot be planned on the configuration last read, if it
    /// cannot. Works on the copy in memory; reads nothing from the device.
    pub fn draft_problem(&self) -> Option<String> {
        let draft = self.draft.as_ref().ok()?;
        build_plan(&self.config, &draft.to_curve(), &self.profile)
            .err()
            .map(|error| BackendError::from_error(&error).0)
    }

    pub fn update(&mut self, action: Action, backend: &mut dyn Backend) {
        if action == Action::Quit {
            self.quit = true;
            return;
        }
        match self.screen.clone() {
            Screen::Overview => self.on_overview(action, backend),
            Screen::Edit => self.on_edit(action, backend),
            Screen::Review(plan) => self.on_review(action, plan),
            Screen::Writing(_) => {}
        }
    }

    /// Runs a confirmed write. The plan is made again first, and nothing is
    /// written if it no longer matches the one the owner confirmed.
    pub fn tick(&mut self, backend: &mut dyn Backend) {
        let Screen::Writing(confirmed) = self.screen.clone() else {
            return;
        };
        let Ok(curve) = self.draft.as_ref().map(Draft::to_curve) else {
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
        if let Err(error) = self.reload(backend) {
            self.status = Some(Status::Error(format!(
                "{}; then reading the device again failed: {error}",
                status_text(self.status.as_ref())
            )));
        }
    }

    fn on_overview(&mut self, action: Action, backend: &mut dyn Backend) {
        match action {
            Action::Up => self.selected = self.selected.saturating_sub(1),
            Action::Down => {
                let last = self.shown.fans.len().saturating_sub(1);
                self.selected = self.selected.saturating_add(1).min(last);
            }
            Action::Edit => {
                let fan = self.selected_fan().map(|fan| fan.fan);
                if fan != Some(SUPPORTED_FAN) {
                    self.status = Some(Status::Error(format!(
                        "only fan {SUPPORTED_FAN} can be edited in this version"
                    )));
                    return;
                }
                match &self.draft {
                    Ok(_) => {
                        self.screen = Screen::Edit;
                        self.status = None;
                    }
                    Err(reason) => {
                        self.status = Some(Status::Error(format!(
                            "fan {SUPPORTED_FAN}'s curve cannot be edited: {reason}"
                        )));
                    }
                }
            }
            Action::Reload => match self.reload(backend) {
                Ok(()) => self.status = Some(Status::Info("read the device again".to_string())),
                Err(error) => self.status = Some(Status::Error(format!("reading failed: {error}"))),
            },
            _ => {}
        }
    }

    fn on_edit(&mut self, action: Action, backend: &mut dyn Backend) {
        let Ok(draft) = self.draft.as_mut() else {
            self.screen = Screen::Overview;
            return;
        };
        let row = draft.row(self.row);
        match action {
            Action::Up => self.row = self.row.saturating_sub(1),
            Action::Down => {
                let last = draft.rows().saturating_sub(1);
                self.row = self.row.saturating_add(1).min(last);
            }
            Action::Left | Action::Right => {
                self.column = match self.column {
                    Column::Temperature => Column::Percent,
                    Column::Percent => Column::Temperature,
                };
            }
            Action::Increase => draft.adjust(row, self.column, 1),
            Action::Decrease => draft.adjust(row, self.column, -1),
            Action::IncreaseMore => draft.adjust(row, self.column, BIG_STEPS),
            Action::DecreaseMore => draft.adjust(row, self.column, BIG_STEPS.saturating_neg()),
            Action::Review => {
                let curve = draft.to_curve();
                match backend.plan(&curve) {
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
            Action::Back => self.screen = Screen::Overview,
            _ => {}
        }
    }

    fn on_review(&mut self, action: Action, plan: Plan) {
        match action {
            Action::Confirm if !plan.untouched_equal => {
                self.status = Some(Status::Error(UNLISTED_BYTES.to_string()));
                self.screen = Screen::Review(plan);
            }
            Action::Confirm => {
                self.screen = Screen::Writing(plan);
                self.status = Some(Status::Info("writing…".to_string()));
            }
            Action::Back => {
                self.screen = Screen::Edit;
                self.status = None;
            }
            _ => {}
        }
    }

    /// Reads the device again. The draft starts over from what it holds.
    fn reload(&mut self, backend: &mut dyn Backend) -> Result<(), BackendError> {
        let config = backend.read()?;
        let (profile, shown, draft) = decode(&config)?;
        self.profile = profile;
        self.shown = shown;
        self.config = config;
        self.draft = draft;
        self.selected = self.selected.min(self.shown.fans.len().saturating_sub(1));
        self.row = 0;
        Ok(())
    }
}

type Decoded = (Profile, Shown, Result<Draft, String>);

fn decode(config: &ConfigBytes) -> Result<Decoded, BackendError> {
    let profile = Profile::for_data_version(data_version(config))
        .map_err(|error| BackendError::from_error(&error))?;
    let shown = show(config).map_err(|error| BackendError::from_error(&error))?;
    let draft = managed_curve(config, &profile, SUPPORTED_FAN)
        .map(|curve| Draft::from_curve(&curve))
        .map_err(|error| BackendError::from_error(&error).0);
    Ok((profile, shown, draft))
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
