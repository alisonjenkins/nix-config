//! Whether one candidate PR may board the train, from facts the caller
//! has already gathered. Same order of checks as `eligible` in
//! `merge-train.sh`: the first failing rule decides.

use crate::checks::ChecksState;

/// Result of the authorisation gate (`merge-train-gate.sh`). The text is
/// the gate's own explanation and goes into the log unchanged.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Gate {
    Authorised(String),
    Denied(String),
}

#[derive(Debug, Clone)]
pub struct Facts {
    pub number: u64,
    /// Head commit GitHub reports for the PR.
    pub head: String,
    /// Head of the PR branch as fetched from the remote, if it exists.
    pub remote_head: Option<String>,
    pub gate: Gate,
    pub checks: ChecksState,
    pub has_fixups: bool,
    pub require_signed: bool,
    pub has_unsigned: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SkipReason {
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
            Self::BranchMoved { .. } | Self::NotAuthorised(_) | Self::ChecksNotOk(_) => None,
        }
    }

    /// The log line the bash train writes for this skip.
    pub fn log_line(&self, facts: &Facts) -> String {
        let number = facts.number;
        match self {
            Self::BranchMoved { remote_head } => format!(
                "PR #{number}: branch ({}) != headRefOid ({}); skipping",
                remote_head.as_deref().unwrap_or(""),
                facts.head
            ),
            Self::NotAuthorised(why) => format!("{why}; skipping"),
            Self::ChecksNotOk(state) => format!(
                "PR #{number}: checks state is '{}' on {}; skipping",
                state.as_str(),
                facts.head
            ),
            Self::Fixups => {
                format!("PR #{number}: contains fixup/squash/amend commits; skipping")
            }
            Self::Unsigned => format!("PR #{number}: contains unsigned commits; skipping"),
        }
    }
}

pub fn evaluate(facts: &Facts) -> Verdict {
    if facts.remote_head.as_deref() != Some(facts.head.as_str()) {
        return Verdict::Skip(SkipReason::BranchMoved {
            remote_head: facts.remote_head.clone(),
        });
    }
    let gate_note = match &facts.gate {
        Gate::Authorised(note) => note.clone(),
        Gate::Denied(why) => return Verdict::Skip(SkipReason::NotAuthorised(why.clone())),
    };
    if facts.checks != ChecksState::Ok {
        return Verdict::Skip(SkipReason::ChecksNotOk(facts.checks));
    }
    if facts.has_fixups {
        return Verdict::Skip(SkipReason::Fixups);
    }
    if facts.require_signed && facts.has_unsigned {
        return Verdict::Skip(SkipReason::Unsigned);
    }
    Verdict::Eligible { gate_note }
}

#[cfg(test)]
#[allow(clippy::panic)]
mod tests {
    use super::*;

    const HEAD: &str = "1111111111111111111111111111111111111111";

    fn good() -> Facts {
        Facts {
            number: 5,
            head: HEAD.into(),
            remote_head: Some(HEAD.into()),
            gate: Gate::Authorised("PR #5: authorised".into()),
            checks: ChecksState::Ok,
            has_fixups: false,
            require_signed: true,
            has_unsigned: false,
        }
    }

    fn skip(facts: &Facts) -> SkipReason {
        match evaluate(facts) {
            Verdict::Skip(reason) => reason,
            Verdict::Eligible { .. } => panic!("expected a skip"),
        }
    }

    #[test]
    fn a_clean_pr_is_eligible_and_carries_the_gate_note() {
        assert_eq!(
            evaluate(&good()),
            Verdict::Eligible {
                gate_note: "PR #5: authorised".into()
            }
        );
    }

    #[test]
    fn a_moved_branch_is_skipped() {
        let mut f = good();
        f.remote_head = Some("2".repeat(40));
        assert!(matches!(skip(&f), SkipReason::BranchMoved { .. }));
    }

    #[test]
    fn a_missing_remote_branch_is_skipped() {
        let mut f = good();
        f.remote_head = None;
        assert_eq!(skip(&f), SkipReason::BranchMoved { remote_head: None });
    }

    #[test]
    fn a_denied_gate_is_skipped_with_its_reason() {
        let mut f = good();
        f.gate = Gate::Denied("PR #5: not authorised: nobody approved".into());
        let reason = skip(&f);
        assert_eq!(
            reason,
            SkipReason::NotAuthorised("PR #5: not authorised: nobody approved".into())
        );
        assert_eq!(
            reason.log_line(&f),
            "PR #5: not authorised: nobody approved; skipping"
        );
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
            assert_eq!(skip(&f), SkipReason::ChecksNotOk(state));
        }
    }

    #[test]
    fn fixups_are_skipped() {
        let mut f = good();
        f.has_fixups = true;
        assert_eq!(skip(&f), SkipReason::Fixups);
    }

    #[test]
    fn unsigned_commits_are_skipped_when_signing_is_required() {
        let mut f = good();
        f.has_unsigned = true;
        assert_eq!(skip(&f), SkipReason::Unsigned);
    }

    #[test]
    fn unsigned_commits_pass_when_signing_is_not_required() {
        let mut f = good();
        f.has_unsigned = true;
        f.require_signed = false;
        assert!(matches!(evaluate(&f), Verdict::Eligible { .. }));
    }

    #[test]
    fn the_branch_check_runs_before_the_gate() {
        let mut f = good();
        f.remote_head = None;
        f.gate = Gate::Denied("no".into());
        assert!(matches!(skip(&f), SkipReason::BranchMoved { .. }));
    }

    #[test]
    fn the_gate_runs_before_checks() {
        let mut f = good();
        f.gate = Gate::Denied("no".into());
        f.checks = ChecksState::Failing;
        assert!(matches!(skip(&f), SkipReason::NotAuthorised(_)));
    }

    #[test]
    fn checks_run_before_fixups_and_signing() {
        let mut f = good();
        f.checks = ChecksState::Pending;
        f.has_fixups = true;
        f.has_unsigned = true;
        assert_eq!(skip(&f), SkipReason::ChecksNotOk(ChecksState::Pending));
    }

    #[test]
    fn fixups_run_before_signing() {
        let mut f = good();
        f.has_fixups = true;
        f.has_unsigned = true;
        assert_eq!(skip(&f), SkipReason::Fixups);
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
        let f = good();
        assert_eq!(
            SkipReason::ChecksNotOk(ChecksState::Pending).log_line(&f),
            format!("PR #5: checks state is 'pending' on {HEAD}; skipping")
        );
        assert_eq!(
            SkipReason::Fixups.log_line(&f),
            "PR #5: contains fixup/squash/amend commits; skipping"
        );
        assert_eq!(
            SkipReason::Unsigned.log_line(&f),
            "PR #5: contains unsigned commits; skipping"
        );
    }
}
