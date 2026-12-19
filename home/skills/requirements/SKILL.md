---
name: requirements
description: >-
  Use before starting work when the request names a solution not a problem ("add caching", "make it faster", "clean this up", "refactor this"), a term could mean two things, you are about to guess which reading was meant, or you cannot say in one sentence what is wrong today and for whom. Also when a constraint looks impossible. Not for choosing the shape once the problem itself is clear (see design).
metadata:
  summary: "Use before starting when the request names a solution not a problem ('add caching', 'make it faster', 'clean this up'), is ambiguous, or you would guess."
---

# Requirements

## If you got here and the ask was clear

Say so in one line and carry on. This skill fires on a cheap check, so it will
sometimes fire on a request that was fine; that is the intended cost. Do
**not** manufacture a clarifying question to justify having read it. An
unnecessary question costs the user a round trip; an unnecessary read costs
nothing.

## Nobody knows exactly what they want

Not from carelessness: wanting something precise requires seeing something
concrete first. A request is the start of a feedback loop, not a
specification. Expect the real requirement to appear once there is something
to react to, and make the first cut cheap to react against.

This does not license guessing. It licenses producing something concrete
quickly and saying plainly what you assumed.

## Separate the problem from the solution

Most requests arrive pre-solved. "Add a cache" is a solution; the requirement
underneath is "the page takes four seconds". Find the requirement, because:

- the proposed solution may not address it (the four seconds may be one slow
  query, not repeated work);
- the requirement is stable and the solution is not, so it survives the next
  three refactors;
- solving the stated solution instead of the stated problem is the most common
  way to deliver something correct and useless.

Ask "what goes wrong today, for whom?" If you can answer that, you have the
requirement. If not, you are implementing a guess.

**This is not permission to substitute your own idea for theirs.** When the
user names a solution and it addresses the problem, build what they asked for.
Raise the mismatch in a sentence, then proceed with their decision if they
reaffirm it.

## Ask or assume?

The default is **assume, state, proceed**. A working mandate, not a style
preference. Blocking on a question costs the user a round trip and usually
delivers nothing.

Block only when proceeding under any assumption would be unsafe, destructive,
or would make the whole deliverable useless if wrong. Everything else:

1. Do all the work that does not depend on the answer.
2. For the part that does, pick the reading a careful colleague would pick.
3. State the assumption where the user will see it, in one line.

| Excuse | Why it doesn't hold |
|---|---|
| "Asking is safer, I'll just check" | An unneeded question costs the user a round trip; assume-state-proceed is the default for a reason |
| "This is basically what they'd want anyway" | If it's genuinely that low-stakes, that's the case for proceeding — state the assumption, don't skip stating it |

When you do have to ask, ask about the *problem*, not the implementation.
"Should this apply to archived records too?" is answerable; "should I use a
hash map or a btree?" is your job.

## Asking does not stop the work

The user is often away for hours. A turn that ends on a question leaves the
work idle for all of them (decision 0076). So when you ask:

1. Put the question with your recommended answer, one line each.
2. Keep working in the same turn. If the recommended answer can be undone
   later (a branch, a draft, a file edit, an open PR), build on it now and
   say so. If it cannot, do every part that does not depend on it.
3. End the turn only when nothing independent is left. Then say what is
   done and the one thing that is waiting.

This holds in Claude Projects threads too: post the question (or a decision
card) and carry on.

### Work you recommend is not a question

If you would recommend a step, and it is read-only or can be undone, do not
ask "shall I start?". Start it and say you have (decision 0077). Reading
code, a write-up, a local branch or a draft all count. Its size does not make
it a gate: "a few hours of work" is a few hours the user would otherwise lose.

Example (2026-12-19): a thread wrote "Recommended: I do the read-only part
now and send you the exact fix plan", then ended with "Shall I start the
read-only work?". It had held off "because it's a few hours of work". The
owner had to reply before anything happened. The right turn starts the
read-only part and posts the plan when it is done.

Only the steps after it wait: building or testing on real hardware,
anything live, anything outward-facing.

### A wait needs a wake

When you write that work "waits for" something (a PR to land, CI, another
session, a deploy), make sure something will wake you when it happens:

- `gh event listen --resource <pr-url> --event com.github.pull_request.state.changed.v1`
  in the background for a PR;
- a background watcher script, or a scheduled check for state nothing pushes;
- the host app's own watch, where it has one (the desktop app's PR Auto-fix):
  then do not poll it yourself.

If none of these fits, say plainly "nothing is watching this; it needs a
nudge". A promise with no wake reads as in hand, and stays idle until
someone notices (decision 0077).

| Excuse | Why it doesn't hold |
|---|---|
| "I'll wait so I don't build the wrong thing" | Reversible work on the recommended answer costs little to redo; idle hours cost more |
| "Another skill says to wait for approval" | The user's mandate outranks third-party gates; only irreversible or outward-facing steps wait |
| "It's a big piece of work, so I'll check first" | Size is not risk. Read-only or reversible work goes ahead; only what cannot be undone waits |
| "I'll pick it up once X lands" | Only if something wakes you when X lands. Otherwise nobody does |

## Constraints are usually assumed, not real

When something looks impossible, the blocking constraint is often one you
imported rather than one stated. List the constraints and mark each *given* or
*assumed*. The assumed ones are where the solution is.

Ask of each: is this required, and what does relaxing it cost? Frequently
"nothing, nobody ever needed that".

## Policy is metadata

Write down the rule, not today's answer to it. "Only admins may delete" is a
requirement; `if user.id == 1` is a hardcoded snapshot that is wrong the first
time the org chart changes. Where the rule can be data or configuration, put
it there; see the `design` skill's `reversibility.md`.

## Keep the words stable

Use the project's own vocabulary, one term per concept. If the codebase says
*tenant*, do not introduce *customer* for the same thing in a new module, a
comment, or a commit message. Where a term is genuinely ambiguous in the
project, pin it once, in the module doc or the repo's docs, and use it
consistently rather than re-explaining it at each site.

## Related

- **Exploring a feature's shape together**, when the user wants to co-design
  before any code: one question at a time, propose 2-3 approaches with a
  recommendation, get their approval section by section before starting.
  This skill judges and sharpens a request that has already arrived; the
  co-design loop above elicits one that hasn't.
- Turning the settled requirement into a structure: the `design` skill.

## Source

Adapted from The Pragmatic Programmer, 20th Anniversary Edition
(Thomas & Hunt), tips 75-81. Full tip list: https://pragprog.com/tips/
