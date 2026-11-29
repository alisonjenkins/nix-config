# 0003. Fall back to merge commits, never GitHub's rebase

- Status: Accepted
- Date: 2026-11-28

## Context

Decision [0001](0001-merge-by-rebasing-locally-and-pushing.md) kept
`gh pr merge --rebase` as the first fallback when a direct push to the
default branch is rejected. That route lands every commit unsigned.

In the 2026-11-28 sandbox run (`alisonjenkins/gh-stack-sandbox`),
`gh stack merge --merge` (PR #10) made one merge commit signed by GitHub's
web-flow key while the source commits stayed verified. `--rebase` gave
`verified: false`. On 2026-11-28 the repo owner decided to use merge commits
for the fallback from now on.

## Decision

When the direct fast-forward push to the default branch is rejected, fall
back to `--merge` only (`gh pr merge --merge`, or `gh stack merge --merge`
for stacks), with the user's OK. Local rebase plus fast-forward push stays
the first route. Never `--rebase` and never `--squash`.

## Alternatives rejected

- **Keep `--rebase` as the first fallback.** It lands commits unsigned on
  the default branch.
- **`--squash`.** Violates the atomic-commits mandate and also lands
  unsigned.

## Consequences

- History on the default branch gains merge commits when the fallback is
  used; `git revert -m 1` reverts one.
- Source commits stay signed and atomic.

## Evidence

Private sandbox `alisonjenkins/gh-stack-sandbox`, 2026-11-28:

- `gh stack merge --merge` (PR #10): one merge commit signed by GitHub's
  web-flow key (`verified: true`), source commits still `verified: true`.
- `gh stack merge --rebase`: new commits with `verified: false` (reason
  `unsigned`).

## Revisit when

GitHub signs rebase-merged commits.
