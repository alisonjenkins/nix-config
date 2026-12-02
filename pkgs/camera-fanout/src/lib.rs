//! Decode the webcam once and fan frames out to v4l2loopback devices.
pub mod config;
pub mod decode;
pub mod fanout;
pub mod pack;
pub mod run;
pub mod scale;
pub mod stats;
pub mod supervisor;
pub mod v4l2;
