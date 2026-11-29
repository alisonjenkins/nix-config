# Stacked PRs (`gh stack`)

A stack is a chain of PRs, each based on the branch below it. The bottom
PR targets the default branch (the trunk). GitHub shows the chain on every
PR and checks each layer against the trunk's protection rules.

Use a stack when one change has several dependent concerns that review
better apart (schema, then API, then UI). One concern per layer. Atomic
commits inside each layer, as for any PR.

Needs the `gh-stack` extension, 0.3.0 or later (`gh stack --version`).
Nothing to enable per repo. No forks: every branch lives in one repo.

## Never let it prompt

`gh stack` opens prompts or a full-screen TUI when stdout is a terminal,
and an agent session then hangs. Always use the non-interactive form.

| Run | Never bare |
|---|---|
| `gh stack init <branch>...` | `gh stack init` |
| `gh stack add <branch>` | `gh stack add` |
| `gh stack submit --auto` | `gh stack submit` |
| `gh stack view --json` | `gh stack view` |
| `gh stack checkout <branch-or-pr>` | `gh stack checkout` |
| `gh stack up` / `down` / `top` / `bottom` | `gh stack switch` |
| — | `gh stack modify` (TUI only) |

More than one remote: pass `--remote origin` to `push`, `submit`, `sync`,
`rebase` and `link`, unless `remote.pushDefault` is set.

## Build a stack

Create the stack before writing code, so each concern starts on its own
layer. Splitting a finished branch later is far harder.

```bash
gh stack init schema           # first layer, branched from the trunk
git add … && git commit …      # schema commits only
gh stack add api               # next layer, branched from schema
git add … && git commit …
gh stack submit --auto         # push all layers, open draft PRs
gh stack view --json           # confirm: .branches[] has .pr.number each
```

`submit --auto --open` opens them ready for review instead of as drafts.
An existing chain of branches is adopted with `gh stack init a b c`.

## Change a lower layer

Edit the layer that owns the change, never the top. Fixup commits follow
[pr-workflow.md](pr-workflow.md) as usual, on the owning layer.

```bash
gh stack checkout schema       # the owning layer
git commit --fixup=<sha> -- …
gh stack rebase --upstack      # replay every layer above onto it
gh stack push                  # atomic force-with-lease of all layers
gh stack top
```

`gh stack rebase` and `gh stack sync` rebase locally, so the rewritten
commits are signed by your key. Before landing, autosquash each layer and
re-run `gh stack rebase --upstack` and `gh stack push`.

## Stay in sync

`gh stack sync` fetches, rebases the stack onto the trunk, pushes and
refreshes PR state. Add `--prune` to delete local branches of merged PRs.
If local and remote have diverged it prints both chains, changes nothing
and still exits 0 with "Sync aborted": read its output, do not assume
success.

| Exit | Meaning | Do |
|---|---|---|
| 2 | not in a stack | `gh stack checkout <branch>` or `init` |
| 3 | rebase conflict | resolve, `git add`, `gh stack rebase --continue` (or `--abort`) |
| 4 | GitHub API failed | retry with backoff |
| 6 | target ambiguous | pass a PR number instead of a name |
| 7 | rebase in progress | finish or abort it first |
| 8 | another `gh stack` holds the lock | wait, retry |
| 9 | stacks unavailable for this repo | e.g. a fork; use separate PRs |

## Land a stack

Same mandate as any PR: keep the signatures, never squash
(decision git/0002). Run `scripts/land-stack.sh` from any layer:

```bash
scripts/land-stack.sh                    # the whole stack
scripts/land-stack.sh --through api      # api and every layer below it
```

It checks every layer for fixups, rebases the stack onto the trunk if
needed, waits for checks on every layer, then pushes the top commit to the
trunk. GitHub marks only the bottom PR merged by that push, so the script
then pushes each layer's head onto the branch below it, one at a time, and
waits for each PR to read merged. Nothing is rewritten on GitHub.
CI waits take minutes: run it in the background.

If the trunk push is rejected, the script stops and prints the fallback.
Ask the user before using it:

1. `gh stack merge <top-pr> --yes --merge`: the original commits keep their
   signatures, under a merge commit signed by GitHub.
2. Never `--rebase` (lands unsigned) or `--squash`.

Never `gh pr merge` on a stacked PR; it cannot merge a stack. Never
`gh pr edit --base` either; GitHub rejects base changes inside a stack.
With a merge queue on the trunk, `gh stack merge` queues the stack and the
queue picks the method; tell the user, since the method flag is ignored.

Afterwards, `gh stack sync --prune` cleans the local branches.
