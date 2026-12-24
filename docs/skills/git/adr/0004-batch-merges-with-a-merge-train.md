# 0004. Batch merges with a local merge train

- Status: Accepted (where the nix-config train runs: amended by [0006](0006-run-the-nix-config-train-on-the-home-cluster.md))
- Date: 2026-11-28

## Context

Landing PRs one at a time through
[0001](0001-merge-by-rebasing-locally-and-pushing.md)'s rebase-then-push
route causes a rebase cascade. Every landing moves the default branch, so
every other open PR is rebased and its CI runs again. On repos with one
saturated CI node (pharos, elementium) that rerun is the bottleneck.

GitHub's native merge queue batches PRs, but it is only available on
organisation-owned repos. On a user-owned repo the ruleset API returns 422
(seen on elementium on 2026-11-28). Every repo here is user-owned.

Open-source batching queues were checked on 2026-11-28. Prow Tide and Zuul
batch, but both need their own CI system. rust-lang/bors is serial. Kodiak
does not batch. bors-ng was archived in 2024 and the Mergify engine closed
in 2022. Photon already runs a single-PR queue script
(`scripts/merge-queue.sh` in elementium) on a local timer.

Signatures must survive ([0003](0003-fall-back-to-merge-commits.md)).
GitHub-side rebase merges land commits unsigned.

The repo owner approved the plan on 2026-11-28.

## Decision

Land PRs through a local merge train, `scripts/merge-train.sh`, run by a
home-manager systemd timer on ali-desktop only.

One run:

1. Picks open PRs on the default branch that carry `queue:ready`, oldest
   first, up to `QUEUE_BATCH_MAX` (default 8). A PR must be authorised by
   the repo owner ([0005](0005-merge-train-requires-owner-authorisation.md)),
   not a draft, not from a fork, green on its head, free of fixup commits
   and signed. It must not carry `queue:hold`,
   `queue:conflict` or `queue:failed`.
2. Merges each head into `queue/train` with `git merge --no-ff`. The merge
   commits are signed locally. No PR commit is rewritten.
3. Pushes the train and tests it once, through one train PR from
   `queue/train` to the default branch. On nix-config that PR's required
   flake-check is the only run.
4. On green, fast-forwards the default branch to the tested train head.
   GitHub marks every member PR merged, because its head is now an
   ancestor of the default branch.
5. On red, halves the batch. A PR alone in its train gets its failed jobs
   rerun once; if it fails again it gets `queue:failed` and a comment with
   the run link. (Until 2026-12-24 every red train was rerun before it was
   halved. On photon all 10 of those reruns in one night failed again and
   cost about 110 minutes. The bash script still reruns first.)

A PR that conflicts with the default branch gets `queue:conflict` and is
dropped from the train, and the comment names the conflicting files. A PR
that merges into the default branch alone but clashes with a PR ahead of it
in the same train is left out of that train and stays queued: the next
train starts on a default branch that holds the PR it clashed with, or that
PR has left the queue. Only if it then conflicts with the new default
branch does it get `queue:conflict`. If the default branch moves while CI
runs, the train is rebuilt on the new tip.

Each member PR gets a comment when it joins a train, when it is dropped
(with the reason) and when it lands (with the SHA). After landing, the
script removes `queue:ready` and deletes the PR's remote branch, unless
another open PR uses it as its base. Children are retargeted to the default
branch first.

### Work-safety guards

The script merges PRs without a person watching, so it refuses to run
unless every guard passes:

1. The repo is in the `QUEUE_ALLOWED_REPOS` allowlist, set in nix config.
2. The repo owner is `alisonjenkins`. This is a constant, not a setting.
3. A PR joins only with the `queue:ready` label. Nothing is opted in by
   default. Since 2026-11-30 the label alone is not enough: the owner must
   have applied it, and an outsider's PR needs her approval on its head
   ([0005](0005-merge-train-requires-owner-authorisation.md)).
4. The timer is only enabled on ali-desktop, one instance per repo.
5. Agents never run `merge-train.sh` unless the user names it in that
   session. It is not a merge route in the git skill. Without the timer
   and the label, the script lands nothing.

## Alternatives rejected

- **GitHub merge queue.** Organisation-owned repos only.
- **Mergify, Trunk, Graphite, Aviator.** Hosted services with write
  access to the repos. Paid tiers for some, and not open source.
- **Prow Tide or Zuul.** Batching needs their own CI jobs; heavy to run
  for a handful of personal repos.
- **bors (rust-lang).** Serial; batching only through manual rollups.
- **Keep Photon's single-PR queue.** It still runs CI once per PR, which
  is the cost this decision removes.
- **Run CI on push to `queue/**` instead of a train PR.** nix-config's
  required flake-check runs on pull requests, so a branch push would
  duplicate the run.

## Consequences

- One CI run lands up to eight PRs when they are all green.
- History gains one merge commit per PR. `git revert -m 1` reverts one PR.
- PR commits keep their signatures. Train merge commits are signed by the
  local key.
- A stack lands layer by layer across trains. Only PRs based on the
  default branch join a train. After a layer lands, its children are
  retargeted and join a later train.
- A red train costs extra runs while it bisects. A flaky job costs one
  split, or one rerun when the PR was alone.
- Rebasing other local branches after a train lands stays a skill rule
  (rebase at the start of work), not something the script does.
- If branch protection rejects the direct push, the script stops and
  prints the `--merge` fallback from 0003. That fallback needs the user's
  OK.

## Rollout

1. elementium first. Log batch size, CI time and result per train, and
   tune `QUEUE_BATCH_MAX`.
2. pharos next.
3. nix-config last.

On 2026-11-28 the repo owner asked for nix-config to go first. Its train
runs on ali-desktop from `/home/ali/git/merge-trains/nix-config` and gates
on `flake-check` and `cve-scan`. The nightly flake.lock PRs and Renovate
keep their own auto-merge: their commits are unsigned, so the train's
signature guard would skip them.

Photon's `scripts/merge-queue.sh` keeps running on elementium for one week
alongside, then is retired.

## Revisit when

- GitHub offers merge queues on user-owned repos.
- A repo moves to an organisation.
- Bisection on red trains costs more CI time than the batching saves.
