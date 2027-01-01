# 0009. Remove your own landed worktree without asking

- Status: Accepted
- Date: 2026-12-31

Amends 0008, decision 3.

## Context

0008 kept every removal behind the user's yes. The user then had to ask for
each clean-up, and worktrees filled the disk. Sessions were usually still
running when their work landed, but no step told them to clean up.

## Decision

1. A session removes the worktree and local branch it made as soon as the work
   has landed, in the same turn, without asking. The checks in `worktrees.md`
   for one branch must pass first. It asks only if something would be lost.
2. Entries made by other sessions still need the user's yes, unless the daily
   timer removes them (repo ADR 0081).
3. Remote branches are still never touched, and `--force` is still never used.

## Consequences

- The always-loaded git mandate carries the rule, because the skill text is
  usually read when a worktree is made, not when its work lands.
- A PR that lands after its session has ended is left to the timer.
