//! The aquaero's graphical interface. The state is in [`model`], kept apart
//! from drawing so it can be tested against a fake device.

pub mod model;
pub mod view;

pub use view::GuiApp;
