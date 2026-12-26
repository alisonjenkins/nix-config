# 0077. Start recommended work without asking, and give every wait a wake

- Status: Accepted
- Date: 2026-12-19

## Context
Decision 0076 (2026-12-18) told agents to keep working after a question.
It went live on ali-desktop at 2026-12-18T20:24Z. A review of the
overnight transcripts (2026-12-18T19:28Z to 2026-12-19T08:00Z) found it
mostly held: no false "offline" claims, and most threads ran on their own.
Two gaps remained.

1. **Recommended work still ended on a question.** At 2026-12-19T07:47Z a
   thread wrote "Recommended: I do the read-only part now", then asked
   "Shall I start the read-only work?". It said it had held off because
   the work would take a few hours. The work was read-only, so nothing
   needed approval. The owner had to reply (07:49Z) before it began. 0076
   covers a question with a recommended answer, but not a step the agent
   itself recommends and could just start.
2. **A wait with nothing to wake it.** At 2026-12-19T05:57Z a merge-queue
   thread reported that one PR's rebase "waits for" another PR to land.
   Nothing was set to notice the landing. The other PR was still open at
   about 08:03Z, and the rebase had not started.

## Decision
1. Work an agent recommends that is read-only or can be undone is not a
   gate. The agent starts it and says so. Its size is no reason to wait.
   Only the steps after it that are live, irreversible or outward-facing
   wait for the owner.
2. When an agent says work waits for something (a PR, CI, another
   session, a deploy), it sets what wakes it: a background
   `gh event listen`, a watcher, or a scheduled check. Where the host app
   already watches the thing (the desktop app's PR Auto-fix), the agent
   relies on that and does not poll. Otherwise it says plainly that
   nothing is watching.

Both rules go in the `workStyle` mandate (`home/programs/shared-mandates.nix`)
and in the `requirements` skill ("Asking does not stop the work"), with an
eval each and phrase checks in `checks.mandates`.

## Alternatives rejected
- **Fold rule 1 into 0076's wording only.** 0076's text is about questions
  to the owner; the 07:47Z thread had a recommended answer and still asked.
  The case needs its own line.
- **Put rule 2 only in the git merge-train docs.** Waits also happen on CI,
  deploys and other sessions. The mandate catches all of them.
- **Always poll.** Some hosts forbid self-polling and already watch PRs.
  The rule names the host's watch as one valid wake.

## Consequences
- Agents may spend hours on read-only work the owner would have skipped.
  That work is cheap to drop; idle hours are not.
- More background watchers. Each one should end when its event fires.

## Evidence
- Overnight review, 2026-12-19T08:01Z to 08:05Z, ali-desktop transcripts.
- Evals: `home/skill-evals/requirements/starts-recommended-work/`,
  `home/skill-evals/requirements/wait-needs-wake/`.

## Revisit when
- A thread still asks before starting reversible work it recommended.
- A promised follow-up stalls with no wake set.
- Claude Code or the desktop app adds a native "wake me when" primitive.
