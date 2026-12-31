# 0083. Record main's host evaluation on each push

- Status: Accepted
- Date: 2026-12-31

## Context

The CVE scan evaluates every host on its base and on its head. ADR 0074 lets
the base come from an evaluation cache that only the merge train writes. Most
PRs are not based on a train's head (bot PRs merge without the train, and so
do hand merges), so they evaluate the base themselves: 4 of 33 runs
reused it.

## Decision

`.github/workflows/cve-record.yaml` runs `scripts/cve-record.sh` on every
push to main. It writes the same entries as ADR 0074's, keyed by main's tree.
This supersedes ADR 0074's "Only the train writes": the train and pushes to
main write. Everything else in ADR 0074 stands.

- **Trust.** It only evaluates code already on main, so no unmerged PR can
  write an entry this way. ADR 0074's note on jobs that plant entries still
  applies.
- **Only the newest main.** A newer push cancels the run; its tree is the one
  the next PR is based on.
- **Cheap after a train.** A tree the train already recorded is not
  evaluated again; its entries are renewed.

## Alternatives rejected

- **A scan records the base it had to evaluate.** No extra run, and no race
  with the recorder. Not done here: it widens who writes by design, since the
  job runs the PR's code and would write the entry for main's tree.
- **A job in `build-and-cache.yaml`.** It runs only for `flake.lock` pushes,
  and other pushes change the tree too.

## Consequences

- One more run on the shared `home-nix-builder-amd64` runners per push.
- A scan that starts before the recorder has finished misses, as before. A
  replay of 53 past scans against main's push times, counting a hit when the
  scan's evaluation began a given time after the last push: 50 hits if the
  recorder takes 3 minutes from push to entry, 31 at 5 minutes, 22 at 10.
  The recorder's real time is not yet measured. One CI
  scan evaluated 25 hosts on both sides in 163 s, so the 3 minute row is
  plausible when a runner is free.

## Evidence

- `scripts/tests/cve-scan.bats`, the recording tests.

## Revisit when

Recorder runs delay PR checks, or the measured hit rate stays low.
