//! The train loop against an in-memory host. The shell test suite
//! (`merge-train.bats`) is the end-to-end oracle; these cover the loop's
//! decisions without git or GitHub.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
#![allow(clippy::indexing_slicing, clippy::arithmetic_side_effects)]

use super::*;
use crate::candidates::{Label, PullRequest};
use crate::checks::CheckRun;
use std::collections::{BTreeSet, HashMap};

fn cfg() -> Config {
    Config::from_lookup(|var| match var {
        "QUEUE_POLL_INTERVAL" => Some("1".into()),
        _ => None,
    })
    .unwrap()
}

fn head_of(n: u64) -> String {
    format!("h{n}")
}

fn pr(n: u64) -> PullRequest {
    PullRequest {
        number: n,
        title: format!("title {n}"),
        head_ref_name: format!("feat-{n}"),
        head_ref_oid: head_of(n),
        is_draft: false,
        is_cross_repository: false,
        labels: vec![Label {
            name: READY_LABEL.into(),
        }],
    }
}

fn run_of(conclusion: &str) -> Vec<CheckRun> {
    vec![CheckRun {
        id: 1,
        name: "ci".into(),
        status: "completed".into(),
        conclusion: Some(conclusion.into()),
    }]
}

struct Fake {
    prs: Vec<PullRequest>,
    /// Heads that conflict when merged.
    conflicts: BTreeSet<String>,
    /// Pairs of heads that clash with each other but not with main.
    clashes: Vec<(String, String)>,
    /// PRs that become ready once a train's CI is first read.
    late: Vec<PullRequest>,
    /// Heads that have landed.
    on_main: BTreeSet<String>,
    /// What git says when it cannot sign a merge commit.
    signing_fails: Option<String>,
    /// Heads whose presence in a train turns its CI red.
    bad: BTreeSet<String>,
    gate_denied: BTreeSet<u64>,
    pr_checks: HashMap<String, Vec<CheckRun>>,
    /// Heads whose check runs GitHub does not return.
    checks_unreadable: BTreeSet<String>,
    /// Branches whose list of PRs based on them GitHub does not return.
    children_unreadable: BTreeSet<String>,
    remote: HashMap<String, String>,
    tracking: HashMap<String, String>,
    train: Vec<String>,
    trains_built: u32,
    /// The heads in each train pushed, in order.
    trains: Vec<String>,
    clock: u64,
    comments: HashMap<u64, Vec<String>>,
    calls: Vec<String>,
    logs: Vec<String>,
    labels_added: Vec<(u64, String)>,
    push_refused: Option<String>,
    /// Move main while CI runs on this train (1 is the first one built).
    move_main_on_train: Option<usize>,
    /// Take every PR out of the queue when main moves.
    empty_queue_on_move: bool,
    /// How many polls of a train see only a skipped check.
    train_skipped_polls: u32,
    /// Push this new head to a PR's branch when a train's CI is first read.
    push_during_ci: Option<(u64, String)>,
    /// While train N (1-based) runs CI: drop a PR from the queue, and push a
    /// new head to another.
    during_train: Option<(usize, u64, (u64, String))>,
}

impl Fake {
    fn new(numbers: &[u64]) -> Self {
        let mut remote = HashMap::new();
        remote.insert("main".to_owned(), "base0".to_owned());
        let mut tracking = HashMap::new();
        tracking.insert("main".to_owned(), "base0".to_owned());
        for n in numbers {
            tracking.insert(format!("feat-{n}"), head_of(*n));
        }
        Self {
            prs: numbers.iter().map(|n| pr(*n)).collect(),
            conflicts: BTreeSet::new(),
            clashes: Vec::new(),
            late: Vec::new(),
            on_main: BTreeSet::new(),
            signing_fails: None,
            bad: BTreeSet::new(),
            gate_denied: BTreeSet::new(),
            pr_checks: HashMap::new(),
            checks_unreadable: BTreeSet::new(),
            children_unreadable: BTreeSet::new(),
            remote,
            tracking,
            train: Vec::new(),
            trains_built: 0,
            trains: Vec::new(),
            clock: 0,
            comments: HashMap::new(),
            calls: Vec::new(),
            logs: Vec::new(),
            labels_added: Vec::new(),
            push_refused: None,
            move_main_on_train: None,
            empty_queue_on_move: false,
            train_skipped_polls: 0,
            push_during_ci: None,
            during_train: None,
        }
    }

    fn train_sha(&self) -> String {
        format!("train{}:{}", self.trains_built, self.train.join(","))
    }

    fn landed(&self) -> Vec<String> {
        self.calls
            .iter()
            .filter(|c| c.starts_with("push_land"))
            .cloned()
            .collect()
    }

    fn said(&self, needle: &str) -> bool {
        self.logs.iter().any(|l| l.contains(needle))
    }
}

impl Host for Fake {
    fn log(&mut self, message: &str) {
        self.logs.push(message.to_owned());
    }
    fn log_err(&mut self, message: &str) {
        self.logs.push(format!("ERR {message}"));
    }
    fn now_secs(&self) -> u64 {
        self.clock
    }
    fn sleep(&mut self, secs: u64) {
        self.clock += secs;
    }
    fn git_fetch(&mut self, _prune: bool) -> HostResult<()> {
        let main = self.remote["main"].clone();
        self.tracking.insert("main".into(), main);
        Ok(())
    }
    fn remote_tracking(&mut self, branch: &str) -> HostResult<Option<String>> {
        Ok(self.tracking.get(branch).cloned())
    }
    fn ls_remote(&mut self, branch: &str) -> HostResult<Option<String>> {
        Ok(self.remote.get(branch).cloned())
    }
    fn checkout_detached_remote(&mut self, _branch: &str) -> HostResult<()> {
        self.train.clear();
        Ok(())
    }
    fn head_sha(&mut self) -> HostResult<String> {
        Ok(self.train_sha())
    }
    fn short_sha(&mut self, sha: &str) -> HostResult<String> {
        Ok(sha.chars().take(7).collect())
    }
    fn merge_pr(&mut self, head: &str, _message: &str) -> HostResult<Result<(), String>> {
        if let Some(why) = self.signing_fails.clone() {
            return Ok(Err(why));
        }
        let clash = self.clashes.iter().any(|(a, b)| {
            let other = if a == head { b } else { a };
            (a == head || b == head) && (self.train.contains(other) || self.on_main.contains(other))
        });
        if clash || self.conflicts.contains(head) {
            return Ok(Err("CONFLICT".into()));
        }
        self.train.push(head.to_owned());
        self.trains_built += 1;
        Ok(Ok(()))
    }
    fn is_on_base(&mut self, sha: &str) -> HostResult<bool> {
        Ok(self.on_main.contains(sha))
    }
    fn try_merge_onto_base(&mut self, head: &str) -> HostResult<TrialMerge> {
        let main = &self.on_main;
        let clash = self
            .clashes
            .iter()
            .any(|(a, b)| (a == head && main.contains(b)) || (b == head && main.contains(a)));
        Ok(if clash || self.conflicts.contains(head) {
            TrialMerge::Conflict(vec!["shared.txt".into()])
        } else {
            TrialMerge::Clean
        })
    }
    fn push_train(&mut self, branch: &str) -> HostResult<()> {
        let sha = self.train_sha();
        self.remote.insert(branch.to_owned(), sha);
        self.trains.push(self.train.join(","));
        self.calls.push("push_train".into());
        Ok(())
    }
    fn push_land(&mut self, sha: &str, branch: &str) -> HostResult<Result<(), String>> {
        self.calls.push(format!("push_land {sha}"));
        if let Some(why) = self.push_refused.clone() {
            return Ok(Err(why));
        }
        self.remote.insert(branch.to_owned(), sha.to_owned());
        // `git push` moves the remote-tracking branch as well.
        self.tracking.insert(branch.to_owned(), sha.to_owned());
        self.on_main.extend(self.train.iter().cloned());
        Ok(Ok(()))
    }
    fn delete_remote_branch(&mut self, branch: &str, expected: Option<&str>) -> HostResult<()> {
        if let Some(expected) = expected {
            if self.tracking.get(branch).is_some_and(|sha| sha != expected) {
                return Err(HostError(format!("stale info for {branch}")));
            }
        }
        self.remote.remove(branch);
        self.calls.push(format!("delete {branch}"));
        Ok(())
    }
    fn gate(&mut self, number: u64, _head: &str) -> HostResult<Gate> {
        Ok(if self.gate_denied.contains(&number) {
            Gate::Denied(format!("PR #{number}: not authorised: test"))
        } else {
            Gate::Authorised(format!("PR #{number}: authorised"))
        })
    }
    fn has_fixups(&mut self, _head: &str) -> HostResult<bool> {
        Ok(false)
    }
    fn has_unsigned(&mut self, _head: &str) -> HostResult<bool> {
        Ok(false)
    }
    fn list_ready_prs(&mut self, _label: &str) -> HostResult<Vec<PullRequest>> {
        self.calls.push("list_ready_prs".into());
        Ok(self.prs.clone())
    }
    fn check_runs(&mut self, sha: &str) -> HostResult<Vec<CheckRun>> {
        if sha.starts_with("train") {
            self.prs.append(&mut self.late);
            if let Some((at, _, _)) = &self.during_train {
                if *at == self.trains.len() {
                    let (_, dropped, (number, head)) = self.during_train.take().unwrap();
                    self.prs.retain(|pr| pr.number != dropped);
                    self.tracking.insert(format!("feat-{number}"), head.clone());
                    for pr in self.prs.iter_mut().filter(|pr| pr.number == number) {
                        pr.head_ref_oid.clone_from(&head);
                    }
                }
            }
            if let Some((number, head)) = self.push_during_ci.take() {
                self.tracking.insert(format!("feat-{number}"), head.clone());
                for pr in self.prs.iter_mut().filter(|pr| pr.number == number) {
                    pr.head_ref_oid.clone_from(&head);
                }
            }
            if self.move_main_on_train == Some(self.trains.len()) {
                self.move_main_on_train = None;
                if self.empty_queue_on_move {
                    self.prs.clear();
                }
                self.remote.insert("main".into(), "base1".into());
                return Ok(vec![CheckRun {
                    id: 1,
                    name: "ci".into(),
                    status: "in_progress".into(),
                    conclusion: None,
                }]);
            }
            if self.train_skipped_polls > 0 {
                self.train_skipped_polls -= 1;
                return Ok(run_of("skipped"));
            }
            let red = self.bad.iter().any(|b| sha.contains(b.as_str()));
            return Ok(run_of(if red { "failure" } else { "success" }));
        }
        if self.checks_unreadable.contains(sha) {
            return Err(HostError("gh api: HTTP 502".into()));
        }
        Ok(self
            .pr_checks
            .get(sha)
            .cloned()
            .unwrap_or_else(|| run_of("success")))
    }
    fn pr_comment(&mut self, number: u64, body: &str) -> HostResult<()> {
        self.comments
            .entry(number)
            .or_default()
            .push(body.to_owned());
        Ok(())
    }
    fn pr_comments(&mut self, number: u64) -> HostResult<Vec<String>> {
        Ok(self.comments.get(&number).cloned().unwrap_or_default())
    }
    fn add_label(&mut self, number: u64, label: &str) -> HostResult<()> {
        self.labels_added.push((number, label.to_owned()));
        for pr in self.prs.iter_mut().filter(|pr| pr.number == number) {
            pr.labels.push(Label { name: label.into() });
        }
        Ok(())
    }
    fn remove_label(&mut self, number: u64, label: &str) -> HostResult<()> {
        self.calls.push(format!("remove_label {number} {label}"));
        Ok(())
    }
    fn set_base(&mut self, number: u64, base: &str) -> HostResult<()> {
        self.calls.push(format!("set_base {number} {base}"));
        Ok(())
    }
    fn find_open_pr_by_head(&mut self, _branch: &str) -> HostResult<Option<u64>> {
        Ok(None)
    }
    fn create_pr(&mut self, _head: &str, _title: &str, _body: &str) -> HostResult<u64> {
        Ok(100)
    }
    fn edit_pr(&mut self, _number: u64, _title: &str, _body: &str) -> HostResult<()> {
        Ok(())
    }
    fn pr_url(&mut self, number: u64) -> HostResult<String> {
        Ok(format!("https://example.test/pull/{number}"))
    }
    fn open_prs_with_base(&mut self, branch: &str) -> HostResult<Vec<u64>> {
        if self.children_unreadable.contains(branch) {
            return Err(HostError("gh pr list: HTTP 502".into()));
        }
        Ok(Vec::new())
    }
    fn failed_run_ids(&mut self, _sha: &str) -> HostResult<Vec<u64>> {
        Ok(vec![555])
    }
    fn rerun_failed(&mut self, run_id: u64) -> HostResult<()> {
        self.calls.push(format!("rerun {run_id}"));
        Ok(())
    }
}

#[test]
fn a_green_train_lands_every_member() {
    let mut host = Fake::new(&[1, 2]);
    run(&cfg(), false, &mut host, false).unwrap();
    assert_eq!(host.landed().len(), 1);
    assert_eq!(host.remote["main"], "train2:h1,h2");
    assert!(host
        .calls
        .contains(&"remove_label 1 queue:ready".to_owned()));
    assert!(host
        .calls
        .contains(&"remove_label 2 queue:ready".to_owned()));
    assert!(!host.remote.contains_key("queue/train"));
}

#[test]
fn nothing_ready_does_nothing() {
    let mut host = Fake::new(&[]);
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(host.said("nothing to land"));
    assert!(host.landed().is_empty());
}

#[test]
fn a_dry_run_names_the_first_train_and_changes_nothing() {
    let mut host = Fake::new(&[1, 2, 3]);
    run(&cfg(), false, &mut host, true).unwrap();
    assert!(host.said("dry-run: first train would include PRs: 1 2 3"));
    assert_eq!(host.calls, ["list_ready_prs"]);
}

#[test]
fn the_batch_cap_limits_a_dry_run() {
    let mut host = Fake::new(&[1, 2, 3]);
    let mut small = cfg();
    small.batch_max = 2;
    run(&small, false, &mut host, true).unwrap();
    assert!(host.said("would include PRs: 1 2"));
    assert!(!host.said("1 2 3"));
}

#[test]
fn an_unauthorised_pr_never_boards() {
    let mut host = Fake::new(&[1, 2]);
    host.gate_denied.insert(1);
    run(&cfg(), false, &mut host, false).unwrap();
    assert_eq!(host.remote["main"], "train1:h2");
    assert!(host.said("PR #1: not authorised: test; skipping"));
}

#[test]
fn a_conflicting_pr_is_labelled_and_the_rest_land() {
    let mut host = Fake::new(&[1, 2]);
    host.conflicts.insert(head_of(1));
    run(&cfg(), false, &mut host, false).unwrap();
    assert_eq!(host.labels_added, vec![(1, CONFLICT_LABEL.to_owned())]);
    assert_eq!(host.remote["main"], "train1:h2");
}

#[test]
fn a_red_train_halves_until_the_bad_pr_fails_alone() {
    let mut host = Fake::new(&[1, 2, 3, 4]);
    host.bad.insert(head_of(3));
    run(&cfg(), false, &mut host, false).unwrap();
    assert_eq!(host.labels_added, vec![(3, FAILED_LABEL.to_owned())]);
    assert_eq!(host.landed().len(), 2, "{:?}", host.calls);
    assert!(host.said("train red; halving to 2"));
    assert!(host.said("PR #3: failed CI alone"));
}

#[test]
fn a_pr_red_on_its_own_gets_one_rerun_before_the_blame() {
    let mut host = Fake::new(&[1]);
    host.bad.insert(head_of(1));
    run(&cfg(), false, &mut host, false).unwrap();
    assert_eq!(
        host.calls.iter().filter(|c| c.starts_with("rerun")).count(),
        1
    );
}

#[test]
fn a_red_train_of_several_is_halved_without_a_rerun() {
    let mut host = Fake::new(&[1, 2, 3, 4]);
    host.bad.insert(head_of(3));
    run(&cfg(), false, &mut host, false).unwrap();
    // The only rerun is #3's, once it is alone.
    assert_eq!(
        host.calls.iter().filter(|c| c.starts_with("rerun")).count(),
        1,
        "{:?}",
        host.calls
    );
    assert!(host.said("train red; halving to 2"));
}

#[test]
fn main_moving_during_ci_rebuilds_without_blaming_a_pr() {
    let mut host = Fake::new(&[1]);
    host.move_main_on_train = Some(1);
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(host.labels_added.is_empty());
    assert!(host.said("its result would be stale, so no PR is blamed"));
    assert_eq!(host.landed().len(), 1);
}

#[test]
fn a_refused_push_reports_the_fallback_and_fails() {
    let mut host = Fake::new(&[1, 2]);
    host.push_refused = Some("protected branch".into());
    let err = run(&cfg(), false, &mut host, false).unwrap_err();
    assert!(err.0.contains("direct push to main was rejected"));
    assert!(err.0.contains("#1 #2"));
    assert!(host.comments[&100][0].starts_with("error: direct push"));
}

#[test]
fn failing_checks_tell_the_pr_once() {
    let mut host = Fake::new(&[1]);
    host.pr_checks.insert(head_of(1), run_of("failure"));
    run(&cfg(), false, &mut host, false).unwrap();
    run(&cfg(), false, &mut host, false).unwrap();
    let notes: Vec<&String> = host.comments[&1]
        .iter()
        .filter(|c| c.starts_with("<!-- merge-train-skip checks-failing h1 -->"))
        .collect();
    assert_eq!(notes.len(), 1);
    assert!(host.landed().is_empty());
}

#[test]
fn a_dry_run_posts_no_notice() {
    let mut host = Fake::new(&[1]);
    host.pr_checks.insert(head_of(1), run_of("failure"));
    run(&cfg(), false, &mut host, true).unwrap();
    assert!(host.comments.is_empty());
}

#[test]
fn pending_checks_skip_without_a_notice() {
    let mut host = Fake::new(&[1]);
    host.pr_checks.insert(
        head_of(1),
        vec![CheckRun {
            id: 1,
            name: "ci".into(),
            status: "in_progress".into(),
            conclusion: None,
        }],
    );
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(host.comments.is_empty());
    assert!(host.said("checks state is 'pending' on h1; skipping"));
}

#[test]
fn a_pr_with_only_skipped_checks_waits() {
    let mut host = Fake::new(&[1, 2]);
    host.pr_checks.insert(head_of(1), run_of("skipped"));
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(host.said("checks state is 'none' on h1; skipping"));
    assert!(!host.on_main.contains("h1"));
    assert!(host.on_main.contains("h2"));
}

#[test]
fn a_train_with_only_skipped_checks_waits_for_the_rest() {
    let mut host = Fake::new(&[1]);
    host.train_skipped_polls = 3;
    run(&cfg(), false, &mut host, false).unwrap();
    assert_eq!(host.clock, 3);
    assert_eq!(host.landed().len(), 1);
}

#[test]
fn a_train_whose_checks_are_all_skipped_never_lands() {
    let mut host = Fake::new(&[1]);
    host.train_skipped_polls = u32::MAX;
    let err = run(&cfg(), false, &mut host, false).unwrap_err();
    assert!(err.0.contains("no checks registered on the train"));
    assert!(host.landed().is_empty());
    assert!(host.labels_added.is_empty());
}

#[test]
fn a_green_train_without_its_named_check_never_lands() {
    let mut host = Fake::new(&[1]);
    let cfg = Config {
        train_must_run: vec!["full ci".into()],
        ..cfg()
    };
    let err = run(&cfg, false, &mut host, false).unwrap_err();
    assert!(err.0.contains("no checks registered on the train"));
    assert!(host.landed().is_empty());
}

#[test]
fn a_moved_branch_skips_the_pr() {
    let mut host = Fake::new(&[1]);
    host.tracking.insert("feat-1".into(), "other".into());
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(host.said("PR #1: origin/feat-1 (other) != headRefOid (h1); skipping"));
}

#[test]
fn titles_are_flattened_to_one_line() {
    assert_eq!(flatten_whitespace("a\r\n\tb"), "a b");
    assert_eq!(flatten_whitespace("plain"), "plain");
}

/// Make PR `n` ready only once the first train's CI is running.
fn add_late(host: &mut Fake, n: u64) {
    host.tracking.insert(format!("feat-{n}"), head_of(n));
    host.late.push(pr(n));
}

#[test]
fn a_pr_that_becomes_ready_during_ci_boards_the_next_train_of_the_same_run() {
    let mut host = Fake::new(&[1]);
    add_late(&mut host, 2);
    run(&cfg(), false, &mut host, false).unwrap();
    assert_eq!(host.landed().len(), 2, "{:?}", host.calls);
    assert!(host.said("reading the queue again"));
    assert!(host.said("PR #1: h1 is already on main; skipping"));
    assert_eq!(host.remote["main"], "train2:h2");
    assert!(host.said("nothing more to land"));
}

/// Trains of at most two PRs.
fn pairs() -> Config {
    let mut two = cfg();
    two.batch_max = 2;
    two
}

#[test]
fn a_late_pr_does_not_wait_for_every_pr_queued_before_it() {
    let mut host = Fake::new(&[3, 4, 5, 6]);
    add_late(&mut host, 2);
    run(&pairs(), false, &mut host, false).unwrap();
    assert_eq!(host.trains, ["h3,h4", "h2,h5", "h6"]);
}

#[test]
fn the_queue_is_read_again_once_the_bad_pr_is_found() {
    let mut host = Fake::new(&[3, 4, 5]);
    host.bad.insert(head_of(3));
    add_late(&mut host, 2);
    run(&pairs(), false, &mut host, false).unwrap();
    assert_eq!(host.labels_added, vec![(3, FAILED_LABEL.to_owned())]);
    assert_eq!(host.trains, ["h3,h4", "h3", "h2,h4", "h5"]);
}

#[test]
fn trains_are_full_size_again_after_a_flake_was_halved() {
    let mut host = Fake::new(&[1, 2, 3, 4]);
    // Only the first train is red (its head counts the merges made so far).
    host.bad.insert("train2:".into());
    run(&pairs(), false, &mut host, false).unwrap();
    assert!(host.labels_added.is_empty());
    assert_eq!(host.trains, ["h1,h2", "h1", "h2", "h3,h4"]);
}

#[test]
fn a_late_pr_boards_the_train_that_is_rebuilt_because_main_moved() {
    let mut host = Fake::new(&[1]);
    host.move_main_on_train = Some(1);
    add_late(&mut host, 2);
    run(&cfg(), false, &mut host, false).unwrap();
    assert_eq!(host.landed().len(), 1, "{:?}", host.calls);
    assert_eq!(host.trains, ["h1", "h1,h2"]);
}

#[test]
fn a_pr_that_left_the_queue_is_dropped_when_main_moves() {
    let mut host = Fake::new(&[1]);
    host.move_main_on_train = Some(1);
    host.empty_queue_on_move = true;
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(host.landed().is_empty(), "{:?}", host.calls);
    assert_eq!(host.remote["main"], "base1");
}

#[test]
fn a_halved_train_keeps_its_members_when_main_moves() {
    let mut host = Fake::new(&[1, 2]);
    host.bad.insert(head_of(1));
    host.move_main_on_train = Some(2);
    add_late(&mut host, 3);
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(host.said("rebuilding on the new main"));
    // Train 3 is train 2 again: PR #1 alone, so its failure names it.
    assert!(host.said("PR #1: failed CI alone"));
    assert_eq!(host.trains[2], "h1", "{:?}", host.trains);
}

#[test]
fn a_halved_train_merges_the_head_pushed_during_ci() {
    // PR #2's old head breaks the train; its author pushes a fix while the
    // first train's CI runs. The halves must merge the new head, not the one
    // read at the start of the pass, or the fix is blamed for the old bug.
    let mut host = Fake::new(&[1, 2]);
    host.bad.insert(head_of(2));
    host.push_during_ci = Some((2, "fix2".into()));
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(host.labels_added.is_empty(), "{:?}", host.labels_added);
    assert!(host.said("PR #2: head moved from h2 to fix2"));
    assert_eq!(host.trains, ["h1,h2", "h1", "fix2"], "{:?}", host.trains);
    assert_eq!(host.landed().len(), 2, "{:?}", host.calls);
}

#[test]
fn a_lone_pr_pushed_during_its_red_ci_is_tested_again_not_labelled() {
    // PR #1's old head fails alone; its author pushes a fix while that CI
    // runs. The red result is for a head that is gone, so the fix is built
    // and lands instead of the PR being labelled queue:failed.
    let mut host = Fake::new(&[1]);
    host.bad.insert(head_of(1));
    host.push_during_ci = Some((1, "fix1".into()));
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(host.labels_added.is_empty(), "{:?}", host.labels_added);
    assert!(host.said("PR #1: head moved from h1 to fix1"));
    assert_eq!(host.trains, ["h1", "fix1"], "{:?}", host.trains);
    assert_eq!(host.landed().len(), 1, "{:?}", host.calls);
}

#[test]
fn a_lone_pr_that_leaves_the_queue_lets_the_next_pr_be_read_again() {
    // Train h1,h2 fails because of PR #1, so #1 runs alone. During that CI
    // #1 leaves the queue and #2's author pushes. #1 gets no label, and #2
    // must board on its new head, not the one read at the start of the pass.
    let mut host = Fake::new(&[1, 2]);
    host.bad.insert(head_of(1));
    host.during_train = Some((2, 1, (2, "fix2".into())));
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(host.labels_added.is_empty(), "{:?}", host.labels_added);
    assert!(host.said("PR #1: left the queue before its train was built"));
    assert_eq!(host.trains, ["h1,h2", "h1", "fix2"], "{:?}", host.trains);
    assert_eq!(host.landed().len(), 1, "{:?}", host.calls);
}

#[test]
fn a_lone_pr_pushed_during_its_red_ci_stops_when_no_rebuilds_are_allowed() {
    let mut host = Fake::new(&[1]);
    host.bad.insert(head_of(1));
    host.bad.insert("fix1".into());
    host.push_during_ci = Some((1, "fix1".into()));
    let mut one = cfg();
    one.max_rebuilds = 0;
    let err = run(&one, false, &mut host, false).unwrap_err();
    assert!(err.0.contains("pushed during its train's CI"), "{err}");
    assert!(host.labels_added.is_empty(), "{:?}", host.labels_added);
}

#[test]
fn a_pr_pushed_during_its_green_train_keeps_its_branch() {
    // The train lands PR #1's old head; its author pushed more work during
    // CI. Deleting the branch then would lose that work, so it stays until
    // a train lands the head it points at.
    let mut host = Fake::new(&[1]);
    host.push_during_ci = Some((1, "fix1".into()));
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(host.said("pushed since it was built"));
    let landed_old = host.calls.iter().position(|c| c == "push_land train1:h1");
    let deleted = host.calls.iter().position(|c| c == "delete feat-1");
    assert!(landed_old.is_some(), "{:?}", host.calls);
    let landed_new = host.calls.iter().position(|c| c == "push_land train2:fix1");
    assert!(
        deleted.is_none() || deleted > landed_new,
        "{:?}",
        host.calls
    );
}

#[test]
fn the_pass_limit_leaves_a_late_pr_for_the_next_run() {
    let mut host = Fake::new(&[1]);
    add_late(&mut host, 2);
    let mut one = cfg();
    one.max_passes = 1;
    run(&one, false, &mut host, false).unwrap();
    assert_eq!(host.landed().len(), 1);
    assert!(host.said("stopping after 1 passes (QUEUE_MAX_PASSES)"));
    assert!(!host.said("reading the queue again"));
}

#[test]
fn a_pass_that_lands_nothing_does_not_read_the_queue_again() {
    let mut host = Fake::new(&[1]);
    host.conflicts.insert(head_of(1));
    run(&cfg(), false, &mut host, false).unwrap();
    assert!(!host.said("reading the queue again"));
    assert_eq!(host.labels_added.len(), 1);
    let reads = host.calls.iter().filter(|c| *c == "list_ready_prs").count();
    assert_eq!(reads, 1, "{:?}", host.calls);
}

#[test]
fn a_clash_with_a_pr_ahead_is_labelled_only_once_that_pr_is_on_main() {
    let mut host = Fake::new(&[1, 2]);
    host.clashes.push((head_of(1), head_of(2)));
    run(&cfg(), false, &mut host, false).unwrap();
    assert_eq!(host.landed(), vec!["push_land train1:h1".to_owned()]);
    let at = |needle: &str| host.logs.iter().position(|l| l.contains(needle)).unwrap();
    assert!(
        at("PR #2: conflicts with a PR ahead of it in this train but not with main")
            < at("PR #2: merge conflict with main; labelling queue:conflict")
    );
    assert_eq!(host.labels_added, vec![(2, CONFLICT_LABEL.to_owned())]);
    assert!(host.comments[&2][0].contains("(conflict in: `shared.txt`)"));
}

#[test]
fn a_merge_commit_that_cannot_be_signed_stops_the_run_and_blames_no_pr() {
    let mut host = Fake::new(&[1, 2]);
    host.signing_fails = Some("error: 1Password: agent locked".into());
    let err = run(&cfg(), false, &mut host, false).unwrap_err();
    assert!(err.0.contains("1Password: agent locked"), "{err}");
    assert!(host.labels_added.is_empty());
    assert!(host.comments.is_empty());
    assert!(host.landed().is_empty());
}

#[test]
fn a_pr_whose_checks_cannot_be_read_waits_and_the_rest_land() {
    let mut host = Fake::new(&[1, 2]);
    host.checks_unreadable.insert(head_of(1));
    run(&cfg(), false, &mut host, false).unwrap();
    assert_eq!(host.landed().len(), 1);
    assert!(host.on_main.contains(&head_of(2)));
    assert!(!host.on_main.contains(&head_of(1)));
    assert!(host.said("PR #1: could not check whether it may board (gh api: HTTP 502); skipping"));
    // Unknown is not failing: nothing is said on the PR.
    assert!(!host.comments.contains_key(&1));
}

#[test]
fn a_branch_whose_children_cannot_be_listed_is_kept_and_clean_up_goes_on() {
    let mut host = Fake::new(&[1, 2]);
    host.children_unreadable.insert("feat-1".into());
    run(&cfg(), false, &mut host, false).unwrap();
    let deleted: Vec<&String> = host.calls.iter().filter(|c| c.contains("delete")).collect();
    assert!(!deleted.iter().any(|c| c.contains("feat-1")), "{deleted:?}");
    assert!(deleted.iter().any(|c| c.contains("feat-2")), "{deleted:?}");
    assert!(host.said("PR #1: keeping branch feat-1 (could not list the PRs based on it"));
}
