# 0006. Run the nix-config merge train as a CronJob on the home cluster

- Status: Accepted (schedule: amended by [0007](0007-start-trains-within-minutes-of-a-pr-being-ready.md))
- Date: 2026-11-30
- Amends: [0004](0004-batch-merges-with-a-merge-train.md) (where the train runs, guard 4)

## Context

[0004](0004-batch-merges-with-a-merge-train.md) runs `merge-train.sh` from
a home-manager systemd user timer on ali-desktop. That ties landing to the
desktop: nothing lands while it is off, asleep, or busy with VR, and the
train signs its merge commits through the 1Password SSH agent, which needs
1Password unlocked.

The train builds nothing. It merges, pushes and polls GitHub, so it needs a
few MB of memory and no CI capacity. home-k8s-master-1 is always on and is
already where the nix-builder runners that test the train live.

## Decision

The nix-config train runs as the `merge-train` CronJob in the home cluster
(home-cluster repo, `clusters/home-cluster-1/flux-system/merge-train/`),
pinned to home-k8s-master-1. The other repos (unstuff, photon) stay on the
ali-desktop timer for now.

- **Code.** The same `merge-train.sh` and helpers, unchanged in behaviour.
  `pkgs/merge-train-image/entrypoint.sh` prepares the checkout and git
  config, then execs it. The image is built with Nix
  (`.#merge-train-image`, `flake-modules/merge-train-image.nix`) and
  published by `.github/workflows/merge-train-image.yaml` to
  `ghcr.io/alisonjenkins/merge-train:<date>_<time>-<sha7>`. home-cluster
  pins tag and digest; Renovate bumps it.
- **Schedule.** Every 15 minutes, `concurrencyPolicy: Forbid`, so one run
  at a time replaces the flock that guarded the timer. A run that outlives
  4 hours is killed; the next run cleans the checkout and starts again.
- **Checkout.** A 2 GiB local-path PVC holds a blobless clone that the job
  reuses between runs.
- **GitHub token.** A fine-grained personal access token for
  `alisonjenkins/nix-config` only, in the SOPS-encrypted Secret
  `merge-train-github`. Permissions: Contents RW (push the train and main,
  delete branches), Pull requests RW (train PR, comments), Issues RW
  (labels), Actions RW (rerun failed jobs), Workflows RW (land PRs that
  change `.github/workflows`; GitHub rejects such pushes without it),
  Commit statuses R, Checks R, Metadata R. Git reads it from the environment
  through a credential helper; it is never written to disk.
- **Signing.** A dedicated SSH key, used only by the train, signs its merge
  commits. Its public half is a signing key on the owner's GitHub account,
  so the merges show as verified. The container sets
  `QUEUE_REQUIRE_SIGNED=true`, so the "every PR commit is signed" guard no
  longer depends on `commit.gpgsign` being set.
- **Isolation.** Own namespace with the restricted Pod Security profile, no
  service-account token, read-only root filesystem, non-root uid 10000, and
  a CiliumNetworkPolicy that allows egress to DNS, `github.com` and
  `api.github.com` only.

Guard 4 of 0004 becomes: one train instance per repo. The nix-config entry
is removed from ali-desktop's `modules.mergeTrain.repos` before the CronJob
is unsuspended, because two trains on one repo would force-push each
other's `queue/train`.

## Alternatives rejected

- **A GitHub App instead of a token.** Installation tokens last one hour
  and a train can wait three hours on CI, so the script would need token
  refresh. Worth revisiting if more repos move.
- **An emptyDir checkout.** Every run, every 15 minutes, would re-clone
  the repo.
- **A generic image with `nix run` at start.** Pulls an unpinned closure on
  every run and needs the Nix daemon in the pod.
- **Unsigned train merges.** main has no signature rule, but signed merges
  keep `git log --show-signature` meaningful and match 0003.

## Consequences

- Landing no longer depends on ali-desktop or 1Password being unlocked.
- Rotating the token or the signing key is a home-cluster Secret change
  (see `docs/merge-train.md` there).
- The image follows nixpkgs: every flake.lock bump republishes it and
  Renovate rolls the digest.
- Run logs are pod logs in the `merge-train` namespace (and Loki), not the
  ali-desktop journal.

## Revisit when

- unstuff and photon should also leave ali-desktop: add one CronJob per
  repo, each with its own token.
- GitHub offers merge queues on user-owned repos.
