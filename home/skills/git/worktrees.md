# Worktrees

Use a worktree when feature work needs isolation from the current checkout:
long-running changes, anything that would otherwise force you to stash, or
parallel agent sessions on the same repo.

Spec and design work counts: a spec-kit (`/speckit-*`) or design-doc branch
goes in its own worktree too, never on the main checkout.

**When your work lands, remove the worktree and local branch you made, in the
same turn and without asking.** Leftovers have filled the disk. Run the
[checks for one branch](#one-branch-at-a-time) first, and ask only if
something would be lost.

## Native tool first

Check for a native worktree tool before running raw `git worktree` commands —
an `EnterWorktree`/`ExitWorktree` tool, a `/worktree` command, or similar, if
your environment has one. It handles directory placement, branch creation,
and cleanup, and the harness can track state it creates that a manual `git
worktree add` leaves invisible to it. Fall back to the commands below only
when no native tool is available.

```
git worktree list
git worktree add ../<repo>-<feature> -b <feature>
git worktree remove ../<repo>-<feature>
```

## The trap

Inside a worktree session, editing a file by its **main-repo absolute path**
silently edits the wrong checkout. Every read and write must target the
worktree path. Confirm with `git rev-parse --show-toplevel` before the first
edit of a session and use paths relative to that.

It's easy to fall into: exploration hands back main-repo absolute paths, and
reusing one for an edit lands outside the worktree, while shell commands with
relative paths hit the worktree. Result: split-brain, some changes in each
checkout.

Recover by copying the wrongly-edited file into the worktree and reverting the
original:

```
cp <main>/path/to/file <worktree>/path/to/file
git -C <main> checkout -- path/to/file
```

Then check both trees are as you expect with `git -C <main> status` and
`git -C <worktree> status` before continuing.

## Guards in a worktree session

Some harnesses refuse any command they cannot prove stays inside the worktree. The refusals
cost retries, so route around them the first time:

- Run plain, separate git commands from the worktree; compound commands and `git -C` are refused.
- A long `gh pr create --body "..."` or `gh pr edit` can be refused: write the body to a file
  in the scratchpad and pass `--body-file`.
- A command that mixes a path containing `git`, a pipe, a heredoc or `$(...)` can be refused
  as git. Put it in a script file and run `bash <script>`.
- Nix: use `path:<worktree>#...` flake refs; `nix eval --expr` strings are refused.
- To reword a commit already pushed on an open PR: `git commit --allow-empty -F <msg>` where
  the first line of `<msg>` is `amend! <original subject>`, then a blank line, then the full new
  message. Then `GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash origin/<default>` and
  `git push --force-with-lease`. `fixup!` commits for the same target fold in the same pass.

## Housekeeping

- One worktree per branch; `git worktree prune` after deleting directories by
  hand.
- Worktrees share the object store but **not** untracked files, build outputs,
  or `.env` files. Anything ignored must be recreated in the new tree. Build
  outputs make each one cost up to gigabytes, so do not keep a finished one.

## Cleaning up landed branches

`worktree-tidy` finds worktrees and local branches whose work is already in the
default branch. It is installed on the desktop only, so check with
`command -v worktree-tidy`. There a daily timer also removes landed entries
that sat idle for 48 hours; `tidy-worktrees --list ~/git` previews it.

The steps below cover other sessions' leftovers. For your own branch, use the
[checks for one branch](#one-branch-at-a-time): `--clean` would hold back what
you just used and remove entries that are not yours.

1. `git fetch --prune origin`. The tool compares with the default branch as last
   fetched and never fetches itself.
2. `worktree-tidy [REPO...]` lists and removes nothing. `--all` also lists what
   is kept. `--base REF` is for a repo whose remote is not `origin`.
3. Show the user the "ready" list and get a yes.
4. List again straight before removing. `--clean` works from a fresh list, not
   from the one the user saw, and a worktree can become ready just by sitting
   idle. If anything is new, or the user left something out, protect it (below)
   or ask again.
5. `worktree-tidy --clean REPO` checks each entry once more and removes it.

| Section | Meaning |
|---|---|
| Ready | Every commit is in the default branch, as itself or as an identical patch, so rebased branches count |
| Held back | Landed, but the worktree has changes, hidden edits, ignored files such as `.env`, a lock, a process inside it, or was used in the last 6 hours (`--idle-hours`). Any ignored file it does not know to be build output counts, except a `.claude/settings.local.json` identical to the main folder's |
| Maybe | Commit subjects match but the patches differ, or the branch is new and empty. Read the diff; never delete from this list alone |

- GitHub showing a PR as closed does not mean the work was dropped: a branch
  pushed straight onto the default branch looks the same. Trust the patches.
- To keep something for good: `git worktree lock <path>`, or
  `git config --add worktree-tidy.keep '<branch or path glob>'`.
- Deleted commits are listed in `~/.local/state/worktree-tidy/removed.tsv`.
  `git branch <name> <sha>` brings one back, but only until git's garbage
  collection drops it.
- It never touches remote branches.

### One branch at a time

For your own landed branch, or without the tool. `git fetch origin` first.

1. `git rev-list --count origin/<default>..<branch>` must be above 0. At 0 the
   branch has no commits of its own: it is either merged as it was or brand new.
   Remove it if you know it is yours and merged; otherwise ask.
2. `git cherry origin/<default> <branch>` must succeed, print no line starting
   with `+`, and print as many lines as that count. A merge commit makes them
   differ, so read that diff yourself.
3. `git status --short --ignored` in the worktree must show nothing worth
   keeping. `git worktree remove` deletes ignored files such as `.env` without
   asking.
4. If the branch is not yours, get the user's yes.
5. From the main folder, `git worktree remove <path>` without `--force`, then
   `git branch -D <branch>`.
