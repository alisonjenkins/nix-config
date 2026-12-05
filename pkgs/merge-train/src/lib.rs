//! Merge train core. Pure decisions only: no process, network or clock
//! access lives here, so every rule is a unit test away.

pub mod candidates;
pub mod checks;
pub mod eligibility;
pub mod format;
