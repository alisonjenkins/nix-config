# 0008. Decide what has landed by patch, and only remove on request

- Status: Accepted, amended by 0009
- Date: 2026-12-27

## Context

Merged branches and their worktrees pile up. Merging here rebases locally and
pushes (0001) or goes through a merge train (0004), so the commits on the
default branch have new ids and GitHub often shows the PR as closed. Neither
`git branch --merged` nor the PR state finds them. The existing cleaners in
`home/programs/git` do not cover this case.

## Decision

1. A new tool, `worktree-tidy` (`pkgs/worktree-tidy`), answers "has this
   landed?" with `git cherry` against the remote-tracking default branch. Every
   commit must be there, as itself or as an identical patch. A matching subject
   line alone is only reported as "maybe".
2. When a check fails, the answer is "unknown", and unknown is never removed.
3. Listing is the default. `--clean` checks each entry again, writes its commit
   to a log, then removes the worktree without `--force` and the local branch.
   Remote branches are never touched.
4. It is written in Blood, as a trial of that language, and installed on
   `ali-desktop` only. The skill describes a manual check for other machines.

## Consequences

- A branch with a merge commit, or one whose patch changed while landing, stays
  until someone reads its diff.
- Blood is pre-alpha, so an update to it may break the build. The flake check
  runs the tool's tests and shows that before it lands.
- The logged commit can restore a branch only until git garbage-collects it.
