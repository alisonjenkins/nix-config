# 0069. Take the game workspace when a client connects, and read a Frame's stated resolution

- Status: Accepted, pending live test
- Date: 2026-11-29

## Context

A live test with a Steam Frame on 2026-11-29 showed two problems.

**The game opened on the desktop monitor.** Steam launched Road Rash at
11:33:04 and logged `Streaming started to frame` at 11:33:20. stream-mode
moved the `game` workspace only at the start marker, so the window opened on
DP-2 at 5120x1440 and the game kept that size after it was moved. A later
launch landed correctly only because its window appeared 8 seconds after the
marker. The stop marker also returns the workspace while the game is still
running, so the next launch from the headset's library raced again.

**The output stayed at the 1280x800 default.** The Frame logs, in
`streaming_log.txt`, right after the start marker:

```
Client resolution: 1280x720, maximum capture: 1280x720 -nan FPS
```

It never logs the capitalised `Maximum capture:` line the watcher reads, and
its `output size` reports were the video fitted into our output (1152x720), so
nothing was learned for it. Steam sent 1152x720 with bars at the sides.

## Decision

- `connect` borrows the game workspace as soon as the output is on. So does
  `unstage`, when a game exits after the stop marker and its client is still
  connected.
- Both skip a workspace that already holds a window. A Mac's Steam reconnects
  on its own, and taking the workspace then would move a game being played at
  the desk into an output nobody is watching. The start marker still borrows
  unconditionally.
- `Client resolution: WxH, maximum capture: WxH <fps> FPS` is parsed. The
  panel is learned at once, fitted inside the limit, and remembered for the
  next connect. `-nan` leaves the refresh as it was.

## Confirmed and assumed

Confirmed from ali-desktop's logs: the timings above, the Frame's line on all
12 of its streams since 2026-11-27, and the absence of any capitalised
`Maximum capture:` line for it.

Assumed: a launch from the Frame always follows a connect line, so the
workspace is in place before the game starts. A launch more than
`REMOVE_AFTER` (120s) after a stream stopped still finds the output off and
the target withdrawn. That case is unchanged.

## Alternatives rejected

- **Borrow at `Adding window … for process`.** That line comes once the
  window exists, which is too late: the 11:33 window was already on DP-2.
- **Keep the workspace borrowed through the stop marker.** A game left
  running by Stop Streaming would then sit on an output nobody watches until
  the output is turned off.

## Revisit when

A client that connects while idle (like the Mac) starts moving an empty
`game` workspace at the wrong moment, or Steam logs a launch line in
`streaming_log.txt` that comes before the game's window.
