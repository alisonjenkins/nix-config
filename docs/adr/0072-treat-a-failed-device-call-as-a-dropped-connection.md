# 0072. Treat a failed device call as a dropped connection, not an offline device

- Status: Accepted
- Date: 2026-12-02

## Context

Claude agents in the desktop and web apps reach ali-desktop through Remote
Control and folder access. They kept telling Alison the device "went
offline" when it had not. The cause is in the Claude product, not in this
repository: its connections to the device drop and redial on their own, and
an agent whose tool call lands in a gap reads the error as a dead machine.

The desktop app's own logs on ali-desktop show four kinds of gap:

| Gap | How often | How long |
|---|---|---|
| Folder-access stream ended by the server (`the device's stream is not open (CCR ended it)`) | about every 25-30 min, ~155 times since 2026-11-29T19:44Z | redial in 1-10 s; a few took 67-98 s after `no bytes for 45 s` |
| Tool bridge websocket closed (`socket closed: 1006`) | 34 times in the same window | reconnect in 1.5-3.4 s |
| Remote Control session idles between turns, then is redispatched | every turn | until the next message |
| Tool call stalls with heartbeats (`stalled turn moving again after Ns (tool heartbeats: yes)`) | 397 times 2026-11-21 to 2026-12-02, 9-143 a day | 90-597 s, median 161 s |

From 2026-11-07 to 2026-11-21 Remote Control also logged a `folder_taken`
registration failure every minute (19,017 lines). That has stopped.

None of this is fixable from here. What is fixable is how agents read it.

## Decision

Tell agents, in every place that reaches them, that a failed device call is
a dropped connection until shown otherwise:

1. **Mandate.** One line in `workStyle` in
   `home/programs/shared-mandates.nix`, next to Tenacity: retry with backoff
   for 2+ minutes and re-check before saying a device is offline. It lands
   in `~/.claude/CLAUDE.md` on every host and in the cloud kit's
   `CLAUDE.md` (`docs/cloud-kit.md`).
2. **Skill.** A "Remote devices and agent connections" section in the
   `debugging` skill's `false-signals.md`, with the retry and re-check
   steps and the reporting wording ("the connection dropped").
3. **Project instructions.** claude.ai chats, and cloud sessions whose
   environment does not run the cloud kit, load neither of the above. Alison pastes this into each project's
   instructions (and, if wanted, her claude.ai personal preferences):

   > ali-desktop's Remote Control and folder-access connections drop and
   > redial on their own, often for 1-10 s and sometimes for a few
   > minutes. A failed device tool call is not proof the device is
   > offline. Retry with backoff for at least 2 minutes, then re-check
   > with `list_devices` or `get_device_info` and one small read. Only say
   > the device is offline after several failures spread across that
   > window, and quote the error you saw.

## Alternatives rejected

- **Skill only.** claude.ai chats never load the skills or mandates. Cloud
  Claude Code sessions get both only when their environment runs
  `cloud-kit-bootstrap`; whether the Claude projects' cloud environment
  does was not checked. The paste-in text covers both gaps.
- **A hook that retries device calls.** The device tools run in the
  product's harness, outside anything home-manager configures.
- **Keeping the desktop app awake or restarting it on a timer.** The
  server ends the stream; the device side is already redialling within
  seconds.

## Consequences

- An agent may wait up to a couple of minutes before admitting a real
  outage. That is cheaper than abandoning work on a live device.
- The project-instructions text must be pasted by hand and kept in step
  with this record.

## Evidence

- `~/.config/Claude/logs/main.log` on ali-desktop: `[remote-devices-stream]`
  and `[remote-tools-device]` lines, 2026-11-29T19:44Z to 2026-12-02.
- `~/.config/Claude/logs/remote-control.log`: stall, redispatch and
  `folder_taken` lines, 2026-11-07 to 2026-12-02.
- `get_device_info` was served 483 times in `main.log`, so the re-check is
  cheap and already common.

## Revisit when

The app's logs stop showing server-ended streams and 1006 closes, or the
product starts retrying device calls itself.
