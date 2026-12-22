//! Read and set the stored configuration of an Aquacomputer aquaero fan controller.

pub mod access;
pub mod apply;
pub mod curve;
pub mod desired;
pub mod diff;
pub mod dump;
pub mod editor;
pub mod error;
#[cfg(feature = "fake")]
pub mod fake;
pub mod hid;
pub mod hidraw;
pub mod identity;
pub mod live;
pub mod live_feed;
pub mod lock;
pub mod plan;
pub mod profile;
pub mod select;
pub mod show;
pub mod snapshot;
pub mod timestamp;
pub mod workflow;
