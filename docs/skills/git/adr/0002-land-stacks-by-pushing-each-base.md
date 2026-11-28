# 0002. Land a stack by pushing the trunk, then each layer's base

- Status: Accepted
- Date: 2026-11-28

## Context

GitHub's stacked pull requests chain PRs: the bottom PR targets the trunk,
and each PR above it targets the branch below. The `gh stack` CLI
(`github/gh-stack`, 0.3.0) creates, syncs and merges them.

Its merge, `gh stack merge`, is server-side, like `gh pr merge`. Decision
git/0001 already keeps server-side rebase and squash off the default route,
because GitHub cannot sign the commits it builds. A stack needs a route
that keeps the signatures and still marks every PR merged.

GitHub marks a PR merged when its head commit reaches its base branch. A
stack's PRs all have different bases, so one push to the trunk is not
enough.

## Decision

Land a stack with `home/skills/git/scripts/land-stack.sh`, which:

1. Gates on fixups and checks for every layer, as `merge-onto-default.sh`
   does for one PR.
2. Pushes the top layer's head commit to the trunk as a fast-forward. The
   bottom PR reads merged.
3. For each layer above the bottom, in order: waits until the PR below
   reads merged, then pushes this layer's head commit to the branch below
   (its base). That fast-forward marks this PR merged.

No commit is rewritten on GitHub. The trunk ends up with the original,
signed commits.

If the trunk push is rejected, fall back per git/0001's order, with the
user's OK: `gh stack merge <top> --yes --rebase`, then `--merge`. Never
`--squash`.

## Alternatives rejected

- **`gh stack merge --rebase`.** The commits landed unsigned
  (`verified: false`, reason `unsigned`), although GitHub's stacked-PR docs
  say rebasing the stack generates signed commits.
- **Push every base branch at once (one atomic push).** Pushing a layer's
  base while the PR below was still open moved that PR's head, so it
  stayed open instead of merging.
- **Retarget every PR to the trunk, then push.** GitHub rejects
  `gh pr edit --base` inside a stack ("Cannot change the base branch
  because the pull request is part of a stack").
- **Unstack, then merge each PR alone.** It loses the stack view and needs
  one full CI cycle per PR, against a trunk that moves under it.

## Consequences

- Landing is sequential: one push and one merged-state wait per layer.
- Needs push rights to the trunk and to every layer's branch.
- Each step checks the PR's state and base first, so a re-run after a
  partial landing skips the layers already merged.

## Evidence

Private sandbox `alisonjenkins/gh-stack-sandbox`, 2026-11-28, gh-stack
0.3.0, signed commits:

- Pushing the bottom head to `main` marked only the bottom PR merged. The
  PR above kept its base and head.
- Pushing the top head to `main` also marked only the bottom PR merged.
- Stack #8 (PRs #5, #6, #7) landed by the sequential route above: all
  three merged, `main` held the original commits with `verified: true`.
- `gh stack merge --merge` (PR #10): one merge commit by GitHub's
  web-flow key, `verified: true`; source commits still `verified: true`.
- `gh stack merge --rebase`: new commits, `verified: false`.

GitHub docs: [about stacked pull requests](https://docs.github.com/en/pull-requests/get-started/about-stacked-prs).

## Revisit when

`gh stack merge --rebase` lands signed commits, or GitHub marks a whole
stack merged when its top commit reaches the trunk.
