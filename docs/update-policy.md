# Update policy

Status: accepted (2026-11-20). Implementation is in progress; see [What is implemented](#what-is-implemented).

One policy for every automated update in this repository and in
[home-cluster](https://github.com/alisonjenkins/home-cluster): flake inputs,
Renovate bumps (Cargo, GitHub Actions, container images, Helm charts) and the
Flux controllers. Each repository's configuration implements this file. If the
two disagree, this file is right and the configuration is a bug.

## Goals

1. Security fixes reach every machine quickly, without a human.
2. A poisoned upstream release does not. A release is held back long enough
   for the ecosystem to notice a compromise (LiteLLM 1.107.0, 2026-10-21, was
   live for about 3 hours).
3. Every rule is deterministic and checked in CI. No step depends on an LLM.
4. Anything the automation cannot decide safely becomes a PR or issue with a
   clear reason, never a silent stall.

## Trust tiers

Every source of code belongs to exactly one tier. A source not listed is
**untrusted** until it is added.

| Tier | What | Examples | Cooldown | Auto-merge |
| --- | --- | --- | --- | --- |
| **own** | Your own repositories and registries | `alisonjenkins/*` flakes, `ghcr.io/alisonjenkins/**` | none | yes |
| **core** | Gated by an upstream release process with many reviewers | `nixos/nixpkgs` channels (Hydra-gated), `actions/*`, `github/*`, Docker Official Images | none for a channel bump; 3 days otherwise | yes |
| **established** | Organisations with several maintainers and a track record | `nix-community/*`, `NixOS/*`, `hercules-ci/*`, `numtide/*`, `cachix/*`, `serokell/*`, `lnl7/nix-darwin`, `oxalica/*`, `ipetkov/crane`, `fluxcd/*`, `cilium/*`, `jetstack/*` | 7 days | yes |
| **individual: cosmetic** | One- or two-maintainer projects that only supply data (themes, colour schemes), no code that runs | `tinted-theming/*`, `tomyun/base16-fish`, `rafaelmardojai/firefox-gnome-theme` | 7 days | yes, if the diff passes the review gates below |
| **individual: code** | One- or two-maintainer projects whose code runs on your machines | `danth/stylix` (ships NixOS and home-manager modules), `YaLTeR/niri`, `noctalia-dev/*`, `quickshell-mirror/*`, `pjones/plasma-manager`, `gmodena/nix-flatpak`, `pabloaul/lsfg-vk-flake` | 7 days | **no**: a PR to read, batched weekly |
| **sensitive** | Code that holds credentials, runs as kernel or boot code, or runs agent-controlled code | `xddxdd/nix-cachyos-kernel`, `lanzaboote`, `litellm`, `hermes-agent`, `n8n`, `signal-cli`, and any GitHub Action that receives credentials (see below) | 7 days | **no**: a PR to read |

**Cosmetic** means the input's outputs are only consumed as data: colour
values, theme files, CSS. An input that provides a package, module, overlay
or anything that is executed is **individual: code**, however small. A
cosmetic input whose diff adds Nix code that builds or runs something fails
the review gates and becomes a PR.

**GitHub Actions are sensitive when they get credentials**: a token with any
write permission, a GitHub App token, a secret, cloud credentials (OIDC
`id-token: write` included), or a job on the self-hosted runner. Every other
Action takes its owner's tier (`actions/*` and `github/*` are **core**).

The tier list lives in one machine-readable file, `pins/sources.json`, next
to the pins registry, so both repositories' tooling read the same data. CI
fails when an input, image, chart or action has no tier. A match is
`<kind>:<owner>/<repo>` in lowercase (`github:`, `gitlab:<host>/`, `tarball:`,
`action:`), a `*` segment matches one path segment, and the most specific
match wins, so `github:nix-community/lanzaboote` (sensitive) overrides
`github:nix-community/*` (established).

**Language packages** (npm, crates, PyPI, Go modules) that Renovate bumps take
the **established** tier by default: 7 days, minor and patch auto-merge, majors
by hand. A package can be given a different tier with a Renovate rule that
names it.

## Rules for every update

- **Pin by content, not by name.** Flake inputs are locked by `flake.lock`.
  Images are `tag@sha256:...`. Actions are pinned to a full commit SHA. A
  branch or floating tag (`@main`, `latest`) is not allowed outside the **own**
  tier.
- **Cooldown is measured from upstream publication**, not from when we first
  saw the release. A release whose publication time cannot be established is
  never treated as aged (Renovate `minimumReleaseAgeBehaviour:
  timestamp-required`). It waits for a human.
- **Never take a too-new version when an aged one exists.** If 1.2.4 is two
  hours old and 1.2.3 is ten days old, the update goes to 1.2.3.
- **Majors are never auto-merged**, in any tier except **own**.
- **A PR that waits for a human is rebased only when it conflicts**
  (`rebaseWhen: conflicted`). Renovate used to rebase it after every landing,
  which reran its checks and filled the shared runners. Its checks can be
  older than main; the merge train tests the merged result before landing it.
- **Renovate works at night.** It opens and rebases PRs from 01:00 to 04:59 UK
  time (`schedule`, `updateNotScheduled: false`), when power is cheap and
  nobody waits for the home runners. In the day its rebases filled the
  runners, and each landing made the running merge train start over. Security
  fixes and the **own** tier are not held back.
- **New sources are never auto-merged.** Adding a flake input, image, chart
  or action, or changing an existing one's owner or URL, needs a human, and
  the PR must add its tier entry.
- **A digest change under an unchanged tag is reviewed by hand** unless the new
  digest carries a valid signature from the publisher's known identity
  (cosign/sigstore keyless, checked against an allowlisted issuer and
  subject). A re-pointed tag otherwise looks exactly like a legitimate rebuild.

## Security fast path

An update that fixes a published advisory (GHSA, OSV, NVD, or a nixpkgs
security backport) skips the cooldown for the **core** and **established**
tiers only. The advisory must name the package and the fixed version. Renovate
does this with `vulnerabilityAlerts` and `osvVulnerabilityAlerts`. For flake
inputs, the CVE scanner (step 3 of the plan) supplies the advisory. Every other
gate still applies.

## Review gates before an auto-merge

An update auto-merges only when all of these pass:

1. **Evaluates and builds.** nix-config: `flake-check` evaluates the reusable
   outputs and the aarch64 hosts, `cve-scan` evaluates every host, and on the
   nightly flake.lock PR `flake-check` also builds the five servers (the
   `build-servers` list in `build-and-cache.yaml`). Desktops are only built
   after the merge. home-cluster: `flux build` of each Kustomization,
   `helm template` of each changed HelmRelease, and `kubeconform` against the
   schemas.
2. **Workflow hygiene.** `actionlint` and `zizmor` pass on any changed
   workflow. No new `permissions:`, secrets, `pull_request_target` or
   self-hosted runner use without a human.
3. **Diff limits for the individual: cosmetic tier.** For a flake input: no new
   `builtins.fetch*` or network fetch at evaluation time, no new
   setuid or systemd units running as root, and no change to `flake.nix`
   inputs of the input itself (its own supply chain). These are deterministic
   checks over the input's diff, not a judgement.
4. **Scan.** No new CVE that is high or critical, or known or likely to be
   exploited, introduced, by vulnix (closures) and Trivy (images).
   nix-config: the `cve-scan` job in `pr-check.yaml` runs
   `scripts/cve-scan.sh` on every change that reaches main and alters more
   than `.github/` and the top-level Markdown files (a module or host change
   can swap package versions as surely as a lock bump). Where it runs is
   decided by `scripts/cve-scan-needed.sh`: a human PR lands through the
   merge train, whose `queue/train` PR is scanned on the merged result, so
   the PR's own branch is only scanned when it changes `flake.lock`,
   `overlays/`, `pins/` or the scanner. A bot's PR (nightly update,
   Renovate, CVE fix PRs) merges without the train and is always scanned.
   A PR merged by hand outside the train is not scanned before it lands; the
   daily scan of main catches what it brought. It evaluates every NixOS host on the PR's base and head (nothing is built),
   leaves out each host whose derivation is the same on both sides, and runs
   vulnix from the base's nixpkgs over the rest. vulnix starts from the NVD
   database the daily scan of main last saved to the Actions cache (only a
   run on main can write it, so a PR cannot plant one for another PR) and
   refreshes it from NVD before scanning. A (package, CVE) pair that
   a host has on the head and did not have on the base fails when any of
   these hold (judged per host, so a CVE another host already had still
   counts as new on a host it reaches for the first time):
   - its CVSSv3 score is 7.0 or higher;
   - it is in CISA's Known Exploited Vulnerabilities catalog, whatever its
     score and whether or not NVD has scored it yet;
   - its EPSS score (the chance it is exploited within 30 days) is 10% or
     higher.

   CVSS alone says how bad a CVE would be, not how likely it is to be used,
   and NVD often takes weeks to score one; KEV and EPSS cover both gaps. If
   the KEV/EPSS data cannot be fetched, the run judges by CVSS alone and says
   so at the top of its report. The report attributes each finding to the
   hosts that contain it, counts new, fixed and still-open findings per
   host, and lists the known-exploited CVEs already on the base. The
   `cve-comment` job posts it as one PR comment, edited on each push, from a
   GitHub-hosted runner that never runs the PR's code. A CVE that is safe
   here can be accepted in `pins/vulnix-whitelist.toml`, with a comment and
   an `until` date at most 90 days away.

   vulnix matches by name alone, so a Rust crate picks up the CVEs of any
   product called the same (`hyper`, `yoke`, `nix`). For a derivation that
   unpacks a crates.io tarball, a CVE counts only when OSV lists it for that
   crate and version. The report names the matches it dropped. When OSV does
   not answer, the finding stays. A crate CVE that OSV has not linked yet is
   dropped until it does.

   vulnix never sees a RustSec or GHSA advisory that has no CVE, so the scan
   also asks OSV about every crates.io tarball in the closures. A new one
   fails the gate. Unsound, unmaintained and notice advisories, and GHSA
   moderate or low ones, are only listed. A crate counts as possibly running,
   since it is linked into a binary under another name. Accept one in the
   whitelist by its `RUSTSEC-` or `GHSA-` id. The report warns when OSV could
   not be asked. Crates inside a vendored set (`fetchCargoVendor`'s `-vendor`
   derivations) are not seen at all. The daily fix job does not try to swap a
   crate.

   Only what runs counts. vulnix scans the whole derivation closure, which
   includes compilers and build tools that never run on the host. Each
   finding is checked against the runtime closure of the host's built system
   (from the local store, where build-and-cache builds main, or from the
   niks3 cache): a package that is in no host's runtime closure is build-time
   only, and fails only when it is in KEV. A host whose built system is
   unavailable counts as runtime. The PR gate classifies by the base's built
   systems, matching packages by name, since the head is not built. A PR
   that newly pulls a build-only package into a running system and also
   brings it a new CVE is therefore judged as build-only, and the daily scan
   below catches it the next day.

   **Daily scan of main.** `cve-daily.yaml` runs every morning at 06:30 UTC.
   The PR gate only blocks what a change brings in, so a CVE published
   against a package already on main is only seen here.
   - `scripts/cve-status.sh` scans every host on main the same way.
   - `scripts/cve_track.py` keeps one issue, "CVE status of main", up to date,
     assigned to the repository owner. It holds per-host counts, the alerts
     (findings that would fail the gate) and the other runtime findings.
   - It comments when a finding becomes an alert: a new CVE, or an old one
     that has just entered KEV or crossed the EPSS threshold. Each Monday it
     posts a digest of what is open, new and fixed.

   **Fixes.** For each alerted package, `scripts/cve_fix.py` asks vulnix
   whether the head of nixos-26.05, then nixos-unstable, then master has a
   version it no longer flags.
   - Fixed in nixos-26.05: the nightly update brings it.
   - Fixed in nixos-unstable, and taking it rebuilds at most 40 derivations
     in the hosts' closures: the script adds the package to
     `overlays/cve-fixes.json`, applied by the `cve-fixes` overlay, with a
     `cve-fix-<name>` entry in `pins/registry.json`. It proves the swap with
     `cve-scan.sh`: the CVE must show as fixed and nothing may fail. Then it
     opens a PR with the updater App, which is never auto-merged and is not
     reopened once closed. The pin's probe tells the weekly pins run when
     nixos-26.05 has caught up.
   - Fixed in nixos-unstable but costly to take (a core library), or fixed
     only in master: the issue's Fix column says what is being waited on.

## Flake inputs: how the cooldown is applied

`nix flake update` takes the newest commit of every input, so the nightly job
uses `update-policy bump` (in `pkgs/update-policy`) instead. For each direct
input in `flake.lock` it:

1. reads the input's tier from `pins/sources.json`;
2. asks GitHub for the current head of the input's branch or tag with
   `git ls-remote` (no API token, no REST rate limit);
3. records the head in `pins/flake-seen.json` with today's date if it has not
   been seen before;
4. picks the newest recorded commit, newer than the locked one, that was
   first seen at least the tier's cooldown ago (a nixpkgs channel branch such
   as `nixos-unstable` has no cooldown: Hydra already gates it);
5. locks to it with `nix flake lock --override-input`, which keeps the
   `flake.nix` reference as it is.

**The cooldown runs from when we first saw a commit, not from its commit
date.** Anyone can set a commit date, so a poisoned commit backdated by a
month would otherwise skip the wait. The cost is that the first run sees
everything as new: for the first 7 days after this ships, only the `own`
tier and nixpkgs channels move.

Transitive inputs move with the input that brings them in. Inputs pinned to
a `rev` in `flake.nix` are left alone (they are in the pins registry).

The nightly workflow (`update.yaml`) runs `bump --group auto` into the
auto-merged nightly PR, whose body lists what moved, what is waiting and
until when, and what could not be read. On Mondays a second job runs
`bump --group manual` and opens one PR, not auto-merged, for the
**sensitive** and **individual: code** tiers, closing last week's if it is
still open. Only the nightly PR writes `pins/flake-seen.json`, so the two
PRs never conflict over it. `workflow_dispatch` with `manual: true` opens the
review PR on any day. `update-policy bump` with no `--apply` is a dry run.

The nightly job opens its PR, arms auto-merge and exits; it does not wait for
the merge. `update-shepherd.yaml` follows the PR from there, on a
GitHub-hosted runner so it never queues behind the checks it is waiting for.
It runs on every push to main, every finished PR check or nightly run, and
every 30 minutes, and asks `update-policy shepherd` what the open nightly PR
needs:

- **behind main**: rebase it with the updater App token, so its checks run
  again (the App cannot rebase in a main that changed a workflow; that is
  reported instead). Only between 00:30 and 04:30 UTC (`REBASE_WINDOW`):
  the checks run on the self-hosted runners at home, and power is cheap
  00:30-05:30 UK time, which that UTC window stays inside in GMT and BST.
  The nightly itself starts at 02:00 UK time for the same reason;
- **a failed check, a conflict, or open 6 hours or more**: open or update one
  issue titled "Nightly flake update is stuck", which says why and links the
  run. It is closed automatically once nothing is stuck. A failed or
  conflicting PR is not retried; the next night's PR supersedes it.

- **no nightly started for 26 hours**: the same issue, pointing at the timer.

The nightly is not started by GitHub's cron, which ran the 02:00 job 7-10
hours late. A systemd timer on home-k8s-master-1
(`modules/nightly-update-trigger`, script `.github/scripts/nightly-dispatch.sh`)
dispatches `update.yaml` at 02:00 local time. It logs in as a dispatch-only
GitHub App whose sole permission is "Actions: read and write" on this
repository (private key in sops secret `nightly-dispatch-app-key`, ID in
`modules.nightlyUpdateTrigger.appId`), and uses an installation token that
lasts an hour and is revoked after the dispatch. Nothing expires that needs
renewing. The timer is not persistent, so a night the host was down is
skipped rather than run on daytime power. A failed login or dispatch is
explained in `journalctl -u nightly-update-trigger`,
and the shepherd's missed-night issue appears the next day.

`update-policy shepherd --prs FILE` takes the JSON of `gh pr list --json
number,headRefName,isDraft,createdAt,mergeStateStatus,statusCheckRollup` and
prints the decisions, so a stuck PR can be diagnosed locally.

## What is implemented

| Piece | Where | State |
| --- | --- | --- |
| Tier data | `pins/sources.json` | done: every current flake input and Action |
| `update-policy check` | `pkgs/update-policy` (Rust) | done: runs in the PR check and as a pre-commit hook |
| Renovate rules per tier | `renovate.json` | done (#1015) |
| `update-policy bump` cooldowns | `pkgs/update-policy`, `update.yaml` | done |
| Nightly PR follow-up | `update-policy shepherd`, `update-shepherd.yaml` | done |
| home-cluster checks | home-cluster | planned |

`update-policy check` fails when a flake input (direct or transitive) or a
GitHub Action has no tier, or when an Action outside the `own` tier is not
pinned to a full commit SHA. It warns when an exception is past its
`review_by` date. Each error names the file, the source and the entry to add.

It also fails when a flake input follows a different release from `nixpkgs`.
An input follows a release when its `ref` names one: `nixos-26.05`,
`nixos-26.05-small`, `nixpkgs-26.05-darwin`, `release-26.05` (home-manager,
stylix) or `nix-darwin-26.05`. Refs such as `master`, `nixos-unstable`, `main`
or a tag follow no release and are not compared. Modules built for one release
read options another release renamed or removed, so a mismatch shows up as a
warning at best and a broken host at worst; stylix and home-manager each have
their own release check for the same reason. The error names the input, both
releases and the fix: change the ref in `flake.nix` and run
`nix flake update <input>`, or, for a nested input, update the flake that
brings it in. When an input must stay on another release on purpose, add it to
`release_exceptions` in `pins/sources.json`:

```json
{"input": "nixpkgs_old", "release": "24.11", "reason": "why", "review_by": "2026-12-28"}
```

`input` is the path in the lock (`stylix`, or `ali-neovim/nixvim` for a
nested one) and `release` is the one release allowed, so moving the input to
yet another release fails again. An entry that no longer matches (the input
is gone, or now follows another release, or follows `nixpkgs`'s) is an error,
so it gets removed with the reason it existed for. A passed `review_by` is a
warning.
Run it with `just update-policy-check`. Its tests run when the package
builds; `just update-policy-mutants` runs cargo-mutants, and every mutant
should be caught.

## Exceptions

An exception (a longer or shorter cooldown, an auto-merge for something outside
its tier) is an entry in `pins/sources.json` with a reason and a review date,
the same as a pin (ADR 0051). The weekly pins job raises an issue when it
expires.

## What changes against today

| Area | Today | Under this policy |
| --- | --- | --- |
| nix-config Renovate | `:automergeAll`, no cooldown | cooldown by tier, majors and new sources manual |
| nix-config nightly flake update | every input to its newest commit, auto-merged | `update-policy bump` with tier cooldowns; sensitive and individual-code inputs in a weekly review PR |
| home-cluster Renovate | 3 day image/chart cooldown, 7 days for sensitive images, digest bumps manual, Actions manual | unchanged, plus signed digest bumps and core-tier Actions may auto-merge |
| home-cluster PR checks | yamllint only | plus flux build, helm template, kubeconform, actionlint, zizmor |
| home-cluster `flux-upgrade-schedule` | disabled, uses `fluxcd/flux2/action@main` | fixed, pinned by SHA, Flux upgrades through a PR |

## Decisions

- 2026-11-20: single-maintainer inputs are split. Cosmetic ones auto-merge
  after 7 days; ones that run code are always a PR.
- 2026-11-20: the **established** tier waits 7 days, the same as sensitive
  images. Advisory fixes still skip it through the security fast path.
- 2026-11-20: an Action is **sensitive** when it receives credentials or
  runs on the self-hosted runner.
