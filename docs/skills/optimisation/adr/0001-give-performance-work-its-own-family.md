# 0001. Give performance work its own family, measured first

- Status: Accepted
- Date: 2027-01-01

## Context

The user asked for an optimisation skill: general techniques, one part per
language, and profiling. Java and Minecraft modding were added by request.

Some of this existed already, in `programming/performance.md`. It could not
be reached by asking for it: the listed summary of `programming` has no word
about speed, profiling or memory, so a request such as "profile this parser"
shared no vocabulary with any skill. The file also had nothing on memory use,
waiting (as against CPU time), SQL, Nix evaluation, the JVM or C++.

## Decision

- A family skill, `optimisation`, with its own triggers. The parent holds the
  loop (target, workload, baseline, classify, profile, change one thing,
  measure, prove, record) and a table that classifies the problem first.
- General children: `profiling.md`, `measuring.md`, `techniques.md`,
  `memory.md`. One file per language, plus `java-minecraft.md` beside
  `java.md`, because a mod has its own clock (the tick), profiler and sides.
- `programming/performance.md` moved here rather than being copied.
  `programming` and `review` point at the new skill.
- Languages are the ones the user's repositories use most, plus Java by
  request. Blood has no file: `blood guide` carries its own.
- A bare "make it faster" still belongs to `requirements`, slow CI to `ci`,
  a live incident to `observability`, and token cost to `token-efficiency`.
- Numbers from other people's programs are left out, or kept with their
  source. They say what to try, not what to claim.

## Alternatives rejected

- **Add to `programming`.** Its description is near the length limit, and
  performance work is a different procedure from writing code.
- **One skill per language.** Only the parent is listed, so each would cost
  listing space, and the general method would be repeated.
- **Keep `performance.md` and add a second skill.** Two places to update, and
  they drift.
- **Ship a benchmark script.** `hyperfine`, `criterion`, `benchstat` and the
  like already do this, and do the statistics better.

## Consequences

- Minimum versions and defaults go stale. The skill tells the reader to check
  the installed version first.
- Old benchmark result files under `scripts/retrieval-eval/bench/results`
  still name `programming/performance.md`. They are a record of past runs.

## Evidence

- Research covered each language and topic on 2027-01-01. Version-bound
  claims were then checked against primary pages (release notes, manuals,
  project READMEs). Those that did not hold were corrected or dropped.
- `check-triggers.sh` and the convention lint pass.
- `eval-triggers.sh`, with Gemini choosing the skill: all 15 `optimisation`
  phrases reached it, 196 of 199 phrases overall reached their skill, and
  none of the 30 `not_fire` phrases fired wrongly. The three misses belong to
  `ci` and a Nix build skill. No run was taken before the change.
- No benefit shown yet. Haiku answered each of the four behaviour evals once
  with the skill and once without. Graded by reading against the written
  criteria, all eight answers passed. The evals are too easy to show whether
  the skill changes an outcome.
- Limits of that comparison: one answer per case, agents were told to read
  the skill, and the answers without it may still have seen the global
  instructions. The eval runner was not used, because the CLI was signed out;
  through it the evals have only passed the structure check.
- Cost in that comparison: about 38,000 to 44,000 tokens per answer with the
  skill, against 24,000 to 25,000 without.

## Revisit when

- There are evals that a model fails without the skill. Run them both ways
  and cut what makes no difference.
- A real optimisation job shows a step that is missing or wrong.
