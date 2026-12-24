# 0007. Start trains within minutes of a PR being ready

- Status: Accepted
- Date: 2026-11-30
- Amends: [0006](0006-run-the-nix-config-train-on-the-home-cluster.md) (schedule)

## Context

On 2026-11-30 a PR took a median of about 16 minutes from `queue:ready` to
main (10 to 32 over trains #1187 to #1211). Train CI was about 7.5 minutes of
that. Most of the rest was idle: a run ends when its train lands, and the
next starts at the next 15-minute tick. PR #1208, a fix for a broken
ali-desktop, was labelled 3 seconds after the 19:30 run read the queue, so
it waited for 19:45 although the train was idle from 19:38.

## Decision

- **Read the queue again after landing.** When a pass lands a train,
  `merge-train.sh` picks candidates again and runs another pass while
  passes remain, so an eligible PR that became ready during CI boards a
  train in the same run, after any trains the current pass already chose. A PR that
  becomes ready during the last pass waits for the next run. A pass that
  lands nothing ends the run. `QUEUE_MAX_PASSES` (default 5) bounds one
  run; 1 restores the old single pass.
  Since 2026-12-24 a pass of the Rust train is one train (plus its halves
  when it is red) instead of every PR ready at its start. With about 30
  photon PRs queued, a PR that became ready had to wait for all of them.
- **Run every minute, and look at CI every 10 s** (2026-12-22; every 2
  minutes and 30 s before). Measured trains landed 18 to 33 s after their CI
  passed, and a newly ready PR waited up to 2 minutes for a run. An idle run
  takes 3 to 7 s, so three repositories every minute stay within GitHub's
  5,000 requests an hour. The paragraph below records the first step.
- **Run every 2 minutes.** The ali-desktop timers' default becomes every 2
  minutes here. The nix-config CronJob's schedule lives in home-cluster and
  stays every 15 minutes until home-cluster #1943 is deployed. A run with nothing
  eligible makes a handful of GitHub API reads and exits;
  `concurrencyPolicy: Forbid` (CronJob) and the flock (timer) still allow
  one run at a time.
- **Skip a PR already on main.** A ready PR whose head is an ancestor of
  main is skipped, so a later pass cannot land it twice before GitHub marks
  it merged.

## Alternatives rejected

- **A webhook into the cluster on `labeled`.** Starts within seconds, but
  adds an internet-facing endpoint on the home cluster to save at most two
  minutes.
- **Speculative or parallel trains.** Trains on 2026-11-30 were one or two
  PRs and the train was idle most of the time; latency, not throughput, was
  the problem.

## Consequences

- About 1,440 runs a day per timer (720 at every 2 minutes) instead of 96.
  Each idle run is a fetch and a few
  API reads, far inside the token's 5,000 requests an hour.
- A run can last up to five passes (each one or more trains); the 4-hour
  job deadline still applies.

## Evidence

- `home/skills/git/scripts/tests/merge-train.bats` 56 to 60. A hand mutation
  run over the new guards (re-read, pass limit, landed counter, ancestor
  skip, option check) killed every mutant.
