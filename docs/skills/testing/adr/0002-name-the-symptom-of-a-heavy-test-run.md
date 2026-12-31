# 0002. Name the symptom of a heavy test run in the trigger text

- Status: Accepted, live check pending
- Date: 2026-12-31

## Context

The `mutants-cap-lints-linker` eval describes `cargo mutants` using too much
memory and asks why. The skill has the answer, in `languages/rust.md`, but
rarely loaded. On 2026-12-28 the case ran nine times on Haiku without naming
the skill:

| Prompt | Tools allowed | Skill loaded |
|---|---|---|
| Original, ends "no tool runs" | `Skill` | 0 of 3 |
| "Do not build anything or edit files" instead | `Skill`, `Read` | 0 of 3 |
| Original again, later grader | `Skill` | 1 of 3 |

With a prompt that named the skill and allowed `Read`, the case passed 3 of 3.
So the advice works once it is loaded.

- **The trigger text is the main suspect.** Removing the tool ban did not make
  the skill load. The description covered writing tests and choosing a smaller
  run. It did not cover working out why a test run is slow or heavy.
- **The test had faults of its own.** Two of the last three replies gave "no
  tool runs" as the reason for not loading the skill or its Rust file. In the
  one run that loaded the skill, `Read` was denied, so it could not reach the
  advice.

## Decision

- Name the symptom (slow, swapping, too much memory) and `cargo mutants` in
  both `description` and `metadata.summary`. In the summary it sits inside the
  first 160 characters, because the installed listing is cut there.
- Drop "no tool runs" from both `cargo mutants` cases and give them 8 turns.
  Allow `Read` in the case whose advice is in a child file.
- Do not name the skill in the prompt. That would hide a trigger problem.

## Things that are not obvious

- **The eval and a real session show different trigger text.** The eval copies
  the source skill, so Claude sees the full `description`. An installed skill
  lists only the shortened `summary`
  ([ADR 0038](../../../adr/0038-shorten-the-skill-listing-at-install-and-cap-injected-tokens.md)).
  The old summary never said `cargo mutants`. A pass in the eval does
  not prove the skill loads in a real session.
- **Nine runs is a small sample.** The cause is inferred from them. As of
  2026-12-31 the new text had not run live, because the eval needs a logged-in
  CLI.

## Revisit when

The live eval has run. If the skill still does not load, the wording was not
the cause.
