# 0002. Keep the Blood entries thin and send readers to `blood guide`

- Status: Accepted
- Date: 2026-12-27

## Context

Blood (https://blood-lang.org/) is a new, pre-alpha language. It promises no
backward compatibility before 1.0, and a model has little or no reliable
memory of it. The `programming` and `testing` skills had no entry for it.

What the 0.0.25 toolchain already provides:

- `blood guide` prints the language, `std` and topic guides for the installed
  version. `blood new` writes an `AGENTS.md` that points at it.
- Diagnostics usually name the exact replacement for a syntax slip.

Copies of the documentation lag behind it. The bundled skill says its syntax
matches 0.0.23, and examples on the site were written for 0.0.19.

A small model with no entry was given a small file-reading command line tool
to write. It finished with check, lint and tests clean, having learned the
language from `blood guide` and the diagnostics.

A second small tool was then written twice, once with the draft entry and once
without. Both versions were correct on every edge case tried. The entry did not
change the outcome. The run with it hit fewer kinds of compiler error (one
against five), in about the same time. These were single runs, so they show
no proven benefit for small tasks.

## Decision

1. `home/skills/programming/languages/blood.md` and
   `home/skills/testing/languages/blood.md` do not teach syntax. They send the
   reader to `blood guide`, `blood map` and `blood show`, and say the guide
   wins where the two disagree.
2. They keep what the compiler does not report: silent conversions, traps that
   skip `defer`, what `caps` does not stop, causes dropped by `??`, the order
   of checks, and test runs that pass without proving much (cached results,
   eight default seeds, `verify.check`).
3. They refer to commands, never to paths under `~/.blood`, so they hold
   however the toolchain is installed.
4. Runtime claims are run against the compiler before they go in. For 0.0.25
   that covers all of them except one, which rests on `blood guide
   concurrency` alone: cancelling does not wake a semaphore or latch wait.

A behaviour eval, `home/skill-evals/programming/blood-checked-conversion`,
checks that a reply range-checks an outside value before converting it.

## Alternatives rejected

- **A syntax summary in the entry.** It would be wrong within a few releases,
  and the compiler already corrects these mistakes.
- **Copy or install the project's bundled skill.** It lags the compiler, and
  it would compete with `programming` to fire on the same work.
- **A separate `blood` skill.** Language guidance lives in the `programming`
  family, whose general rules apply to Blood as well.

## Consequences

- Both entries need a re-check when the pinned Blood version moves. The Traps
  section is the part most likely to change.
- The entries are no use without the toolchain on `PATH`.
- The programming entry only points at the testing one, so a test rule has one
  home.
