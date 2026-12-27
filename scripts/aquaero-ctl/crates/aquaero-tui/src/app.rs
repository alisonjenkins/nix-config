//! How each key changes the editing session, plus the editor's cursor.
//! Nothing here touches the terminal; the device is reached only through
//! [`Backend`], and the checks before a write live in the lib's [`Session`].

use aquaero::editor::backend::{Backend, BackendError};
use aquaero::editor::draft::{Column, Draft, BIG_STEPS};
use aquaero::editor::session::Session;
pub use aquaero::editor::session::{Screen, Status};
use aquaero::show::{Shown, ShownCurve, ShownFan};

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
    Controller,
    Mode,
    Quit,
}

#[derive(Debug)]
pub struct App {
    session: Session,
    row: usize,
    column: Column,
    quit: bool,
}

impl App {
    pub fn load(backend: &mut dyn Backend) -> Result<Self, BackendError> {
        Ok(Self {
            session: Session::load(backend)?,
            row: 0,
            column: Column::Temperature,
            quit: false,
        })
    }

    pub fn label(&self) -> &str {
        self.session.label()
    }

    pub fn shown(&self) -> &Shown {
        self.session.shown()
    }

    pub fn selected(&self) -> usize {
        self.session.selected()
    }

    pub fn selected_fan(&self) -> Option<&ShownFan> {
        self.session.selected_fan()
    }

    /// The curve controller that drives `fan`, if one does.
    pub fn curve_for(&self, fan: usize) -> Option<&ShownCurve> {
        self.session.curve_for(fan)
    }

    pub fn draft(&self) -> Result<&Draft, &str> {
        self.session.draft()
    }

    pub fn cursor(&self) -> (usize, Column) {
        (self.row, self.column)
    }

    pub fn screen(&self) -> &Screen {
        self.session.screen()
    }

    pub fn status(&self) -> Option<&Status> {
        self.session.status()
    }

    pub fn should_quit(&self) -> bool {
        self.quit
    }

    /// True while work is waiting for [`App::tick`].
    pub fn busy(&self) -> bool {
        self.session.busy()
    }

    /// Why the draft cannot be planned on the configuration last read.
    pub fn draft_problem(&self) -> Option<String> {
        self.session.draft_problem()
    }

    /// Which other fans the draft would move too.
    pub fn draft_sharing(&self) -> Option<String> {
        self.session.draft_sharing()
    }

    pub fn update(&mut self, action: Action, backend: &mut dyn Backend) {
        if action == Action::Quit {
            self.quit = true;
            return;
        }
        match self.session.screen() {
            Screen::Overview => self.on_overview(action, backend),
            Screen::Edit => self.on_edit(action, backend),
            Screen::Review(_) => match action {
                Action::Confirm => self.session.confirm(),
                Action::Back => self.session.back(),
                _ => {}
            },
            Screen::Writing(_) => {}
        }
    }

    /// Runs a confirmed write, if one is waiting.
    pub fn tick(&mut self, backend: &mut dyn Backend) {
        if !self.session.busy() {
            return;
        }
        self.session.tick(backend);
        if *self.session.screen() == Screen::Overview {
            self.row = 0;
        }
    }

    fn on_overview(&mut self, action: Action, backend: &mut dyn Backend) {
        let selected = self.session.selected();
        match action {
            Action::Up => self.session.select(selected.saturating_sub(1)),
            Action::Down => self.session.select(selected.saturating_add(1)),
            Action::Edit => self.session.edit(),
            Action::Reload => {
                self.session.reload(backend);
                self.row = 0;
            }
            _ => {}
        }
    }

    fn on_edit(&mut self, action: Action, backend: &mut dyn Backend) {
        match action {
            Action::Controller => return self.session.next_controller(),
            Action::Mode => return self.session.toggle_mode(),
            _ => {}
        }
        let column = self.column;
        let Some(draft) = self.session.draft_mut() else {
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
                self.column = match column {
                    Column::Temperature => Column::Percent,
                    Column::Percent => Column::Temperature,
                };
            }
            Action::Increase => draft.adjust(row, column, 1),
            Action::Decrease => draft.adjust(row, column, -1),
            Action::IncreaseMore => draft.adjust(row, column, BIG_STEPS),
            Action::DecreaseMore => draft.adjust(row, column, BIG_STEPS.saturating_neg()),
            Action::Review => self.session.review(backend),
            Action::Back => self.session.back(),
            _ => {}
        }
    }
}
