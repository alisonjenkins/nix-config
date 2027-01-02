---
name: testing
description: >-
  Use when adding or changing a test, fixing a failing or flaky test, working out why a test or cargo mutants run is slow, swaps or uses too much memory, deciding whether something is testable, or verifying a change by running its tests before saying it works. Not for verifying a fix to already-running software (see debugging). Also before any slow run: a mutation pass, a full suite or a long check, to pick the incremental or scoped run instead. Covers cargo test, cargo mutants, pytest, vitest/jest, nix flake check, NixOS VM tests, bats, go test, blood test. Carries the TDD loop, mocking policy, property-based testing.
metadata:
  summary: "Use when adding or fixing tests, verifying a change works, a slow or memory-hungry test or cargo mutants run, incremental runs, flaky tests, TDD, blood test, mocking, property tests, cargo test, pytest, vitest, nix flake check, bats."
---

# Testing

## The loop

1. Write the test first, and **watch it fail for the right reason**. A test
   that passes before the implementation exists is testing nothing.
2. Write the smallest implementation that makes it pass.
3. Refactor with the test green.

That's the whole loop — no separate discipline to invoke. The rest of this
file covers what to test and how to judge a test.

## What testing is for

**Not finding bugs.** Testing is *for* design feedback. Hard to test means
something structural: too many collaborators, hidden state, work fused to I/O.
Fix the code, not the test; elaborate setup is a design finding (see `design`).
A test is the first user of your code, testability is a design constraint
(inject the clock, the RNG and the I/O boundary), and any bug a human had to
find gets a test that would have caught it, before the fix lands.

## What makes a test worth having

It fails when the behaviour breaks and only then; tests behaviour at a
boundary you promise, not internals; has a failure message that identifies the
bug; is deterministic (no wall-clock, network or ordering dependence); and
covers states, not lines. Full wording: [test-quality.md](test-quality.md).

## Mocking policy

Prefer the real thing. Mock only what you cannot run: paid third-party APIs,
hardware, and genuinely slow external systems. A mock that mirrors your own
code's structure will keep passing after that code breaks.

For a client/server system, drive a real server process with a real client and
assert on the observable exchange, rather than mocking the transport on both
sides.

## Verification before claiming completion

Never report a change as working because "the code looks right". Run the test,
quote the result, and say plainly if something was skipped. Build success is
not test success, and a passing suite you did not run is not evidence. The
claim needs the matching evidence: "tests pass" needs this run's output, not
a previous one; "bug fixed" needs the original symptom retested, not just
changed code you assume works.

| Excuse | Why it doesn't hold |
|---|---|
| "The code looks right, a test would just confirm it" | Looking right and being right are exactly the gap tests exist to catch |
| "I already ran this before the last edit" | The last edit is what's unverified; re-run after every change that could affect the result |

Verifying a fix to *running* software is harder than running a test suite: the
environment must match the one the user runs, and many signals report success
while the fix never applied. The `debugging` family's `verifying-a-fix.md`
covers that case.

## Pick the fastest run that answers the question

Every run answers one question, such as "does my change break this test?" or
"do the tests catch a bug in the lines I changed?". Pick the smallest run
that answers it. A run that blocks you for an hour gives no better answer.

Before any run you expect to take more than ~5 minutes:

1. **Estimate it.** Use the last run's time, or count the work (mutants ×
   suite time, hosts × build time). Say the estimate before you start.
2. **Scope it to the change.** One test, one file, one package, the diff
   (`cargo test -p <crate> --test <target> <name>`, `nix build
   .#checks.<system>.<check>` rather than `nix flake check`). Run the whole
   workspace once, as the last gate before you report.
3. **Use the incremental mode** when the tool has one (table below).
4. **Run it in the background** when it will take minutes. Keep working on
   what does not depend on it, and let its exit wake you; never poll it
   (`delegation`'s "Long-running commands").

Mutation runners and their incremental modes:

| Tool | Incremental run | Full run |
|---|---|---|
| `mutate-scripts.sh` (skill scripts) | name the script you touched (`--changed` alone also re-runs every pair with open survivors) | `--all` |
| `cargo mutants` | `--in-diff <patch>` (from `git diff <base>`), or `-f <file>`; after fixing misses, `--iterate` re-tests only those | no scope flags |
| StrykerJS | `--incremental`, or `--mutate <changed files>` | `--force` |
| `gremlins` | `unleash ./<changed pkg>` | `unleash ./...` |

### When the slow run is the right one

The goal is the fastest *correct* answer, not the shortest run. Pick the
full run, without apology, when a scoped run cannot answer the question:

- The user asked for it.
- It is the final gate: before you report the work done, open a PR, merge,
  release or deploy, run the full test suite once. This is not a full
  mutation pass: per PR, mutation stays scoped to the change, and the full
  pass runs on a schedule (`ci`'s `scoping.md`).
- There is no baseline yet, or the tool, its config, the toolchain or the
  test runner changed, so old results no longer hold.
- The change is cross-cutting: a shared library, a cross-crate API, a
  lockfile or flake input bump, an overlay every host uses. "The changed
  code" is then most of the code.
- The scoped run passed but the bug persists, or its result looks wrong.
  Widen it rather than trust it.

When one of these holds, start the full run in the background and say why
and how long it should take. Ask first only when none holds and it will take
more than ~30 minutes. The scheduled CI run may already cover it (the `ci`
skill's `scoping.md`).

| Excuse | Why it doesn't hold |
|---|---|
| "A full run is more thorough" | The full run re-checks code you did not touch, which the baseline already covers. Unless a reason under "When the slow run is the right one" holds |
| "It is only one command" | One command that runs for four hours blocks the task for four hours |
| "I'll re-run everything to be safe" | Re-run what failed. Run everything again only when more than a fifth failed |

## Routing

| Testing | Read |
|---|---|
| Rules that must hold for *all* inputs; parsers, encoders, boundary bugs; checking the suite can go red at all | [property-based.md](property-based.md) |
| Judging a test, too much setup, choosing what to assert, coverage doubts | [test-quality.md](test-quality.md) |
| Rust (`cargo test`, `cargo nextest`) | [languages/rust.md](languages/rust.md) |
| Python (`pytest`) | [languages/python.md](languages/python.md) |
| Nix (`nix flake check`, NixOS VM tests) | [languages/nix.md](languages/nix.md) |
| TypeScript / JavaScript | [languages/typescript.md](languages/typescript.md) |
| Shell scripts (`bats`, fixture-driven fake CLIs) | [languages/shell.md](languages/shell.md) |
| Go (`go test`, `go test -race`) | [languages/go.md](languages/go.md) |
| Blood (`blood test`, seeds, fuzzing, `verify`) | [languages/blood.md](languages/blood.md) |
| Running tests in CI: caching, path filters, affected tests, mutation testing per PR | the `ci` skill |
