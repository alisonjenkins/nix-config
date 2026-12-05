//! Merge train. The decisions live in pure modules; everything that
//! touches git or GitHub sits behind [`host::Host`].

pub mod candidates;
pub mod checks;
pub mod config;
pub mod eligibility;
pub mod format;
pub mod host;
pub mod sys;
pub mod train;
