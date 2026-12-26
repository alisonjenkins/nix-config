# 0002. Measure without a headset, then ask for the user's verdict

- Status: Accepted
- Date: 2026-12-25

## Context

A headset check needs the user, takes minutes, and gives a short answer. Early
work used the user as the test loop: several changes per look, and vague
questions. The user asked more than once for a way to test without them.

Tests without a headset then failed in the other direction. Runs measured the
flat window, or a build where head look had quietly given up. A check said
"both eyes look clean" about a picture with 1 to 2 px of shift where up to 41
was wanted.

## Decision

`home/skills/vr-retrofit/testing.md` asks for a rig before the feature: a fake
head, a simulated headset, saved eyes and telemetry. Every run must prove that
the feature ran, and every checker must be tried on a known answer. Visual
faults close only on the user's own verdict. Until then the status is "headset
verdict pending". Each look tests one change and asks one concrete question.

No script ships with the skill yet.

## Alternatives rejected

- **Ask the user to look at each change.** Slow, and it stalls while they are
  away.
- **Trust the measurements alone.** They passed builds that still looked wrong
  in the headset.
- **Ship the existing check scripts.** Each is tied to one game's dump format.
  A general one should come from the next retrofit that needs it, with tests.

## Consequences

- The rig is work before the first visible result.
- Work can finish as "pending" and stay so until the user has time.

## Evidence

Four retrofits, 2026-12-02 to 2026-12-25. In the one that had the check, eye
shift matched the formula with a median error of 0.10 px over 1620 blocks.
Turning the drawn view by 60° left the game camera at 0.0° after the restore
fix, against 56° before it.

## Revisit when

Two retrofits share a dump format, so a common checker script is worth
shipping, or a measured pass predicts the headset verdict reliably.
