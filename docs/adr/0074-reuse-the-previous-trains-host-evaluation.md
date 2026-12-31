# 0074. Reuse the previous train's host evaluation as the next train's base

- Status: Accepted
- Date: 2026-11-30
- Who writes the cache: extended by [0083](0083-record-mains-host-evaluation-on-each-push.md)

## Context

The CVE scan (gate 4 of `docs/update-policy.md`) runs on every merge train
and is its long pole: about 6.5 of the train's 7.5 minutes on 2026-11-30.
Of that, evaluating 25 hosts on base and head took 228 s. The train's base
is main's tip, and main's tip is the previous train's head, which that
train's scan evaluated minutes earlier.

## Decision

`scripts/cve-scan.sh` keeps an evaluation cache (`cve_cache_read`,
`cve_cache_write` in `scripts/cve-lib.sh`): one symlink per host,
`cve-evalcache-<git tree>-<host>`, pointing at the host's `.drv`. In CI it
lives in the host's GC-root drop box `/nix/var/nix/gcroots/gha`, so an entry
is also a GC root and its `.drv` stays valid while the entry exists.

- **Keyed by tree.** The train is tested as GitHub's merge commit of
  `queue/train` into main, a different commit with the same tree as the
  train head that lands. No host reads the flake's revision.
- **Only the train writes.** `CVE_EVAL_CACHE_WRITE=1` only when the PR's
  head is `queue/train`, and only from a clean checkout.
- **Host by host.** A host whose entry points at a `.drv` in the store,
  after rooting it for the scan, is read from the cache; the others are
  evaluated on the base as before. (All or nothing until 2026-12-22: a host
  that does not evaluate never gets an entry, so while any host was broken no
  train reused anything.)
- **Short-lived.** Each write drops entries over 20 hours old, so the cache
  roots a day's train heads at most (derivations, not built systems); the drop
  box's own sweep removes anything left over a day. (Two hours until
  2026-12-22: a train after a longer gap evaluated the base again.)

The rest of the scan was tuned on 2026-12-22, when the base came from the
cache for the first time and vulnix became a large part of what was left:

- **NVD refresh during evaluation.** vulnix refreshed its data at the start of
  the base scan (about 20 s). `cve_nvd_refresh` now does that in the
  background while hosts are evaluated.
- **Base and head at once.** The head scan reads a copy of the refreshed data,
  since vulnix locks its cache. If the refresh fails, the two run one after
  the other as before, so both still see the same data.
- **Closures beside vulnix.** Listing derivation and runtime closures only
  reads the store, so it runs at the same time.
- **Scanner tests only when the scanner can have changed** (`scripts/`,
  `flake.lock`, the workflow): about 40 s per train.

## Alternatives rejected

- **One vulnix run over both sides.** vulnix keeps one derivation per name and
  patch list, so a finding both sides share would be credited to one of them.
- **Caching vulnix's base report as well.** Base and head must be judged
  against the same NVD data, and vulnix refreshes that data on almost every
  train run, so a cached report would rarely match.
- **The Actions cache.** A cache saved by one train PR's run is scoped to
  that PR and cannot be read by the next train's PR.
- **The flake evaluation cache (`nix eval`).** It can answer without writing
  the `.drv` files that vulnix and `nix-store` need.

## Consequences

- A train whose base is a train head skips half of host evaluation (about
  114 s on 2026-11-30). A base that a bot PR moved, or a cold cache, costs
  what it did before.
- A job on this runner could plant an entry that points a future base at
  the wrong derivation. Every such job already runs the repo owner's or a
  pinned bot's code on the host's store, so this adds no new trust.
- If a module ever reads the flake's revision, cached base derivations
  would differ from a fresh evaluation only in that string, which changes no
  package and so no CVE.

## Evidence

- `scripts/tests/cve-scan.bats`, 11 cache tests: record, reuse, partial
  miss, collected `.drv`, entry outside the store, other tree, no write
  without the flag or from a dirty checkout, pruning, and a train's head
  becoming the next train's base. A hand mutation run over the cache code
  killed every mutant.
