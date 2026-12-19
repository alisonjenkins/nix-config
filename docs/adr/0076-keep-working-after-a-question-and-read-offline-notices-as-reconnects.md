# 0076. Keep working after a question, and read "went offline" notices as reconnects

- Status: Accepted
- Date: 2026-12-18

## Context
The owner reported (2026-12-18) losing hours of work time in two ways:

1. Claude says ali-desktop "has gone away" when it has not.
2. Claude asks a question and ends its turn, so nothing happens until the
   owner comes back, often hours later.

Decision 0072 (2026-12-02) already targeted the first. It added a mandate
line, a `debugging/false-signals.md` section, and paste text for the Claude
Projects instructions. It did not hold, for four reasons:

- **The paste text was never applied.** The project's instructions were
  still empty on 2026-12-18.
- **The misreports mostly come from a different signal.** Claude Projects
  posts thread events such as "~/git went offline" / "A member's own session
  went offline; messages wait for it" when the Remote Control session idles
  or its stream drops. They clear on their own (for example offline at
  2026-12-02T08:53Z, back at 09:02Z). The project coordinator read one of
  these on 2026-11-26 as "the ali-desktop sessions are offline". 0072 only
  covered failed tool calls.
- **The only skill text lived in `debugging`,** which loads while debugging,
  not while a thread is waiting on a device.
- **The cloud coordinator does not load this repo's CLAUDE.md or skills.**
  Only the project instructions reach it.

For the second problem, the mandate said "Ask only when genuinely blocked"
but nothing about what to do after asking. Worse, the third-party
`superpowers` plugin injects `using-superpowers` into every session, which
sends creative work through `brainstorming`. That skill has a hard gate:
no implementation until the user approves a design, one question at a time,
"wait for the user's response". `executing-plans` says "stop and ask" and
`finishing-a-development-branch` waits for confirmation. Several of this
repo's own skills also said "stop and ask" for cases that can be undone.

## Decision
1. **Mandate (`shared-mandates.nix`, workStyle).** Two Communication lines:
   - asking never ends the work while independent work remains: post the
     question with a recommended answer, keep going on that answer if it can
     be undone, otherwise on the parts that don't depend on it;
   - these mandates outrank third-party approval gates (named), while the
     real gates stay: live infra, irreversible or outward-facing steps,
     unapproved merges, merge-train approval, audio tests.

   The device line gains the "session went offline" case: say "the session
   is reconnecting", never "your PC is offline".

   workStyle also renders into the cloud kit, so cloud sessions that use it
   get the same lines.
2. **`requirements` skill:** new section "Asking does not stop the work",
   including Claude Projects threads.
3. **`debugging/false-signals.md`:** the "went offline" notice case, and a
   note that retrying a failed call is not polling.
4. **Skill lines that stopped on reversible choices now proceed:**
   - `git/SKILL.md`: confirming before a rebase applies to shared branches,
     not to your own PR branch (the merge route rebases it anyway);
   - `git/merge-conflicts.md`: resolve the other hunks, ask about the one,
     take the recommended side on an unpushed branch;
   - `process-todo`: assume, note, do; leave only irreversible items open.
5. **Project instructions.** The owner pastes the text below into the AI
   Skills project's settings (and any other project that uses ali-desktop).
   This is the only route that reaches the cloud coordinator.

### Paste text for Claude Projects instructions

> ali-desktop is on almost all the time. Its Remote Control and
> folder-access connections drop and redial on their own, for seconds or a
> few minutes. A "~/git went offline" or "session went offline" notice means
> the session is reconnecting, not that the PC is off: messages wait and are
> delivered when it is back. Never tell me my PC is offline from that notice.
> A failed device call is not proof either: retry with backoff for at least
> 2 minutes, re-check with `list_devices` or `get_device_info` and one small
> read, and quote the error if it still fails.
>
> Keep work moving while I am away. When you need to ask me something, ask
> with your recommended answer, then keep working: on that answer if it can
> be undone, otherwise on everything that does not depend on it. Only
> irreversible or outward-facing steps (production, merges I have not
> approved, messages to other people) wait for me.

## Alternatives rejected
- **Hide `superpowers:brainstorming` with `skillOverrides`
  (`user-invocable-only`).** That key format is verified for
  `anthropic-skills:` only, and `using-superpowers` still tells the model to
  invoke brainstorming, so a hidden skill would leave a dangling instruction.
  `using-superpowers` itself says user CLAUDE.md instructions win, so a
  mandate line that names the gates is enough and keeps brainstorming
  available when the owner wants to co-design.
- **Drop the superpowers plugin.** Its other skills (TDD, verification) are
  still useful.
- **A hook that blocks ending a turn on a question.** Too blunt: some turns
  genuinely end on a question, and the hook cannot tell which.

## Consequences
- Claude will sometimes build on a recommended answer the owner then
  changes. That costs a redo of reversible work, which is cheaper than idle
  hours.
- The real approval gates are unchanged; the mandate names them so "keep
  going" is not read as "skip approval".
- The cloud coordinator behaves differently only once the paste text is in
  the project instructions.

## Evidence
- Owner report, AI Skills project thread, 2026-12-18T18:56Z.
- Project instructions empty, confirmed by the coordinator 2026-12-18.
- Coordinator message on 2026-11-26 calling the sessions offline after a
  "went offline" event.
- Tests: `checks.mandates` (`flake-modules/mandates-tests.nix`) checks the
  rendered lines;
  `home/skill-evals/requirements/keeps-working-after-asking` and
  `home/skill-evals/debugging/device-call-failed` grade the behaviour.

## Revisit when
- A thread still stops on a reversible question, or still reports the PC
  offline, after the paste text is applied: find which context it ran with.
- Claude Projects changes the wording or meaning of its offline events.
- Extended by 0077 (2026-12-19): start recommended reversible work
  without asking, and give every wait a wake.
