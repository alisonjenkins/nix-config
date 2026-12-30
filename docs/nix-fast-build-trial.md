# nix-fast-build trial

The nightly `build-desktops` job builds the four desktop closures with
`nix-fast-build`. A manual workflow (`.github/workflows/nix-fast-build-trial.yaml`)
runs the same script on any branch.

| Piece | Path |
|---|---|
| Closures as one attrset | `.#legacyPackages.x86_64-linux.ciBuilds.desktops` |
| Logic, also runs locally | `.github/scripts/nix-fast-build-desktops.sh [dry-run\|build\|push]` |

`legacyPackages` rather than `checks`, so `nix flake check` does not build the
closures (it already evaluates every host) and the PR check does not touch them.

GitHub only offers the manual run once the workflow file is on `main`.
`build` and `push` load the runner that shares its disk with the media server.

## What differs from the previous nightly

| | Before | Now |
|---|---|---|
| Gate | `nix build --dry-run` per host | `--skip-cached` (off with `force_push`) |
| Evaluation | one host at a time | 4 parallel workers |
| Build | one host at a time | 2 hosts, `max-jobs` 3 each |
| Pushed | full closures of hosts that succeed | every built derivation as it finishes |

`home-k8s-master-1` has no post-build hook, so before this a host that failed
pushed nothing. A host that fails to evaluate still pushes nothing.

## A `--dry-run` gate misses cached host toplevels

Host toplevels set `allowSubstitutes = false`. `nix build --dry-run` then lists
a toplevel as "will be built" even when a cache has it. `nix-eval-jobs`, which
`--skip-cached` relies on, reports the same path as `cached`.

Reproduced on 2026-12-30 with Nix 2.35.6, using a one-line derivation with
`allowSubstitutes = false` copied to a `file://` cache and deleted from the
store. So the old gate asked for a build whenever a toplevel is not in the runner's own
store, even if niks3 has it. This was shown on a test derivation. No real desktop
toplevel was in niks3 at the time, so skipping a real host is still unobserved.

## Measured (2026-12-30)

On `ali-desktop` (32 threads, load average 12 to 20 from other work), not on the
runner. Nothing was built for the hosts and nothing was pushed.

| Run, all four desktops | Wall time |
|---|---|
| Sequential `nix build --dry-run`, eval cache off | 165 s (35, 37, 57, 36) |
| Script in `dry-run` mode, 4 workers | 88 s |
| `nix-eval-jobs` with cache check, 4 workers | 59 s |
| `nix-eval-jobs` with cache check, 2 workers | 151 to 193 s (3 runs) |
| `nix-eval-jobs` without cache check, 2 workers | 231 s (first run, likely cold) |

The 59 s and 88 s figures are single runs. They suggest the saving comes from
parallel evaluation, since 2 workers were no faster than the loop. Narinfo
lookups were probably cached locally, which a fresh runner may not have.

A stub `niks3` and a two-step test derivation showed that `push` mode uploads a
finished dependency when the build above it fails, redacts URL query strings and
removes its token file.

## Runs on the runner (2026-12-30)

| Run | Lock | Script time | Result |
|---|---|---|---|
| `dry-run` | main | 143 s | all four evaluated |
| `build` | main, store probably warm | 985 s | all four built |
| `push` | main, already built | job 5 min 46 s | all four uploaded |
| `push` | new nightly lock | 574 s | three built and uploaded, `ali-desktop` failed to evaluate |

Lowest free RAM and `/nix` were 94 GiB and 40 GiB in the `build` run, and
90 GiB and 68 GiB on the new lock.

## Not measured

The previous sequential job took a 4 to 17 min gate and a 47 to 100 min
`build-desktops` job.

- A like-for-like comparison with the old sequential job.
- `--skip-cached` skipping a real host closure.
