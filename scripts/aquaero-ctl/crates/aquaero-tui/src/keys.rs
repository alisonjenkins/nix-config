//! Which key does what.

use ratatui::crossterm::event::{KeyCode, KeyEvent, KeyEventKind, KeyModifiers};

use crate::app::Action;

pub fn action(key: KeyEvent) -> Option<Action> {
    if key.kind != KeyEventKind::Press {
        return None;
    }
    if key.modifiers.contains(KeyModifiers::CONTROL) {
        return (key.code == KeyCode::Char('c')).then_some(Action::Quit);
    }
    Some(match key.code {
        KeyCode::Char('q') => Action::Quit,
        KeyCode::Up | KeyCode::Char('k') => Action::Up,
        KeyCode::Down | KeyCode::Char('j') => Action::Down,
        KeyCode::Left | KeyCode::Char('h') => Action::Left,
        KeyCode::Right | KeyCode::Char('l') | KeyCode::Tab => Action::Right,
        KeyCode::Char('+') | KeyCode::Char('=') => Action::Increase,
        KeyCode::Char('-') => Action::Decrease,
        KeyCode::Char(']') | KeyCode::PageUp => Action::IncreaseMore,
        KeyCode::Char('[') | KeyCode::PageDown => Action::DecreaseMore,
        KeyCode::Enter | KeyCode::Char('e') => Action::Edit,
        KeyCode::Char('p') => Action::Review,
        KeyCode::Char('y') => Action::Confirm,
        KeyCode::Esc => Action::Back,
        KeyCode::Char('r') => Action::Reload,
        KeyCode::Char('c') => Action::Controller,
        KeyCode::Char('m') => Action::Mode,
        _ => return None,
    })
}

/// The keys each screen offers, for the help line.
pub const OVERVIEW_HELP: &str = "↑↓ fan  enter edit  r reload  q quit";
pub const EDIT_HELP: &str =
    "↑↓ row  ←→ column  +/- step  [/] ten steps  c controller  m mode  p review  esc back  q quit";
pub const REVIEW_HELP: &str = "y write this change  esc back to editing  q quit";
pub const PICKER_HELP: &str = "↑↓ device  enter open  q quit";
