# 0078. Follow the output Steam captures for a Steam Link VR stream

- Status: Accepted, pending live test
- Date: 2026-12-26
- Amends: [0025](0025-steam-link-vr-stream-lifecycle.md)

## Context

The desktop view in a Steam Frame turned diagonal twice, on 2026-12-23 and
2026-12-26: each row of pixels was shifted sideways from the one above.

0025 assumes Steam captures the virtual `steam` output. The portal decides
that, from a remembered choice. Here it remembered the monitor (`DP-2`):

```text
$ flatpak permissions screencast
screencast  <token>  steam  0x00  (..., 'Samsung Electric Company:LC49G95T:H4ZN802237' ...)
```

So Steam captured 5120x1440. Both times, another Steam client (`ali-mba`)
connected during the VR session. stream-mode enabled `steam` at that client's
size and published it as the target, and the display filter then told Steam
its desktop was 2142x960. SteamVR's desktop textures changed to 2142x960 in
the same second, and both reports fall inside those periods:

| Client connected | Textures at 2142x960 | Skew reported |
|---|---|---|
| 2026-12-23 12:22:23 | until 12:57:29 | 12:41 |
| 2026-12-26 08:18:21 | still so at 09:13:43 | 09:13:02 |

On 2026-12-23 an uncommitted build of this change withdrew the target at
12:57:29, and the textures were 5120x1440 again at 12:57:36. A later rebuild
without it brought the fault back.

The wrong target also maps Steam's absolute pointer onto `steam`, away from
what the headset shows.

## Decision

While SteamVR is streaming, stream-mode reads the capture size from
`PipeWire stream format changed (size: WxH, ...)`. When it matches an enabled
output other than `steam`, stream-mode returns the game workspace, turns
`steam` off and withdraws the target. extest and the display filter then pass
through, and the cursor is embedded in the captured output instead.

`steam` stays unused until SteamVR exits or a Remote Play stream starts,
however often the capture restarts or another client connects.

A size matching no output, or matching `steam`, changes nothing. Remote Play
is unchanged.

## Rejected

- Never publish a target while `vrserver` runs. It breaks the case where the
  portal grant is `steam`, and Remote Play while SteamVR is open.
- Revoke the portal grant so Steam asks again. It takes away the choice to see
  the real desktop in the headset, and the picker appears where a headset user
  cannot see it.
- Match the portal grant or niri's cast list instead of the size. The grant is
  not what a given capture used, and a cast list includes OBS and browser
  shares.

## Evidence

`TestOutputLifetime` and `TestResumeVrStream` in
`home/programs/linux-only/steam-stream-mode/tests/test_stream_mode.py`. Two of
them replay a client connecting after and before the monitor capture starts.

## Limits

- The step inside Steam that shears the image is not proven. The evidence is
  that the size mismatch and the skew happen together.
- When a client connects before the capture starts, its size is published until
  Steam logs the capture size, so the first few seconds can be wrong.
- With the target withdrawn, the launch shim treats a flat game as a desk
  launch and uses gamescope. It opens on the captured monitor. Not tested in a
  headset.
- An output with the same pixel size as `steam` cannot be told apart, and
  `steam` is kept.
- The portal grant also applies to Remote Play, which still expects `steam`.

## Revisit when

The log says the capture size matches no output, or the image skews while
SteamVR's textures match the capture size.
