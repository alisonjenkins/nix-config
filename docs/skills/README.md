# Skill decision records

Per-skill ADRs: why a rule in one skill under `home/skills/` is the way it
is. Collection-wide decisions live in [`../adr/`](../adr/README.md), under
Skills. The layout is set by
[ADR 0064](../adr/0064-keep-skill-adrs-at-two-levels.md).

Each skill numbers its own records from 0001 and uses the template in
[`../adr/README.md`](../adr/README.md#template). A skill cites a record as
"(decision <skill>/NNNN)". Supersede a record; never edit it to change
history.

## ci

| # | Decision | Status |
|---|---|---|
| [0001](ci/adr/0001-ci-skill-and-ci-audit-command.md) | A ci skill for pipeline design, and /ci-audit to apply it | Accepted |

## git

| # | Decision | Status |
|---|---|---|
| [0001](git/adr/0001-merge-by-rebasing-locally-and-pushing.md) | Merge by rebasing locally and pushing, not with GitHub's rebase | Accepted |
| [0002](git/adr/0002-land-stacks-by-pushing-each-base.md) | Land a stack by pushing the trunk, then each layer's base | Accepted |
| [0003](git/adr/0003-fall-back-to-merge-commits.md) | Fall back to merge commits, never GitHub's rebase | Accepted |
| [0004](git/adr/0004-batch-merges-with-a-merge-train.md) | Batch merges with a local merge train | Accepted |
| [0005](git/adr/0005-merge-train-requires-owner-authorisation.md) | The merge train lands only PRs the owner authorised | Accepted |
| [0006](git/adr/0006-run-the-nix-config-train-on-the-home-cluster.md) | Run the nix-config merge train as a CronJob on the home cluster | Accepted |
| [0007](git/adr/0007-start-trains-within-minutes-of-a-pr-being-ready.md) | Start trains within minutes of a PR being ready | Accepted |

## nix

| # | Decision | Status |
|---|---|---|
| [0001](nix/adr/0001-detect-input-system-and-gate-tack.md) | A nix family skill whose inputs workflow detects flake.lock or tack before acting | Accepted |

## optimisation

| # | Decision | Status |
|---|---|---|
| [0001](optimisation/adr/0001-give-performance-work-its-own-family.md) | Give performance work its own family, measured first | Accepted |

## programming

| # | Decision | Status |
|---|---|---|
| [0001](programming/adr/0001-derive-the-dev-shell-from-the-package.md) | Derive the dev shell from the package, not a second input list | Accepted |
| [0002](programming/adr/0002-keep-the-blood-entry-thin.md) | Keep the Blood entries thin and send readers to `blood guide` | Accepted |
| [0003](programming/adr/0003-prefer-the-mold-linker.md) | Prefer the mold linker | Accepted |

## testing

| # | Decision | Status |
|---|---|---|
| [0001](testing/adr/0001-mutants-cap-lints-keep-linker-out-of-rustflags.md) | Choose the linker with `linker`, not rustflags, when cargo-mutants caps lints | Accepted |
| [0002](testing/adr/0002-name-the-symptom-of-a-heavy-test-run.md) | Name the symptom of a heavy test run in the trigger text | Accepted, live check pending |

## vr-retrofit

| # | Decision | Status |
|---|---|---|
| [0001](vr-retrofit/adr/0001-climb-from-a-virtual-screen-to-in-world.md) | Climb from a virtual screen to in-world VR, one mode at a time | Accepted |
| [0002](vr-retrofit/adr/0002-measure-without-a-headset-then-ask-for-a-verdict.md) | Measure without a headset, then ask for the user's verdict | Accepted |
| [0003](vr-retrofit/adr/0003-add-documented-rules-beside-observed-ones.md) | Add documented rules beside the ones retrofits taught | Accepted |
