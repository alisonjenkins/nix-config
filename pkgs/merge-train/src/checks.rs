//! Collapses the check runs of a commit into one state, as
//! `checks_state` does in `merge-train.sh`.

use serde::Deserialize;
use std::collections::BTreeMap;

/// One entry of GitHub's `check-runs` response.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct CheckRun {
    #[serde(default)]
    pub id: u64,
    pub name: String,
    pub status: String,
    pub conclusion: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ChecksState {
    /// The commit has no check runs, or no list says which are required and
    /// every run so far was skipped.
    None,
    /// A relevant check is missing or still running.
    Pending,
    /// Every relevant check finished green.
    Ok,
    /// A relevant check finished red.
    Failing,
}

impl ChecksState {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::None => "none",
            Self::Pending => "pending",
            Self::Ok => "ok",
            Self::Failing => "failing",
        }
    }
}

fn is_green(run: &CheckRun) -> bool {
    matches!(
        run.conclusion.as_deref(),
        Some("success" | "skipped" | "neutral")
    )
}

fn newest_by_name(runs: &[CheckRun]) -> BTreeMap<&str, &CheckRun> {
    let mut latest: BTreeMap<&str, &CheckRun> = BTreeMap::new();
    for run in runs {
        let slot = latest.entry(run.name.as_str()).or_insert(run);
        if run.id > slot.id {
            *slot = run;
        }
    }
    latest
}

/// `state` for the train itself, where every name in `must_run` must also
/// have run and succeeded. Checks register one by one, so without the names a
/// quick check can be green before the slow one that matters exists. A name
/// that is still missing gives `None`, which the caller waits on for a
/// limited time; one that was skipped is a failure, since it tested nothing.
pub fn train_state(runs: &[CheckRun], required: &[String], must_run: &[String]) -> ChecksState {
    let state = state(runs, required);
    if matches!(state, ChecksState::None | ChecksState::Failing) {
        return state;
    }
    let latest = newest_by_name(runs);
    let mut pending = state == ChecksState::Pending;
    let mut missing = false;
    for name in must_run {
        match latest.get(name.as_str()) {
            None => missing = true,
            Some(run) if run.status != "completed" => pending = true,
            Some(run) if run.conclusion.as_deref() == Some("success") => {}
            Some(_) => return ChecksState::Failing,
        }
    }
    if missing {
        ChecksState::None
    } else if pending {
        ChecksState::Pending
    } else {
        ChecksState::Ok
    }
}

/// Only the newest run of each check name counts, because a rerun
/// replaces the earlier result. An empty `required` list means every
/// check is relevant. GitHub reports a skipped job before the slower workflows
/// register, so without a list skipped runs alone do not show that CI passed.
pub fn state(runs: &[CheckRun], required: &[String]) -> ChecksState {
    let latest = newest_by_name(runs);
    let only_skipped = latest
        .values()
        .all(|run| run.conclusion.as_deref() == Some("skipped"));
    if latest.is_empty() || (required.is_empty() && only_skipped) {
        return ChecksState::None;
    }

    let relevant: Vec<&CheckRun> = if required.is_empty() {
        latest.values().copied().collect()
    } else {
        let mut picked = Vec::with_capacity(required.len());
        for name in required {
            match latest.get(name.as_str()) {
                Some(run) => picked.push(*run),
                None => return ChecksState::Pending,
            }
        }
        picked
    };

    if relevant.iter().any(|run| run.status != "completed") {
        ChecksState::Pending
    } else if relevant.iter().all(|run| is_green(run)) {
        ChecksState::Ok
    } else {
        ChecksState::Failing
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

    fn run(id: u64, name: &str, status: &str, conclusion: Option<&str>) -> CheckRun {
        CheckRun {
            id,
            name: name.into(),
            status: status.into(),
            conclusion: conclusion.map(Into::into),
        }
    }

    fn done(id: u64, name: &str, conclusion: &str) -> CheckRun {
        run(id, name, "completed", Some(conclusion))
    }

    fn names(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| (*s).to_owned()).collect()
    }

    #[test]
    fn no_runs_is_none() {
        assert_eq!(state(&[], &[]), ChecksState::None);
    }

    #[test]
    fn a_train_waits_for_a_named_check_that_has_not_registered() {
        let must = names(&["full ci"]);
        let quick = done(1, "deny", "success");
        assert_eq!(state(std::slice::from_ref(&quick), &[]), ChecksState::Ok);
        assert_eq!(
            train_state(std::slice::from_ref(&quick), &[], &must),
            ChecksState::None
        );
        let slow = run(2, "full ci", "in_progress", None);
        assert_eq!(
            train_state(&[quick.clone(), slow], &[], &must),
            ChecksState::Pending
        );
        let passed = done(2, "full ci", "success");
        assert_eq!(train_state(&[quick, passed], &[], &must), ChecksState::Ok);
    }

    #[test]
    fn a_named_check_on_the_train_must_succeed_not_be_skipped() {
        let must = names(&["full ci"]);
        for conclusion in ["skipped", "neutral", "failure"] {
            assert_eq!(
                train_state(
                    &[done(1, "deny", "success"), done(2, "full ci", conclusion)],
                    &[],
                    &must
                ),
                ChecksState::Failing,
                "{conclusion}"
            );
        }
    }

    #[test]
    fn a_red_check_fails_the_train_before_the_named_one_registers() {
        assert_eq!(
            train_state(&[done(1, "deny", "failure")], &[], &names(&["full ci"])),
            ChecksState::Failing
        );
    }

    #[test]
    fn a_named_check_that_passed_still_waits_for_the_others() {
        assert_eq!(
            train_state(
                &[
                    done(1, "full ci", "success"),
                    run(2, "deny", "queued", None)
                ],
                &[],
                &names(&["full ci"])
            ),
            ChecksState::Pending
        );
    }

    #[test]
    fn no_runs_is_none_even_with_required_checks() {
        assert_eq!(state(&[], &names(&["build"])), ChecksState::None);
    }

    #[test]
    fn all_green_is_ok() {
        let runs = [
            done(1, "a", "success"),
            done(2, "b", "skipped"),
            done(3, "c", "neutral"),
        ];
        assert_eq!(state(&runs, &[]), ChecksState::Ok);
    }

    #[test]
    fn only_skipped_runs_is_none() {
        let runs = [done(1, "a", "skipped"), done(2, "b", "skipped")];
        assert_eq!(state(&runs, &[]), ChecksState::None);
    }

    #[test]
    fn only_neutral_runs_is_ok() {
        assert_eq!(state(&[done(1, "a", "neutral")], &[]), ChecksState::Ok);
    }

    #[test]
    fn a_required_check_may_be_the_only_run_and_skipped() {
        let runs = [done(1, "build", "skipped")];
        assert_eq!(state(&runs, &names(&["build"])), ChecksState::Ok);
    }

    #[test]
    fn a_running_check_is_pending() {
        let runs = [done(1, "a", "success"), run(2, "b", "in_progress", None)];
        assert_eq!(state(&runs, &[]), ChecksState::Pending);
    }

    #[test]
    fn a_red_check_is_failing() {
        let runs = [done(1, "a", "success"), done(2, "b", "failure")];
        assert_eq!(state(&runs, &[]), ChecksState::Failing);
    }

    #[test]
    fn pending_beats_failing() {
        let runs = [done(1, "a", "failure"), run(2, "b", "queued", None)];
        assert_eq!(state(&runs, &[]), ChecksState::Pending);
    }

    #[test]
    fn a_rerun_replaces_the_older_result() {
        let runs = [done(1, "a", "failure"), done(2, "a", "success")];
        assert_eq!(state(&runs, &[]), ChecksState::Ok);
    }

    #[test]
    fn the_newest_run_wins_whatever_the_input_order() {
        let runs = [done(2, "a", "success"), done(1, "a", "failure")];
        assert_eq!(state(&runs, &[]), ChecksState::Ok);
    }

    #[test]
    fn a_rerun_that_is_still_running_is_pending() {
        let runs = [done(1, "a", "success"), run(2, "a", "in_progress", None)];
        assert_eq!(state(&runs, &[]), ChecksState::Pending);
    }

    #[test]
    fn required_checks_ignore_the_others() {
        let runs = [done(1, "build", "success"), done(2, "lint", "failure")];
        assert_eq!(state(&runs, &names(&["build"])), ChecksState::Ok);
    }

    #[test]
    fn a_missing_required_check_is_pending() {
        let runs = [done(1, "build", "success")];
        assert_eq!(
            state(&runs, &names(&["build", "test"])),
            ChecksState::Pending
        );
    }

    #[test]
    fn a_red_required_check_is_failing() {
        let runs = [done(1, "build", "failure"), done(2, "test", "success")];
        assert_eq!(
            state(&runs, &names(&["build", "test"])),
            ChecksState::Failing
        );
    }

    #[test]
    fn a_completed_run_without_a_conclusion_is_failing() {
        let runs = [run(1, "a", "completed", None)];
        assert_eq!(state(&runs, &[]), ChecksState::Failing);
    }

    #[test]
    fn parses_the_github_response_shape() {
        let json = r#"[{"id":7,"name":"a","status":"completed","conclusion":"success","extra":1}]"#;
        let runs: Vec<CheckRun> = serde_json::from_str(json).unwrap();
        assert_eq!(state(&runs, &[]), ChecksState::Ok);
    }
}
