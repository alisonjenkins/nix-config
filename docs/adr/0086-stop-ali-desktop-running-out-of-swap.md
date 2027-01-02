# 0086. Stop ali-desktop running out of swap

- Status: Accepted
- Date: 2027-01-01

## Context

ali-desktop has 60 GiB of RAM and 64 GiB of swap, and swap reached zero on
2027-01-01. The kernel then ran its OOM killer 10 times, killing 19 processes.
From 2026-12-27 to 2027-01-01 nohang sent 97 signals. Three causes were local:

- `/` is a 32G tmpfs. It was 98% full, 29 GiB of that Claude Code scratch
  files in `/tmp/claude-1000`. Processes accounted for only 33 of the 64 GiB
  of swap in use; the rest matches the tmpfs (inferred).
- One rust-analyzer under `lspmux.service` held 35 GiB of RAM and 5 GiB of
  swap. The service's recorded peak was 47 GiB, and it had no limit.
- Only 4 of the 97 signals hit a large process. 84 went to pods of the local
  kind cluster, which score about 1333 for an `oom_score_adj` near 1000 alone.
  A 34 GiB rust-analyzer scored 977.

## Decision

1. `modules.claudeScratch` sets `CLAUDE_CODE_TMPDIR` in Claude Code's user
   settings to `/persistence/claude-tmp`. `/persistence` had 96 GiB free;
   `/home` had 25 GiB and was 98% full.
2. Old session folders are removed at boot only, before logins, when nothing
   in them changed for 3 days. No session is alive then, so a live one cannot
   lose files. Age-based cleaning while running could not tell an idle live
   session from a dead one.
3. `lspmux.service` gets `MemoryHigh=14G`, `MemoryMax=16G`, `MemorySwapMax=4G`
   on this host, so at most 20 GiB of RAM and swap together. At
   the limit systemd stops the service and restarts it after 5 seconds.
4. `modules.nohang.preferLargestProcess` sets `ignore_positive_oom_score_adj`
   and drops the preset's +200 for Firefox preload processes, which would
   otherwise outrank a 20 GiB process.

## Consequences

- Scratch files now survive a reboot and share a filesystem with `/nix`.
  Between boots they only grow: about 6 GiB a day was seen.
- Anything else in `/tmp` is still in RAM.
- An editor loses its language servers when lspmux hits its limit.
- nohang subtracts the whole `oom_score_adj`, but the kernel's score carries
  only two thirds of it. User services (200) therefore need about 12 GiB
  before they outrank an idle system process. A runaway is well past that.
- The kernel's OOM killer still prefers the pods. nohang acts earlier.

## Evidence

`nohang --tasks` against the live processes, run read-only: the old config
picked a postgres pod (badness 1333), the new one picked clamd (672, 1.1 GiB in
swap). A 34 GiB rust-analyzer, logged at 977, scores 777 under the new rules.

## Revisit when

nohang or the kernel still kills small processes first, `/persistence` runs
short of space, or lspmux restarts during normal editing.
