//! What the window holds between frames: the devices to choose from, the
//! one open, and its editing session. Nothing here draws; the checks before
//! a write are the lib's [`Session`]'s, the same ones the TUI uses.

use aquaero::editor::backend::Backend;
use aquaero::editor::session::Session;

/// Opens the device with this serial, or the only one when `None`. Opening
/// reads nothing; [`Session::load`] does the first read.
pub type Opener = Box<dyn FnMut(Option<&str>) -> Box<dyn Backend>>;

struct Opened {
    backend: Box<dyn Backend>,
    session: Session,
}

pub struct Model {
    devices: Vec<String>,
    opener: Opener,
    opened: Option<Opened>,
    error: Option<String>,
    /// A confirmed write has been drawn as under way once, so the next
    /// frame may run it.
    writing_drawn: bool,
}

impl Model {
    /// Lists each device once. With one device or none to choose between,
    /// opens it straight away, as the TUI does.
    pub fn new(mut devices: Vec<String>, opener: Opener) -> Self {
        devices.sort();
        devices.dedup();
        let mut model = Self {
            devices,
            opener,
            opened: None,
            error: None,
            writing_drawn: false,
        };
        if model.devices.len() <= 1 {
            model.open(None);
        }
        model
    }

    /// The devices to choose between; empty when there is no choice.
    pub fn devices(&self) -> &[String] {
        if self.devices.len() > 1 {
            &self.devices
        } else {
            &[]
        }
    }

    /// Opens a device and reads it. A failed read is kept to show, and
    /// leaves no device open.
    pub fn open(&mut self, serial: Option<&str>) {
        let mut backend = (self.opener)(serial);
        match Session::load(backend.as_mut()) {
            Ok(session) => {
                self.opened = Some(Opened { backend, session });
                self.error = None;
            }
            Err(error) => {
                self.opened = None;
                self.error = Some(format!("cannot read the aquaero: {error}"));
            }
        }
        self.writing_drawn = false;
    }

    /// Back to the device list. Never while a write is waiting.
    pub fn close(&mut self) {
        if !self.busy() {
            self.opened = None;
            self.error = None;
        }
    }

    pub fn session(&self) -> Option<&Session> {
        self.opened.as_ref().map(|opened| &opened.session)
    }

    /// Why no device is open, when opening one failed.
    pub fn error(&self) -> Option<&str> {
        self.error.as_deref()
    }

    pub fn busy(&self) -> bool {
        self.session().is_some_and(Session::busy)
    }

    /// Runs one step of the open session with its device. Does nothing when
    /// no device is open.
    pub fn act(&mut self, step: impl FnOnce(&mut Session, &mut dyn Backend)) {
        if let Some(opened) = self.opened.as_mut() {
            step(&mut opened.session, opened.backend.as_mut());
        }
    }

    /// Called once at the start of each frame. A confirmed write runs only on
    /// the frame after one that showed it under way. Returns true when another
    /// frame is needed soon.
    pub fn frame(&mut self) -> bool {
        if !self.busy() {
            self.writing_drawn = false;
            return false;
        }
        if self.writing_drawn {
            self.writing_drawn = false;
            self.act(|session, backend| session.tick(backend));
            return false;
        }
        self.writing_drawn = true;
        true
    }
}
