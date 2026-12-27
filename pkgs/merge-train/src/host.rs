//! Everything the train does to the outside world, behind one trait, so
//! the train loop can run against a fake and the real thing differs only
//! in how each call is made.

use crate::candidates::PullRequest;
use crate::checks::CheckRun;
use crate::eligibility::Gate;

#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
#[error("{0}")]
pub struct HostError(pub String);

pub type HostResult<T> = Result<T, HostError>;

/// What merging one PR onto the default branch, with no other PR in the
/// way, would do.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TrialMerge {
    Clean,
    /// The files that clash; empty when git could not name them.
    Conflict(Vec<String>),
}

pub trait Host {
    // diagnostics and time
    /// One line on stdout, stamped with the time.
    fn log(&mut self, message: &str);
    /// One line on stderr.
    fn log_err(&mut self, message: &str);
    /// Seconds on a monotonic clock.
    fn now_secs(&self) -> u64;
    fn sleep(&mut self, secs: u64);

    // git
    fn git_fetch(&mut self, prune: bool) -> HostResult<()>;
    /// `refs/remotes/<remote>/<branch>` as a full sha, if it exists.
    fn remote_tracking(&mut self, branch: &str) -> HostResult<Option<String>>;
    /// The branch's sha on the remote itself (`git ls-remote`).
    fn ls_remote(&mut self, branch: &str) -> HostResult<Option<String>>;
    fn checkout_detached_remote(&mut self, branch: &str) -> HostResult<()>;
    fn head_sha(&mut self) -> HostResult<String>;
    fn short_sha(&mut self, sha: &str) -> HostResult<String>;
    /// Merge `head` into the checked-out train with a merge commit.
    /// `Ok(Err(text))` is a merge git did not finish, with what it said; the
    /// merge has been aborted. Usually a conflict, but a merge commit that
    /// could not be signed ends here too.
    fn merge_pr(&mut self, head: &str, message: &str) -> HostResult<Result<(), String>>;
    /// Whether `sha` is already contained in `refs/remotes/<remote>/<base>`.
    fn is_on_base(&mut self, sha: &str) -> HostResult<bool>;
    /// Merge `head` onto the remote base alone, touching no checkout.
    fn try_merge_onto_base(&mut self, head: &str) -> HostResult<TrialMerge>;
    fn push_train(&mut self, branch: &str) -> HostResult<()>;
    /// Fast-forward the base branch. `Ok(Err(text))` is a refused push.
    fn push_land(&mut self, sha: &str, branch: &str) -> HostResult<Result<(), String>>;
    /// Delete a remote branch. With `expected`, only while it still points
    /// there, so a push made after the train read it is never lost.
    fn delete_remote_branch(&mut self, branch: &str, expected: Option<&str>) -> HostResult<()>;

    // who may board, and what the commits look like
    fn gate(&mut self, number: u64, head: &str) -> HostResult<Gate>;
    fn has_fixups(&mut self, head: &str) -> HostResult<bool>;
    fn has_unsigned(&mut self, head: &str) -> HostResult<bool>;

    // forge
    fn list_ready_prs(&mut self, label: &str) -> HostResult<Vec<PullRequest>>;
    fn check_runs(&mut self, sha: &str) -> HostResult<Vec<CheckRun>>;
    fn pr_comment(&mut self, number: u64, body: &str) -> HostResult<()>;
    fn pr_comments(&mut self, number: u64) -> HostResult<Vec<String>>;
    fn add_label(&mut self, number: u64, label: &str) -> HostResult<()>;
    fn remove_label(&mut self, number: u64, label: &str) -> HostResult<()>;
    fn set_base(&mut self, number: u64, base: &str) -> HostResult<()>;
    fn find_open_pr_by_head(&mut self, branch: &str) -> HostResult<Option<u64>>;
    /// Opens the PR and returns its number.
    fn create_pr(&mut self, head: &str, title: &str, body: &str) -> HostResult<u64>;
    fn edit_pr(&mut self, number: u64, title: &str, body: &str) -> HostResult<()>;
    fn pr_url(&mut self, number: u64) -> HostResult<String>;
    fn open_prs_with_base(&mut self, branch: &str) -> HostResult<Vec<u64>>;
    fn failed_run_ids(&mut self, sha: &str) -> HostResult<Vec<u64>>;
    fn rerun_failed(&mut self, run_id: u64) -> HostResult<()>;
}
