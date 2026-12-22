//! Choosing one device when more than one is plugged in.

use crate::app::Action;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Picker {
    labels: Vec<String>,
    selected: usize,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Picked {
    Waiting,
    Device(String),
    Quit,
}

impl Picker {
    /// Each device once, however many hidraw nodes it has.
    pub fn new(mut labels: Vec<String>) -> Self {
        labels.sort();
        labels.dedup();
        Self {
            labels,
            selected: 0,
        }
    }

    pub fn labels(&self) -> &[String] {
        &self.labels
    }

    pub fn selected(&self) -> usize {
        self.selected
    }

    pub fn update(&mut self, action: Action) -> Picked {
        match action {
            Action::Up => self.selected = self.selected.saturating_sub(1),
            Action::Down => {
                let last = self.labels.len().saturating_sub(1);
                self.selected = self.selected.saturating_add(1).min(last);
            }
            Action::Edit => {
                if let Some(label) = self.labels.get(self.selected) {
                    return Picked::Device(label.clone());
                }
            }
            Action::Quit | Action::Back => return Picked::Quit,
            _ => {}
        }
        Picked::Waiting
    }
}

#[cfg(test)]
mod tests {
    #![allow(clippy::unwrap_used)]

    use super::*;

    #[test]
    fn each_device_is_listed_once_and_enter_picks_the_selected_one() {
        let mut picker = Picker::new(vec!["b".into(), "a".into(), "b".into()]);
        assert_eq!(picker.labels(), ["a", "b"]);

        assert_eq!(picker.update(Action::Down), Picked::Waiting);
        assert_eq!(picker.update(Action::Down), Picked::Waiting);
        assert_eq!(picker.update(Action::Edit), Picked::Device("b".into()));
        assert_eq!(picker.update(Action::Back), Picked::Quit);
    }
}
