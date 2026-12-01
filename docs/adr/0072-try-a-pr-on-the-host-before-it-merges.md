# 0072. Try a PR on the host before it merges

- Status: Accepted
- Date: 2026-11-30

## Context

A one-line fix for a broken ali-desktop switch (PR #1208, noctalia patches)
waited about 23 minutes between `queue:ready` and main: 15 minutes for the
merge train's next tick and 7.5 minutes of train CI. Neither PR CI nor the
train builds host systems (pr-check.yaml leaves `nixosConfigurations`
toplevels out on purpose), so the train could not have told whether the fix
worked. Only a switch on the host could.

## Decision

Add `scripts/try-pr/try-pr.sh` (`just try-pr <pr>`): build a PR, merged onto
the current main, for the machine it runs on, and activate it with
`switch-to-configuration test` by default. It only builds a PR the owner
vouches for: every commit GitHub-verified and either committed by the owner
or, for GitHub's own web-flow commits such as "Update branch", authored by
the owner and signed by GitHub; or an owner approval of exactly the current
head. A PR must target main unless `--as-is` builds its head alone, so no
unvetted base commits are built. It fetches into a dedicated clone, checks
the fetched head is the one it vetted and that every commit it has beyond
main was in the vetted list, keeps the build result as a GC root until
activation ends, and builds with bounded cores and jobs. It reports a non-required `host-tested/<host>` status.

## Alternatives rejected

- **A hotfix lane that merges without the CVE scan.** Saves about 6 minutes
  but lets a change reach main ungated. With the host already fixed by
  `try-pr`, main can take the few minutes the train needs.
- **Switching by hand from a PR branch.** Works, but skips the signature and
  approval check, and is easy to do from the main checkout by mistake.
- **`nixos-rebuild --flake github:...?ref=pull/N/head`.** Builds whatever
  the ref points to when Nix fetches it, so a push between checking and
  building would go unchecked.

## Consequences

- A machine can run code that has not passed the train. It is only code the
  owner committed (or pressed "Update branch" for) or approved, which is no
  wider than switching from a local branch.
- `--test` leaves no boot entry, so a reboot returns to the generation that
  was the boot default before: main's, unless an earlier `--switch` or
  `--boot` made a PR's the default.

## Evidence

- `scripts/try-pr/tests/try-pr.bats`: 39 tests. Hand mutation runs of 29
  mutants over the authorisation, base and commit-list checks, fetch check,
  build bounds, GC root, git environment, activation and report paths killed all 29.
- Merge-train timings for 2026-11-30 (trains #1187 to #1211): median label to
  main about 16 minutes, train CI about 7.5.

## Revisit when

- The train builds changed hosts itself, so it can catch a broken switch.
