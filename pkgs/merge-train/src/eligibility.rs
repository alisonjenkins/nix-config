//! Whether one candidate PR may board the train. Same order of checks as
//! `eligible` in `merge-train.sh`: the first failing rule decides, and a
//! later fact is never fetched once an earlier rule has failed (each fact
//! costs a GitHub call or a git walk).

use crate::checks::ChecksState;
use crate::host::HostError;

/// Result of the authorisation gate (`merge-train-gate.sh`). The text is
/// the gate's own explanation and goes into the log unchanged.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Gate {
    Authorised(String),
    Denied(String),
}

/// Where the facts come from. Each method is called at most once per PR,
/// and only when the rules before it passed.
pub trait FactSource {
    fn on_base(&mut self) -> Result<bool, HostError>;
    fn remote_head(&mut self) -> Result<Option<String>, HostError>;
    fn gate(&mut self) -> Result<Gate, HostError>;
    fn checks(&mut self) -> Result<ChecksState, HostError>;
    fn has_fixups(&mut self) -> Result<bool, HostError>;
    fn has_unsigned(&mut self) -> Result<bool, HostError>;
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SkipReason {
    /// Landed by an earlier pass of this run, before GitHub marked it
    /// merged (a branch kept for stacked PRs survives).
    AlreadyOnBase,
    /// The branch moved between listing the PR and fetching it.
    BranchMoved {
        remote_head: Option<String>,
    },
    NotAuthorised(String),
    ChecksNotOk(ChecksState),
    Fixups,
    Unsigned,
}

/// Skips that last until someone acts on the PR, so the PR is told why.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Notice {
    ChecksFailing,
    Fixups,
    Unsigned,
}

impl Notice {
    /// Key used in the comment marker and for de-duplication.
    pub fn key(self) -> &'static str {
        match self {
            Self::ChecksFailing => "checks-failing",
            Self::Fixups => "fixups",
            Self::Unsigned => "unsigned",
        }
    }

    /// What the PR is told, ending the sentence "skipping this PR at <sha>: ".
    pub fn message(self, remote: &str, base: &str) -> String {
        match self {
            Self::ChecksFailing => {
                "its checks are failing. Fix them, or rerun them if the failure was a flake."
                    .to_owned()
            }
            Self::Fixups => format!(
                "it contains fixup!, squash! or amend! commits. Fold them in with `git rebase -i --autosquash {remote}/{base}` and force-push."
            ),
            Self::Unsigned => format!(
                "it contains unsigned commits. Sign them with `git rebase --exec 'git commit --amend --no-edit -S' {remote}/{base}` and force-push."
            ),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Verdict {
    Eligible { gate_note: String },
    Skip(SkipReason),
}

impl SkipReason {
    pub fn notice(&self) -> Option<Notice> {
        match self {
            Self::ChecksNotOk(ChecksState::Failing) => Some(Notice::ChecksFailing),
            Self::Fixups => Some(Notice::Fixups),
            Self::Unsigned => Some(Notice::Unsigned),
            Self::AlreadyOnBase
            | Self::BranchMoved { .. }
            | Self::NotAuthorised(_)
            | Self::ChecksNotOk(_) => None,
        }
    }

    /// The log line the bash train writes for this skip. `branch_ref` is
    /// the remote-tracking name, such as `origin/feat-1`; `base` is the
    /// default branch.
    pub fn log_line(&self, number: u64, head: &str, branch_ref: &str, base: &str) -> String {
        match self {
            Self::AlreadyOnBase => format!("PR #{number}: {head} is already on {base}; skipping"),
            Self::BranchMoved { remote_head } => format!(
                "PR #{number}: {branch_ref} ({}) != headRefOid ({head}); skipping",
                remote_head.as_deref().unwrap_or("")
            ),
            Self::NotAuthorised(why) => format!("{why}; skipping"),
            Self::ChecksNotOk(state) => format!(
                "PR #{number}: checks state is '{}' on {head}; skipping",
                state.as_str()
            ),
            Self::Fixups => {
                format!("PR #{number}: contains fixup/squash/amend commits; skipping")
            }
            Self::Unsigned => format!("PR #{number}: contains unsigned commits; skipping"),
        }
    }
}

pub fn evaluate(
    head: &str,
    require_signed: bool,
    facts: &mut impl FactSource,
) -> Result<Verdict, HostError> {
    if facts.on_base()? {
        return Ok(Verdict::Skip(SkipReason::AlreadyOnBase));
    }
    let remote_head = facts.remote_head()?;
    if remote_head.as_deref() != Some(head) {
        return Ok(Verdict::Skip(SkipReason::BranchMoved { remote_head }));
    }
    let gate_note = match facts.gate()? {
        Gate::Authorised(note) => note,
        Gate::Denied(why) => return Ok(Verdict::Skip(SkipReason::NotAuthorised(why))),
    };
    let checks = facts.checks()?;
    if checks != ChecksState::Ok {
        return Ok(Verdict::Skip(SkipReason::ChecksNotOk(checks)));
    }
    if facts.has_fixups()? {
        return Ok(Verdict::Skip(SkipReason::Fixups));
    }
    if require_signed && facts.has_unsigned()? {
        return Ok(Verdict::Skip(SkipReason::Unsigned));
    }
    Ok(Verdict::Eligible { gate_note })
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;

    const HEAD: &str = "1111111111111111111111111111111111111111";

    /// Records which facts were asked for, in order.
    struct Facts {
        on_base: bool,
        remote_head: Option<String>,
        gate: Gate,
        checks: ChecksState,
        fixups: bool,
        unsigned: bool,
        asked: Vec<&'static str>,
    }

    fn good() -> Facts {
        Facts {
            on_base: false,
            remote_head: Some(HEAD.into()),
            gate: Gate::Authorised("PR #5: authorised".into()),
            checks: ChecksState::Ok,
            fixups: false,
            unsigned: false,
            asked: Vec::new(),
        }
    }

    impl FactSource for Facts {
        fn on_base(&mut self) -> Result<bool, HostError> {
            self.asked.push("on_base");
            Ok(self.on_base)
        }
        fn remote_head(&mut self) -> Result<Option<String>, HostError> {
            self.asked.push("remote_head");
            Ok(self.remote_head.clone())
        }
        fn gate(&mut self) -> Result<Gate, HostError> {
            self.asked.push("gate");
            Ok(self.gate.clone())
        }
        fn checks(&mut self) -> Result<ChecksState, HostError> {
            self.asked.push("checks");
            Ok(self.checks)
        }
        fn has_fixups(&mut self) -> Result<bool, HostError> {
            self.asked.push("fixups");
            Ok(self.fixups)
        }
        fn has_unsigned(&mut self) -> Result<bool, HostError> {
            self.asked.push("unsigned");
            Ok(self.unsigned)
        }
    }

    fn skip(facts: &mut Facts, require_signed: bool) -> SkipReason {
        match evaluate(HEAD, require_signed, facts).unwrap() {
            Verdict::Skip(reason) => reason,
            Verdict::Eligible { .. } => panic!("expected a skip"),
        }
    }

    #[test]
    fn a_clean_pr_is_eligible_and_carries_the_gate_note() {
        let mut f = good();
        assert_eq!(
            evaluate(HEAD, true, &mut f).unwrap(),
            Verdict::Eligible {
                gate_note: "PR #5: authorised".into()
            }
        );
        assert_eq!(
            f.asked,
            vec![
                "on_base",
                "remote_head",
                "gate",
                "checks",
                "fixups",
                "unsigned"
            ]
        );
    }

    #[test]
    fn a_pr_already_on_the_base_is_skipped_quietly_before_anything_else_is_asked() {
        let mut f = good();
        f.on_base = true;
        let reason = skip(&mut f, true);
        assert_eq!(reason, SkipReason::AlreadyOnBase);
        assert_eq!(reason.notice(), None);
        assert_eq!(
            reason.log_line(5, HEAD, "origin/b", "main"),
            format!("PR #5: {HEAD} is already on main; skipping")
        );
        assert_eq!(f.asked, vec!["on_base"]);
    }

    #[test]
    fn a_moved_branch_is_skipped_before_anything_else_is_asked() {
        let mut f = good();
        f.remote_head = Some("2".repeat(40));
        assert!(matches!(skip(&mut f, true), SkipReason::BranchMoved { .. }));
        assert_eq!(f.asked, vec!["on_base", "remote_head"]);
    }

    #[test]
    fn a_missing_remote_branch_is_skipped() {
        let mut f = good();
        f.remote_head = None;
        assert_eq!(
            skip(&mut f, true),
            SkipReason::BranchMoved { remote_head: None }
        );
    }

    #[test]
    fn a_denied_gate_is_skipped_with_its_reason_and_checks_are_not_fetched() {
        let mut f = good();
        f.gate = Gate::Denied("PR #5: not authorised: nobody approved".into());
        f.checks = ChecksState::Failing;
        let reason = skip(&mut f, true);
        assert_eq!(
            reason.log_line(5, HEAD, "origin/b", "main"),
            "PR #5: not authorised: nobody approved; skipping"
        );
        assert_eq!(f.asked, vec!["on_base", "remote_head", "gate"]);
    }

    #[test]
    fn every_checks_state_but_ok_is_skipped() {
        for state in [
            ChecksState::None,
            ChecksState::Pending,
            ChecksState::Failing,
        ] {
            let mut f = good();
            f.checks = state;
            assert_eq!(skip(&mut f, true), SkipReason::ChecksNotOk(state));
            assert_eq!(f.asked, vec!["on_base", "remote_head", "gate", "checks"]);
        }
    }

    #[test]
    fn fixups_are_skipped_before_signing_is_checked() {
        let mut f = good();
        f.fixups = true;
        f.unsigned = true;
        assert_eq!(skip(&mut f, true), SkipReason::Fixups);
        assert!(!f.asked.contains(&"unsigned"));
    }

    #[test]
    fn unsigned_commits_are_skipped_when_signing_is_required() {
        let mut f = good();
        f.unsigned = true;
        assert_eq!(skip(&mut f, true), SkipReason::Unsigned);
    }

    #[test]
    fn signing_is_not_looked_at_when_it_is_not_required() {
        let mut f = good();
        f.unsigned = true;
        assert!(matches!(
            evaluate(HEAD, false, &mut f).unwrap(),
            Verdict::Eligible { .. }
        ));
        assert!(!f.asked.contains(&"unsigned"));
    }

    #[test]
    fn only_lasting_skips_notify_the_pr() {
        assert_eq!(
            SkipReason::ChecksNotOk(ChecksState::Failing).notice(),
            Some(Notice::ChecksFailing)
        );
        assert_eq!(SkipReason::Fixups.notice(), Some(Notice::Fixups));
        assert_eq!(SkipReason::Unsigned.notice(), Some(Notice::Unsigned));
        assert_eq!(SkipReason::ChecksNotOk(ChecksState::Pending).notice(), None);
        assert_eq!(SkipReason::ChecksNotOk(ChecksState::None).notice(), None);
        assert_eq!(SkipReason::NotAuthorised("x".into()).notice(), None);
        assert_eq!(SkipReason::BranchMoved { remote_head: None }.notice(), None);
    }

    #[test]
    fn log_lines_match_the_bash_train() {
        assert_eq!(
            SkipReason::ChecksNotOk(ChecksState::Pending).log_line(5, HEAD, "origin/b", "main"),
            format!("PR #5: checks state is 'pending' on {HEAD}; skipping")
        );
        assert_eq!(
            SkipReason::Fixups.log_line(5, HEAD, "origin/b", "main"),
            "PR #5: contains fixup/squash/amend commits; skipping"
        );
        assert_eq!(
            SkipReason::Unsigned.log_line(5, HEAD, "origin/b", "main"),
            "PR #5: contains unsigned commits; skipping"
        );
        assert_eq!(
            SkipReason::BranchMoved {
                remote_head: Some("abc".into())
            }
            .log_line(5, HEAD, "origin/b", "main"),
            format!("PR #5: origin/b (abc) != headRefOid ({HEAD}); skipping")
        );
    }

    #[test]
    fn notice_messages_name_the_fix() {
        assert!(Notice::Fixups
            .message("origin", "main")
            .contains("git rebase -i --autosquash origin/main"));
        assert!(Notice::Unsigned
            .message("origin", "main")
            .contains("git commit --amend --no-edit -S' origin/main"));
        assert!(Notice::ChecksFailing
            .message("origin", "main")
            .starts_with("its checks are failing."));
    }
}
