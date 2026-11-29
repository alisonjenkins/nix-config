# 0068. Preload extest for the 64-bit Steam client

- Status: Accepted
- Date: 2026-11-29

## Context

[0006](0006-extest-remote-play-input.md) preloads a patched extest into the
Steam client, which turns Remote Play's XTEST mouse into a uinput device and
pins its positions to the `steam` output. It was built from `pkgsi686Linux`
because the client making the XTEST calls was the 32-bit
`ubuntu12_32/steam`.

On 2026-11-29, streaming from a Steam Frame, the pointer landed on DP-2 and
clicked windows there. The checks on ali-desktop showed:

- The only client process was `steamrt64/steam`, which is 64-bit. No
  `ubuntu12_32/steam` was running.
- `LD_PRELOAD` and `EXTEST_TARGET_OUTPUT=steam` were set correctly.
- The journal had, at every Steam start:
  `ld.so: object '…extest-1.0.2/lib/libextest.so' from LD_PRELOAD cannot be preloaded (wrong ELF class: ELFCLASS32): ignored.`
- `libextest` was in no process's maps, and no `extest fake device` existed.

So input reached niri unmapped, spread over the bounding box of every output.
Clicks on DP-2 also took focus from the game, and Steam switched from game
capture to desktop capture each time.

## Decision

Build the same patched extest for both ABIs, and list both in `LD_PRELOAD`.
The loader takes the build that matches each process and skips the other,
which costs one "wrong ELF class" line per process. This is how the display
filter is already listed (`lib/` and `lib64/` of
`steam-display-filter-multiarch`). Listing both paths, rather than one `$LIB`
path, also lets pressure-vessel stage both into its container.

The 32-bit build stays, in case a 32-bit client or helper ever makes the
calls again.

## Confirmed and assumed

Confirmed: everything under Context, read from ali-desktop on 2026-11-29.

Assumed, to be checked after the switch:

- The patch builds and its unit tests pass on x86_64. Nothing in it is
  pointer-width specific (all coordinates are `i32`).
- XTEST calls are made from the 64-bit client, so the fake device appears
  there. If the calls come from another process, the device still will not
  appear, and the next step is to find which process calls `XTestFake*`.

## Consequences

Check with `grep -c libextest /proc/<steamrt64/steam pid>/maps` and the
`extest fake device` node, as described in
[remote-play-troubleshooting.md](../remote-play-troubleshooting.md#is-the-current-extest-loaded).
A comment in `flake-modules/hosts/ali-desktop/default.nix` says the 32-bit
client launches steamwebhelper. That is history now, but the reason for
listing both ABIs still holds.
