# Merge trains

Some repos land PRs through a batching merge train instead of a person
merging them (decisions [git/0004](../../../docs/skills/git/adr/0004-batch-merges-with-a-merge-train.md),
[git/0006](../../../docs/skills/git/adr/0006-run-the-nix-config-train-on-the-home-cluster.md),
[git/0007](../../../docs/skills/git/adr/0007-start-trains-within-minutes-of-a-pr-being-ready.md)).
If main moves while a train's CI runs, or someone pushes to `queue/train`
(for example "Update branch" on the train PR), the train rebuilds on the
new tip instead of blaming its PRs.
The train picks open PRs labelled `queue:ready`, merges up to eight onto
`queue/train`, tests them once through a train PR and fast-forwards the
default branch to the tested commit. After a train lands, the same run reads
the queue again while it has passes left (`QUEUE_MAX_PASSES`, default 5), so a
PR labelled while CI ran is considered by the next pass, if it meets the
requirements below, without waiting for the next run. A pass is one train, plus
its halves when it is red. PRs board in number order, so a low number that
becomes ready late goes ahead of higher ones already waiting. A PR that becomes
ready during the last pass waits for the next run.

## Which repos, and where the train runs

| Repo | Runs on | Required checks | Logs |
|---|---|---|---|
| `alisonjenkins/nix-config` | `merge-train` CronJob in the home cluster, pinned to home-k8s-master-1, every 15 min (every 2 min once home-cluster #1943 is deployed) | `flake-check`, `cve-scan` | `kubectl -n merge-train logs job/<job>`, or Loki `{namespace="merge-train"}` |
| `alisonjenkins/unstuff` | ali-desktop systemd user timer `merge-train-unstuff` | every reported check | `journalctl --user -u merge-train-unstuff` |
| `alisonjenkins/photon` | ali-desktop systemd user timer `merge-train-photon` | every reported check | `journalctl --user -u merge-train-photon` |

The CronJob lives in home-cluster (`clusters/home-cluster-1/flux-system/merge-train/`,
runbook `docs/merge-train.md` there). Its image is `.#merge-train-image`
from nix-config, so a change to the train reaches the cluster only after the
image is republished and the digest bump lands in home-cluster. The
ali-desktop timers come from `modules.mergeTrain` and run the train from the
current home-manager generation.

Both run the Rust train (`pkgs/merge-train`). `scripts/merge-train.sh` is the
bash train it replaces, kept as the way back
(`modules.mergeTrain.package = null` on ali-desktop, no `MERGE_TRAIN_BIN` in
the image). `scripts/tests/merge-train.bats` runs against both, so a change
to one is made to the other. They differ in two cases: when git cannot make a
merge commit for a reason other than a conflict (a locked signing key), the
Rust train stops with git's error, where the bash one labels the PR
`queue:conflict`; and where every reported check counts, only the Rust train
makes a head with nothing but `skipped` checks wait.

## What a PR needs to join

- `queue:ready`, and none of `queue:hold`, `queue:conflict`, `queue:failed`.
- Authorised by the owner (`scripts/merge-train-gate.sh`, decision
  [git/0005](../../../docs/skills/git/adr/0005-merge-train-requires-owner-authorisation.md)):
  the owner applied the latest `queue:ready` (or Renovate, on its own PR),
  and the PR is the owner's, Renovate's own, or approved by the owner at
  its current head.
- Based on the default branch, not a draft, not from a fork.
- Its required checks green on its head. A check that concluded `skipped`
  or `neutral` counts as passing; a required check that never reported
  keeps the PR waiting. (nix-config's `cve-scan` always reports and skips
  its steps when no scan is needed.) Where every reported check counts, a head
  with only `skipped` checks waits too: the others may not have registered yet.
- No `fixup!`/`squash!`/`amend!` commits, and every commit signed. Commits
  made in a cloud session are unsigned: have a device session re-sign them
  (`git commit -S`, `git rebase --exec 'git commit --amend --no-edit -S'`)
  before the PR can join.

## Rules for agents

- The train is not a merge route you pick. Never run `merge-train.sh`, and
  never add `queue:ready`, unless the user names the merge train in this
  session.
- `queue:conflict` means the PR conflicts with the default branch, and its
  comment lists the files: merge the default branch into the PR, resolve
  it, push and remove the label. If the comment lists no files, the train's
  conflict check itself failed (for example an old git without
  `merge-tree --write-tree`), so merge the default branch into the PR to see
  whether a real conflict exists; if it merges cleanly, just remove the label. A PR that clashes only with another queued
  PR is not labelled; it waits for the next train.
- After fixing a PR labelled `queue:conflict` or `queue:failed`, remove
  that label so the PR queues again (only when the user asked for the PR to
  go through the train).
- A queued PR lands later. When you learn it has merged, remove your worktree
  and local branch ([worktrees.md](worktrees.md#one-branch-at-a-time)).
- Never start a second train for a repo that already has one (for example
  the ali-desktop timer for nix-config while the CronJob runs): both
  force-push `queue/train`.
- To see why a PR is not landing, read its comments first: the train
  comments once per head commit when it skips a PR for failing checks,
  fixup commits or unsigned commits. Other reasons are in the train's
  latest log (table above) alone (`checks state is 'pending'`, branch
  moved, not authorised).
- Work that waits on a queued PR landing (a stacked rebase, a follow-up
  PR) needs a wake: run `gh event listen --resource <pr-url> --event
  com.github.pull_request.state.changed.v1` in the background, or say
  plainly that nothing is watching (decision 0077). A train can take hours.
