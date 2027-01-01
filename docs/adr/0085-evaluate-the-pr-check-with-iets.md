# 0085. Evaluate the PR check with iets

- Status: Accepted
- Date: 2026-12-31

## Context

`flake-check` takes 76-96 s on most PRs, and nearly all of it is evaluation:
the package set and the aarch64 hosts (ADR 0044) finish last. ADR 0084 already
brought in iets for the CVE scan.

## Decision

`.github/scripts/pr-check-x86_64-linux.sh` evaluates each set with iets first,
and with Nix whatever iets cannot evaluate.

- **Only Nix fails a check.** An iets error is a notice, and Nix decides.
- **Substituted, never built.** Without iets in the cache the check uses Nix.
  A PR that bumps iets is therefore checked with Nix, because
  `build-and-cache.yaml` has not pushed the new one yet.
- **Nix still lists and builds.** The names in each package and module set
  come from Nix, and so does every build. The nightly lock PR's server builds
  do not use iets.
- **Module sets are one evaluation too,** with either evaluator. They took one
  `nix eval` for each of 143 entries.

## Alternatives rejected

- **iets for the builds.** They are cached or short on most PRs, and a build
  is the last check that the derivations Nix makes are right.
- **iets's tracing cache.** The runner pod is ephemeral, so it starts empty.

## Consequences

- A set that iets accepts and Nix would reject passes the check. The aarch64
  hosts are the most exposed, since nothing else evaluates them on a PR
  outside the CVE scan, which uses iets as well.
- A PR that breaks a set pays for the iets attempt before Nix names the entry.

## Evidence

A 4-core cloud container, warm store, sections run one at a time:

| | Before | iets |
|---|---|---|
| 47 packages | 42 s | 5 s |
| modules, overlays, devShells | 20 s | 2 s |
| 6 aarch64 hosts, evaluation only | 15.6 s | 1.8 s |

Derivation paths were identical for all 47 packages, 3 devShells and 6 hosts.
`ali-mba-linux` was not measured there (its gnome-shell input is unreachable
from the container). `.github/scripts/tests/pr-check.bats`, the iets tests.

## Revisit when

iets passes something that Nix rejects.
