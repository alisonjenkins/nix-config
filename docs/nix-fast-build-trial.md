# nix-fast-build trial

A manual workflow (`.github/workflows/nix-fast-build-trial.yaml`) builds the
four desktop closures with `nix-fast-build`. The nightly is unchanged.

| Piece | Path |
|---|---|
| Closures as one attrset | `.#legacyPackages.x86_64-linux.ciBuilds.desktops` |
| Logic, also runs locally | `.github/scripts/nix-fast-build-desktops.sh [dry-run\|build\|push]` |

`legacyPackages` rather than `checks`, so `nix flake check` does not build the
closures (it already evaluates every host) and the PR check does not touch them.

GitHub only offers the manual run once the workflow file is on `main`.
`build` and `push` load the runner that shares its disk with the media server.

## What differs from the nightly

| | Nightly | Trial |
|---|---|---|
| Gate | `nix build --dry-run` per host | `--skip-cached` |
| Evaluation | one host at a time | 4 parallel workers |
| Build | one host at a time | 2 hosts, `max-jobs` 3 each |
| Pushed | full closures of hosts that succeed | every built derivation as it finishes |

`home-k8s-master-1` has no post-build hook, so the nightly pushes nothing from a
host that fails.

## The current gate misses cached host toplevels

Host toplevels set `allowSubstitutes = false`. `nix build --dry-run` then lists
a toplevel as "will be built" even when a cache has it. `nix-eval-jobs`, which
`--skip-cached` relies on, reports the same path as `cached`.

Reproduced on 2026-12-30 with Nix 2.35.6, using a one-line derivation with
`allowSubstitutes = false` copied to a `file://` cache and deleted from the
store. So the gate asks for a build whenever a toplevel is not in the runner's own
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

## Not measured

- Build and push time for real closures.
- Anything on `home-nix-builder-amd64`: memory with 4 evaluators of up to 4 GiB,
  disk load, and whether the media server copes.
- A real upload to niks3.
- `--skip-cached` skipping a real host closure.

The nightly figures to compare against are a 4 to 17 min gate and a 47 to
100 min `build-desktops` job. The gate time is not all recoverable: the build
that follows it can reuse its evaluation through the eval cache.
