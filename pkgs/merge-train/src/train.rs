//! The train itself: pick candidates, build a train branch, have CI test
//! it once, land it or split it. A line-for-line port of the main flow of
//! `merge-train.sh`, with every outside effect behind [`Host`].

use std::collections::{BTreeMap, HashSet};

use crate::candidates::{self, BlockingLabels};
use crate::checks::{self, ChecksState};
use crate::config::{Config, CONFLICT_LABEL, FAILED_LABEL, HOLD_LABEL, READY_LABEL};
use crate::eligibility::{self, FactSource, Gate, Verdict};
use crate::format;
use crate::host::{Host, HostError, HostResult, TrialMerge};

/// A run that ends in an error: the text goes to stderr after `error: `.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
#[error("{0}")]
pub struct RunError(pub String);

impl From<HostError> for RunError {
    fn from(err: HostError) -> Self {
        Self(err.0)
    }
}

#[derive(Debug, Clone)]
struct PrInfo {
    branch: String,
    head: String,
    title: String,
}

struct Facts<'a, H: Host> {
    host: &'a mut H,
    cfg: &'a Config,
    number: u64,
    info: &'a PrInfo,
}

impl<H: Host> FactSource for Facts<'_, H> {
    fn on_base(&mut self) -> HostResult<bool> {
        self.host.is_on_base(&self.info.head)
    }
    fn remote_head(&mut self) -> HostResult<Option<String>> {
        self.host.remote_tracking(&self.info.branch)
    }
    fn gate(&mut self) -> HostResult<Gate> {
        self.host.gate(self.number, &self.info.head)
    }
    fn checks(&mut self) -> HostResult<ChecksState> {
        let runs = self.host.check_runs(&self.info.head)?;
        Ok(checks::state(&runs, &self.cfg.required_checks))
    }
    fn has_fixups(&mut self) -> HostResult<bool> {
        self.host.has_fixups(&self.info.head)
    }
    fn has_unsigned(&mut self) -> HostResult<bool> {
        self.host.has_unsigned(&self.info.head)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Wait {
    Ok,
    BaseMoved,
    Failing,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Tested {
    Ok,
    BaseMoved,
    /// Someone pushed to the train branch, which cancels its CI.
    Moved,
    Failing,
}

struct Run<'a, H: Host> {
    host: &'a mut H,
    cfg: &'a Config,
    require_signed: bool,
    dry_run: bool,
    prs: BTreeMap<u64, PrInfo>,
    pending: Vec<u64>,
    joined: HashSet<u64>,
    train_base: String,
    train_head: String,
    built: Vec<u64>,
    train_pr: u64,
    train_pr_url: String,
    /// The queue was read and nothing was built since, so `prs` is current.
    queue_fresh: bool,
}

pub fn run<H: Host>(
    cfg: &Config,
    require_signed: bool,
    host: &mut H,
    dry_run: bool,
) -> Result<(), RunError> {
    let mut run = Run {
        host,
        cfg,
        require_signed,
        dry_run,
        prs: BTreeMap::new(),
        pending: Vec::new(),
        joined: HashSet::new(),
        train_base: String::new(),
        train_head: String::new(),
        built: Vec::new(),
        train_pr: 0,
        train_pr_url: String::new(),
        queue_fresh: false,
    };
    run.go()
}

fn flatten_whitespace(title: &str) -> String {
    let mut out = String::with_capacity(title.len());
    let mut in_run = false;
    for ch in title.chars() {
        if matches!(ch, '\t' | '\r' | '\n') {
            if !in_run {
                out.push(' ');
            }
            in_run = true;
        } else {
            out.push(ch);
            in_run = false;
        }
    }
    out
}

impl<H: Host> Run<'_, H> {
    /// Run passes until one leaves nothing to go on with. A pass is one train
    /// and, when it is red, the halves that find the PR that breaks it. The
    /// queue is read again after each: a PR that became ready while the CI
    /// ran boards the next train in its turn, not after every PR that was
    /// waiting when the run began.
    /// `QUEUE_MAX_PASSES` bounds how long one run keeps going.
    fn go(&mut self) -> Result<(), RunError> {
        for pass in 1..=self.cfg.max_passes {
            self.pick_candidates()?;
            if self.pending.is_empty() {
                self.host.log(if pass == 1 {
                    "nothing to land"
                } else {
                    "nothing more to land"
                });
                return Ok(());
            }
            if self.dry_run {
                self.log_first_train();
                return Ok(());
            }
            if !self.land_pending()? {
                return Ok(());
            }
            if pass < self.cfg.max_passes {
                self.host
                    .log("reading the queue again for PRs that became ready during CI");
            }
        }
        self.host.log(&format!(
            "stopping after {} passes (QUEUE_MAX_PASSES); the next run picks up anything left",
            self.cfg.max_passes
        ));
        Ok(())
    }

    /// Every open, ready PR that may board, in number order, into `pending`.
    fn pick_candidates(&mut self) -> Result<(), RunError> {
        self.pending.clear();
        self.host.git_fetch(true)?;
        let raw = self.host.list_ready_prs(READY_LABEL)?;
        let blocking = BlockingLabels {
            hold: HOLD_LABEL.to_owned(),
            conflict: CONFLICT_LABEL.to_owned(),
            failed: FAILED_LABEL.to_owned(),
        };
        for pr in candidates::select(&raw, &blocking) {
            let info = PrInfo {
                branch: pr.head_ref_name.clone(),
                head: pr.head_ref_oid.clone(),
                title: flatten_whitespace(&pr.title),
            };
            self.prs.insert(pr.number, info);
            if self.eligible(pr.number)? {
                self.pending.push(pr.number);
            }
        }
        self.queue_fresh = true;
        Ok(())
    }

    /// Read the queue again just before a train is built, so it merges each
    /// member's head as it is now. A pass picks its candidates once, but a
    /// halved train and the trains after it in the same pass can start long
    /// after that, and an author may have pushed a fix meanwhile. A member
    /// whose head moved is checked again and boards only if it still may; a
    /// member that left the queue is dropped.
    fn refresh_members(&mut self, members: &[u64]) -> Result<Vec<u64>, RunError> {
        if members.is_empty() || self.queue_fresh {
            return Ok(members.to_vec());
        }
        self.host.git_fetch(false)?;
        let raw = self.host.list_ready_prs(READY_LABEL)?;
        let blocking = BlockingLabels {
            hold: HOLD_LABEL.to_owned(),
            conflict: CONFLICT_LABEL.to_owned(),
            failed: FAILED_LABEL.to_owned(),
        };
        let fresh = candidates::select(&raw, &blocking);
        let mut kept = Vec::new();
        for &number in members {
            let Some(pr) = fresh.iter().find(|pr| pr.number == number) else {
                self.host.log(&format!(
                    "PR #{number}: left the queue before its train was built; dropping it"
                ));
                self.remove_pending(number);
                continue;
            };
            let old = self.info(number)?.head;
            if pr.head_ref_oid == old {
                kept.push(number);
                continue;
            }
            self.host.log(&format!(
                "PR #{number}: head moved from {old} to {} since the queue was read; checking it again",
                pr.head_ref_oid
            ));
            self.prs.insert(
                number,
                PrInfo {
                    branch: pr.head_ref_name.clone(),
                    head: pr.head_ref_oid.clone(),
                    title: flatten_whitespace(&pr.title),
                },
            );
            if self.eligible(number)? {
                kept.push(number);
            } else {
                self.remove_pending(number);
            }
        }
        Ok(kept)
    }

    fn log_first_train(&mut self) {
        let list = self
            .pending
            .iter()
            .take(self.cfg.batch_max)
            .map(u64::to_string)
            .collect::<Vec<_>>()
            .join(" ");
        self.host
            .log(&format!("dry-run: first train would include PRs: {list}"));
    }

    fn info(&self, number: u64) -> Result<PrInfo, RunError> {
        self.prs
            .get(&number)
            .cloned()
            .ok_or_else(|| RunError(format!("PR #{number} is not a candidate")))
    }

    fn eligible(&mut self, number: u64) -> Result<bool, RunError> {
        let info = self.info(number)?;
        let verdict = {
            let mut facts = Facts {
                host: &mut *self.host,
                cfg: self.cfg,
                number,
                info: &info,
            };
            eligibility::evaluate(&info.head, self.require_signed, &mut facts)
        };
        // One PR's failed lookup must not keep the others off the train.
        let verdict = match verdict {
            Ok(verdict) => verdict,
            Err(err) => {
                self.host.log(&format!(
                    "PR #{number}: could not check whether it may board ({err}); skipping"
                ));
                return Ok(false);
            }
        };
        match verdict {
            Verdict::Eligible { gate_note } => {
                self.host.log(&gate_note);
                Ok(true)
            }
            Verdict::Skip(reason) => {
                let branch_ref = format!("{}/{}", self.cfg.remote, info.branch);
                self.host
                    .log(&reason.log_line(number, &info.head, &branch_ref, &self.cfg.base));
                if let Some(notice) = reason.notice() {
                    self.notify_skip(number, &info.head, notice)?;
                }
                Ok(false)
            }
        }
    }

    /// Tell a PR why the train passes over it, once per head and reason.
    fn notify_skip(
        &mut self,
        number: u64,
        head: &str,
        notice: eligibility::Notice,
    ) -> Result<(), RunError> {
        if self.dry_run {
            return Ok(());
        }
        let marker = format!("<!-- merge-train-skip {} {head} -->", notice.key());
        let seen = match self.host.pr_comments(number) {
            Ok(comments) => comments,
            Err(_) => {
                self.host.log(&format!(
                    "PR #{number}: could not read its comments; skip notice not posted"
                ));
                return Ok(());
            }
        };
        if seen.iter().any(|body| body.contains(&marker)) {
            return Ok(());
        }
        let short: String = head.chars().take(9).collect();
        let body = format!(
            "{marker}\nThe merge train is skipping this PR at {short}: {}\n\nIt stays queued and boards once that is fixed.",
            notice.message(&self.cfg.remote, &self.cfg.base)
        );
        if self.host.pr_comment(number, &body).is_err() {
            self.host
                .log(&format!("PR #{number}: could not post the skip notice"));
        }
        Ok(())
    }

    fn remove_pending(&mut self, number: u64) {
        self.pending.retain(|n| *n != number);
    }

    /// A PR that did not merge into the train. One that fits the default
    /// branch but clashes with a PR ahead of it waits for the next train,
    /// which is built on a default branch that holds the PR it clashed with,
    /// or that PR failed and left the queue. Only a PR that clashes with the
    /// default branch itself needs its author, so only that one is labelled.
    fn leave_out(
        &mut self,
        number: u64,
        head: &str,
        others: bool,
        git_said: &str,
    ) -> Result<(), RunError> {
        let base = self.cfg.base.clone();
        let files = match self.host.try_merge_onto_base(head)? {
            TrialMerge::Clean if others => {
                self.host.log(&format!(
                    "PR #{number}: conflicts with a PR ahead of it in this train but not with {base}; leaving it queued for the next train"
                ));
                return Ok(());
            }
            // No clash with the default branch and no PR ahead of it: git
            // failed for another reason, which is not the PR's fault.
            TrialMerge::Clean => {
                return Err(RunError(format!(
                    "PR #{number} merges cleanly into {base}, but git could not make the merge commit (is the commit signing key available?): {git_said}"
                )));
            }
            TrialMerge::Conflict(files) => files,
        };
        self.host.log(&format!(
            "PR #{number}: merge conflict with {base}; labelling {CONFLICT_LABEL}"
        ));
        let file_list = format::file_list(&files);
        self.host.add_label(number, CONFLICT_LABEL)?;
        self.host.pr_comment(
            number,
            &format!(
                "The merge train could not merge this PR into `{base}` (conflict{file_list}). Merge `{base}` into it, resolve the conflict and remove the `{CONFLICT_LABEL}` label to queue it again."
            ),
        )?;
        self.remove_pending(number);
        Ok(())
    }

    /// Merge each requested PR onto the base. Returns the PRs that merged;
    /// `leave_out` deals with the ones that did not.
    fn build_train(&mut self, requested: &[u64]) -> Result<Vec<u64>, RunError> {
        let mut built = Vec::new();
        let base_sha = self.host.remote_tracking(&self.cfg.base)?.ok_or_else(|| {
            RunError(format!(
                "{}/{} does not exist",
                self.cfg.remote, self.cfg.base
            ))
        })?;
        self.train_base = base_sha;
        self.host.checkout_detached_remote(&self.cfg.base)?;

        for &number in requested {
            let info = self.info(number)?;
            let message = format!("Merge PR #{number}: {}", info.title);
            match self.host.merge_pr(&info.head, &message)? {
                Ok(()) => built.push(number),
                Err(git_said) => {
                    self.leave_out(number, &info.head, !built.is_empty(), &git_said)?;
                }
            }
        }
        self.train_head = self.host.head_sha()?;
        Ok(built)
    }

    fn base_moved(&mut self) -> HostResult<bool> {
        Ok(match self.host.ls_remote(&self.cfg.base)? {
            Some(sha) => sha != self.train_base,
            None => false,
        })
    }

    fn train_branch_moved(&mut self) -> HostResult<bool> {
        let sha = self.host.ls_remote(&self.cfg.train_branch)?;
        Ok(sha.as_deref() != Some(self.train_head.as_str()))
    }

    fn wait_for_train_checks(&mut self, sha: &str) -> Result<Wait, RunError> {
        let start = self.host.now_secs();
        let register_deadline = start.saturating_add(self.cfg.checks_register_timeout);
        let ci_deadline = start.saturating_add(self.cfg.ci_timeout);
        loop {
            let runs = self.host.check_runs(sha)?;
            let state =
                checks::train_state(&runs, &self.cfg.required_checks, &self.cfg.train_must_run);
            if state == ChecksState::Ok {
                return Ok(Wait::Ok);
            }
            // A result against an old base is stale either way.
            if self.base_moved()? {
                return Ok(Wait::BaseMoved);
            }
            match state {
                ChecksState::Failing => return Ok(Wait::Failing),
                ChecksState::None => {
                    if self.host.now_secs() >= register_deadline {
                        return Err(RunError(format!(
                            "no checks registered on the train ({sha}) within {}s, or a named one is missing",
                            self.cfg.checks_register_timeout
                        )));
                    }
                }
                ChecksState::Pending => {
                    if self.host.now_secs() >= ci_deadline {
                        return Err(RunError(format!(
                            "timed out waiting for checks on the train ({sha}) after {}s",
                            self.cfg.ci_timeout
                        )));
                    }
                }
                ChecksState::Ok => {}
            }
            self.host.sleep(self.cfg.poll_interval);
        }
    }

    fn test_train(&mut self) -> Result<Tested, RunError> {
        let hash_list = format::hash_list(&self.built);
        let title = format::train_title(&self.built);
        let members: Vec<(u64, String)> = self
            .built
            .iter()
            .map(|n| Ok((*n, self.info(*n)?.title)))
            .collect::<Result<_, RunError>>()?;
        let body = format::train_body(
            &members
                .iter()
                .map(|(n, t)| (*n, t.as_str()))
                .collect::<Vec<_>>(),
        );

        self.host.push_train(&self.cfg.train_branch)?;

        self.train_pr = match self.host.find_open_pr_by_head(&self.cfg.train_branch)? {
            Some(number) => {
                self.host.edit_pr(number, &title, &body)?;
                number
            }
            None => self.host.create_pr(&self.cfg.train_branch, &title, &body)?,
        };
        self.train_pr_url = self.host.pr_url(self.train_pr)?;

        for number in self.built.clone() {
            if !self.joined.insert(number) {
                continue;
            }
            self.host.pr_comment(
                number,
                &format!(
                    "In merge train #{} with {hash_list}. CI: {}",
                    self.train_pr, self.train_pr_url
                ),
            )?;
        }

        let head = self.train_head.clone();
        let mut result = self.wait_for_train_checks(&head)?;
        if result == Wait::Failing && self.train_branch_moved()? {
            return Ok(Tested::Moved);
        }
        if result == Wait::BaseMoved {
            return Ok(Tested::BaseMoved);
        }
        // Only a PR alone in its train gets a second try: its failure is about to
        // take it out of the queue. A longer train is halved instead, which
        // costs no more than a rerun when the failure was a flake, and saves
        // one whole CI run when it was not.
        if result == Wait::Failing && self.built.len() == 1 {
            self.host.log(&format!(
                "train #{} failed on first attempt ({head}); rerunning failed workflows once",
                self.train_pr
            ));
            for run_id in self.host.failed_run_ids(&head)? {
                self.host
                    .log(&format!("rerunning failed workflow run {run_id}"));
                self.host.rerun_failed(run_id)?;
            }
            result = self.wait_for_train_checks(&head)?;
            if result == Wait::Failing && self.train_branch_moved()? {
                return Ok(Tested::Moved);
            }
        }
        Ok(match result {
            Wait::Ok => Tested::Ok,
            Wait::BaseMoved => Tested::BaseMoved,
            Wait::Failing => Tested::Failing,
        })
    }

    fn land_train(&mut self) -> Result<(), RunError> {
        let base = self.cfg.base.clone();
        let head = self.train_head.clone();
        if let Err(push_err) = self.host.push_land(&head, &base)? {
            let space_list = format::space_hash_list(&self.built);
            let msg = format!(
                "direct push to {base} was rejected — likely branch protection requires a pull request\n  fallback, only with the user's OK (decision git/0003): gh pr merge <n> --merge for each PR in train order: {space_list}\n  never --rebase (lands unsigned) or --squash"
            );
            if !push_err.is_empty() {
                self.host.log_err(&push_err);
            }
            // The failure is reported either way; a lost comment must not hide it.
            let _ = self
                .host
                .pr_comment(self.train_pr, &format!("error: {msg}"));
            return Err(RunError(msg));
        }

        let remote_sha = self.host.ls_remote(&base)?;
        if remote_sha.as_deref() != Some(head.as_str()) {
            return Err(RunError(format!(
                "push exited 0 but {base} is not {head} (got {})",
                remote_sha.as_deref().unwrap_or("<empty>")
            )));
        }

        let short = self.host.short_sha(&head)?;
        for number in self.built.clone() {
            let landed = self.info(number)?;
            let branch = landed.branch;
            // The base already holds the PR, so clean-up failures only log.
            if self
                .host
                .pr_comment(
                    number,
                    &format!("Merged in train #{} at `{short}`.", self.train_pr),
                )
                .is_err()
            {
                self.host
                    .log(&format!("PR #{number}: could not post the landed comment"));
            }
            if self.host.remove_label(number, READY_LABEL).is_err() {
                self.host
                    .log(&format!("PR #{number}: could not remove {READY_LABEL}"));
            }

            let children = match self.host.open_prs_with_base(&branch) {
                Ok(children) => children,
                Err(err) => {
                    self.log_kept_branch(number, &branch, &err);
                    continue;
                }
            };
            for child in children {
                self.host.log(&format!(
                    "PR #{child}: retargeting base from {branch} to {base}"
                ));
                if self.host.set_base(child, &base).is_err() {
                    self.host
                        .log(&format!("PR #{child}: could not retarget to {base}"));
                }
            }

            let left = match self.host.open_prs_with_base(&branch) {
                Ok(left) => left,
                Err(err) => {
                    self.log_kept_branch(number, &branch, &err);
                    continue;
                }
            };
            if left.is_empty() {
                if self
                    .host
                    .delete_remote_branch(&branch, Some(&landed.head))
                    .is_err()
                {
                    self.host.log(&format!(
                        "PR #{number}: could not delete {}/{branch} (already gone, or pushed since it was built?)",
                        self.cfg.remote
                    ));
                }
            } else {
                let left_list = left
                    .iter()
                    .map(u64::to_string)
                    .collect::<Vec<_>>()
                    .join(" ");
                self.host.log(&format!(
                    "PR #{number}: keeping branch {branch} (still base of open PRs: {left_list})"
                ));
            }
        }

        if self
            .host
            .delete_remote_branch(&self.cfg.train_branch, None)
            .is_err()
        {
            self.host.log(&format!(
                "could not delete {}/{}",
                self.cfg.remote, self.cfg.train_branch
            ));
        }

        for number in self.built.clone() {
            self.remove_pending(number);
        }
        Ok(())
    }

    /// Deleting a branch closes the PRs based on it, so it stays unless a
    /// lookup said there are none.
    fn log_kept_branch(&mut self, number: u64, branch: &str, err: &HostError) {
        self.host.log(&format!(
            "PR #{number}: keeping branch {branch} (could not list the PRs based on it: {err})"
        ));
    }

    fn rebuild_limit(&self, rebuilds: u32, why: &str) -> Result<(), RunError> {
        if rebuilds > self.cfg.max_rebuilds {
            return Err(RunError(why.to_owned()));
        }
        Ok(())
    }

    /// The queue again, for a train that must be rebuilt because the base
    /// moved. Its CI starts over in any case, so a PR that became ready since
    /// boards now, and one that has left the queue is dropped. Not for a
    /// halved train: that one is looking for the PR that breaks it.
    fn reread_members(&mut self) -> Result<Vec<u64>, RunError> {
        self.pick_candidates()?;
        Ok(self
            .pending
            .iter()
            .copied()
            .take(self.cfg.batch_max)
            .collect())
    }

    /// Land the first train of `pending`, halving it while it is red. Returns
    /// once every PR of that train has landed or left the queue, or the one
    /// that breaks it is labelled. True when the queue is worth reading again:
    /// a train landed, or PRs are left.
    fn land_pending(&mut self) -> Result<bool, RunError> {
        let mut landed = false;
        let batch_max = self.cfg.batch_max;
        let mut cap = batch_max;
        // The PRs of the red train that is being halved.
        let mut suspects: Vec<u64> = Vec::new();
        while !self.pending.is_empty() {
            let size = cap.min(self.pending.len());
            let mut members: Vec<u64> = self.pending.iter().copied().take(size).collect();
            let mut rebuilds: u32 = 0;
            loop {
                members = self.refresh_members(&members)?;
                if members.is_empty() {
                    break;
                }
                self.built = self.build_train(&members)?;
                self.queue_fresh = false;
                members = self.built.clone();
                if members.is_empty() {
                    break;
                }

                let tested = self.test_train()?;
                match tested {
                    Tested::Ok => {
                        self.host.git_fetch(false)?;
                        let current = self
                            .host
                            .remote_tracking(&self.cfg.base)?
                            .unwrap_or_default();
                        if current != self.train_base {
                            rebuilds = rebuilds.saturating_add(1);
                            self.rebuild_limit(
                                rebuilds,
                                &format!(
                                    "{} moved during CI more than QUEUE_MAX_REBUILDS ({}) times",
                                    self.cfg.base, self.cfg.max_rebuilds
                                ),
                            )?;
                            self.host.log(&format!(
                                "{} moved from {} to {current}; rebuilding train (rebuild {rebuilds}/{})",
                                self.cfg.base, self.train_base, self.cfg.max_rebuilds
                            ));
                            if cap == batch_max {
                                members = self.reread_members()?;
                            }
                            continue;
                        }
                        self.land_train()?;
                        landed = true;
                        // Keep a halved cap after a green half lands: the
                        // culprit is still queued. With no suspect left, the
                        // red train was a flake or it was green all along.
                        suspects.retain(|n| self.pending.contains(n));
                        if suspects.is_empty() {
                            return Ok(true);
                        }
                        break;
                    }
                    Tested::BaseMoved => {
                        rebuilds = rebuilds.saturating_add(1);
                        self.rebuild_limit(
                            rebuilds,
                            &format!(
                                "{} moved during CI more than QUEUE_MAX_REBUILDS ({}) times; the next run starts a fresh train",
                                self.cfg.base, self.cfg.max_rebuilds
                            ),
                        )?;
                        self.host.git_fetch(false)?;
                        let now = self
                            .host
                            .remote_tracking(&self.cfg.base)?
                            .unwrap_or_default();
                        let short = self.host.short_sha(&now)?;
                        self.host.log(&format!(
                            "{} moved to {short} before train #{} finished CI; its result would be stale, so no PR is blamed; rebuilding on the new {} (rebuild {rebuilds}/{})",
                            self.cfg.base, self.train_pr, self.cfg.base, self.cfg.max_rebuilds
                        ));
                        if cap == batch_max {
                            members = self.reread_members()?;
                        }
                        continue;
                    }
                    Tested::Moved => {
                        rebuilds = rebuilds.saturating_add(1);
                        self.rebuild_limit(
                            rebuilds,
                            &format!(
                                "{} was changed outside the train more than QUEUE_MAX_REBUILDS ({}) times; do not push to it or press \"Update branch\" on the train PR",
                                self.cfg.train_branch, self.cfg.max_rebuilds
                            ),
                        )?;
                        self.host.log(&format!(
                            "{} was changed outside the train while CI ran (no longer {}); its CI result does not count against the PRs; rebuilding (rebuild {rebuilds}/{})",
                            self.cfg.train_branch, self.train_head, self.cfg.max_rebuilds
                        ));
                        self.host.git_fetch(false)?;
                        continue;
                    }
                    Tested::Failing => {
                        if let [bad] = members.as_slice() {
                            let bad = *bad;
                            // The author may have pushed while CI ran; then
                            // the red result is for a head that is gone, so
                            // test the new one instead of labelling it.
                            let built_head = self.info(bad)?.head;
                            members = self.refresh_members(&[bad])?;
                            if members.is_empty() {
                                // It left the queue. The queue read covered
                                // only this PR, so the next one still needs
                                // its own refresh: leave queue_fresh false.
                                break;
                            }
                            if self.info(bad)?.head != built_head {
                                rebuilds = rebuilds.saturating_add(1);
                                self.rebuild_limit(
                                    rebuilds,
                                    &format!(
                                        "PR #{bad} was pushed during its train's CI more than QUEUE_MAX_REBUILDS ({}) times",
                                        self.cfg.max_rebuilds
                                    ),
                                )?;
                                // Only this PR boards the rebuild, and its
                                // head was just read.
                                self.queue_fresh = true;
                                continue;
                            }
                            self.host.log(&format!(
                                "PR #{bad}: failed CI alone in train #{}; labelling {FAILED_LABEL}",
                                self.train_pr
                            ));
                            self.host.add_label(bad, FAILED_LABEL)?;
                            self.host.pr_comment(
                                bad,
                                &format!(
                                    "Failed CI alone in merge train #{}: {}. Fix it and remove the `{FAILED_LABEL}` label to queue it again.",
                                    self.train_pr, self.train_pr_url
                                ),
                            )?;
                            self.remove_pending(bad);
                            return Ok(landed || !self.pending.is_empty());
                        } else {
                            if suspects.is_empty() {
                                suspects.clone_from(&members);
                            }
                            cap = (members.len() / 2).max(1);
                            self.host.log(&format!("train red; halving to {cap}"));
                        }
                        break;
                    }
                }
            }
        }
        Ok(landed)
    }
}

#[cfg(test)]
mod tests;
