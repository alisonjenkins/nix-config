# 0075. Nudge towards faster routes with silent Bash hooks

- Status: Accepted
- Date: 2026-12-18

## Context
A 30-day trace audit on ali-desktop (2026-12-18) found sessions losing
wall-clock time to slow choices, not to tokens. Foreground commands the
harness had to auto-background, plus poll loops on them, blocked sessions for
about 24.5 h. 302 foreground poll loops (`until grep ...; do sleep N; done`,
`while kill -0`) and 88 `gh pr checks --watch` or sleep-on-CI waits added
more. PR 1374 put fast-by-default rules in the `testing`, `ci`, `delegation`
and `nix-config-workflows` skills. A skill only helps once it is loaded,
though, and these choices are made mid-task.

The owner asked for this to be quiet (token efficient, no narration). When
the slow thing is the tooling, Claude should look into a fix in parallel.

## Decision
`pkgs/claude-time-hooks` installs two command hooks on `Bash`, wired in
`home/programs/claude-code/default.nix`:

- `pre` (PreToolUse) records the call's start time under
  `$XDG_RUNTIME_DIR/claude-time-hooks-<uid>/<session>/<tool_use_id>`
  (`TMPDIR` when there is no runtime directory). The root is used only when
  it is a real directory owned by the user with mode `0700`, and the write
  never follows an existing name, so another local account cannot read the
  timings or redirect the write. If the
  command polls, it adds one line of context saying to use
  `run_in_background` and the exit notification instead.
- `post` (PostToolUse) reads that start time. A call that blocked for 9
  minutes or more (`CLAUDE_SLOW_STEP_SECONDS`, below the 10-minute
  foreground cap so a call that hits the cap counts) gets one line asking for a
  background sub-agent that looks for a faster route while the task carries
  on. A call over ~100 s that the harness had to background, and that was not
  started with `run_in_background`, gets a hint to background it up front.

Both hooks print nothing otherwise, never block a call, and always exit 0.

## Alternatives rejected
- **More skill text only.** It is loaded whether or not it is needed, and it
  is missed when the matching skill does not fire.
- **Blocking polls (exit 2 or `permissionDecision: deny`).** Polling outside
  state (a pod, a remote host, a deploy) is legitimate, and a heuristic
  cannot always tell the two apart. Commands that name `kubectl`, `ssh`,
  `curl` and similar tools are not flagged at all.
- **A Claude Code mod.** The repo has no mods yet. Plain command hooks
  already run on every surface that loads `settings.json` and are tested
  with bats.

## Consequences
- About 5 ms of `jq` per Bash call, and a state file that is deleted on
  PostToolUse, or after a day if PostToolUse never comes.
- The notes ask Claude not to mention them to the user.
- Only foreground time is seen. PostToolUse fires when a call returns or
  is backgrounded, so a job that then runs for hours in the background, such
  as a full mutation pass, never trips the nudge. The skill rules carry that
  case.
- The measured time starts at PreToolUse, so it includes any wait for a
  permission prompt. A long wait for approval can draw a false nudge.

## Evidence
- `pkgs/claude-time-hooks/tests/claude-time-hooks.bats`: 30 cases, run by
  the package build (`doCheck`), plus `shellcheck`.
- The audit figures are in the project's 2026-12-18 audit and PR 1374.

## Revisit when
- The weekly review shows no drop in auto-backgrounded calls or poll loops
  two weeks after this lands. That would mean the notes are ignored, and a
  stronger form (blocking, or a mod) is due.
- Claude Code adds a duration to the PostToolUse input. The state file is
  then unnecessary.
