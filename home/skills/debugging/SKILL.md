---
name: debugging
description: >-
  Use when something is broken, crashing, throwing an error, failing intermittently, behaving differently in one environment than another, when a change you made (an env var, a config, a fix) had no effect, or when every check you run says it is fine but it plainly is not. Also for finding a root cause. Not for a platform-driven investigation (see observability) or a deploy/activation failure (see infra) — both apply this same method: reproduce, probe the layer closest to the fault, use a positive control, diff the working path against the failing one.
metadata:
  summary: "Use when something is broken, crashing, failing, erroring, stopped working or a change had no effect: find the root cause; probe the closest layer."
---

# Debugging

Debugging is a loop: reproduce, hypothesize, change one thing, verify. This
family's
contribution is the part that loop doesn't cover on its own: **which evidence
to trust.**

## The method

1. **Reproduce it deliberately** before theorising. A bug you cannot summon on
   demand cannot be confirmed fixed either.
2. **Probe the layer closest to the fault.** Every layer above the broken one
   can report health: caches, health checks, connection state and summary
   metrics are all one step removed from what is actually wrong.
3. **Run a positive control.** Before concluding "X does not work", prove your
   test method can detect X working at all. Otherwise you are debugging your
   own harness.
4. **Diff the working path against the failing one.** If the same operation
   succeeds one way and fails another, that asymmetry *is* the finding. Do not
   declare the component broken when a sibling path proves it is not.
5. **Change one thing, and confirm it took effect**: not that the symptom went
   away, which has many causes.

## Before any of that

- **Don't panic.** Under pressure, slow down and read what is actually
  reported: the whole message, the whole stack trace, the timestamps. Do not
  start changing things. The answer is usually already in the output, unread.
- **Start with your change, work outward.** Your change, your code, your
  configuration, your dependencies, and only then the platform — cheapest and
  most likely first, not "the platform is never at fault." Third-party bugs
  are real (a networking layer, a driver, a storage tool can all genuinely be
  broken); the point is escalating with a reproduction in hand, not ruling the
  platform out as a suspect on principle.
- **Fix the problem, not the blame.** Whether the fault is yours, a library's
  or the user's is irrelevant until it is fixed, and deciding early narrows the
  search to the wrong place. Note it afterwards if it matters.
- **Run the diagnostic yourself.** Don't ask the user to paste output you can
  get by running the command — only ask when the check needs access you don't
  have (their browser session, a device only they hold, a UI you can't drive).
- **Report the full current state, not the delta.** Rechecking something that
  changes over time (certs, alerts, VMs, open issues) — give the complete list
  of what needs attention now, not just what changed since the last check. A
  delta hides anything that was already broken.

## The habit that catches the most

Ask: *what would this look like if the thing I trust were lying?* Then check
that thing directly. Most long debugging sessions are spent re-verifying layers
that were never broken, because the first green signal was believed.

## Routing

| Situation | Read |
|---|---|
| Everything reports healthy but the system is not, or a remote device looks offline | [false-signals.md](false-signals.md) |
| Deciding where to measure, in a stack or across a boundary | [layers.md](layers.md) |
| Confirming a fix actually applied, before claiming it works | [verifying-a-fix.md](verifying-a-fix.md) |

## Related

- Writing the fix once you understand it: the `programming` skill.
- Pinning the behaviour so it cannot regress: the `testing` skill.
- Infrastructure and cluster-specific failure modes: the `infra` skill.
