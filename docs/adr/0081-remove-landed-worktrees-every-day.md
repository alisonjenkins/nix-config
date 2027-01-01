# 0081. Remove landed worktrees every day

- Status: Accepted
- Date: 2026-12-31

## Context

Agent sessions leave worktrees and branches behind after their work lands.
Together the worktrees under `~/git` on ali-desktop held about 32 GiB on
2026-12-31, and this repo alone had 121 linked ones.

Of 14 landed branches here, 12 had a session still working after the merge,
and it still left the branch or the worktree. Nothing told it to clean up at
that point, and the git skill asked for the user's yes before each removal.

Claude Code's own clean-up only covers worktrees it made itself. A SessionEnd
hook has 1.5 seconds, and the merge often lands after the session has ended.

## Decision

1. `modules.worktreeTidy` runs `worktree-tidy --clean` once a day, as a user
   timer, over every repo under `~/git` that has linked worktrees. It fetches
   `origin` first. ali-desktop turns it on.
2. An entry goes only when `worktree-tidy` calls it ready: every commit is on
   the default branch, and the worktree holds no changes, unknown ignored
   files, lock or running process. The timer waits for 48 idle hours, not 6.
3. A `.claude/settings.local.json` identical to the main folder's copy no
   longer holds a worktree back. Claude Code puts that copy there itself.
4. Sessions remove their own worktree when their work lands
   (`docs/skills/git/adr/0009`). The timer catches what they miss.

## Consequences

- Removal happens without a question. Each removed branch and its commit is
  logged in `~/.local/state/worktree-tidy/removed.tsv`, and
  `git branch <name> <sha>` restores it until git's garbage collection runs.
- Unlanded work stays, including branches that never had a PR. That is most of
  this repo's pile, and it still needs a person to decide.
- Repos without an `origin` remote are skipped, and so are repos that have
  stale branches but no linked worktree. Run `worktree-tidy` there by hand.
- `git worktree lock <path>` or `git config --add worktree-tidy.keep '<glob>'`
  protects an entry in one repo. `modules.worktreeTidy.keep` does it in every
  repo, for worktrees that look landed but are still wanted, such as a build
  folder parked on a commit of main. `tidy-worktrees --list ~/git` previews a
  run.
