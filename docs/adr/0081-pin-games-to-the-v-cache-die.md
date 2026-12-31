# 0081. Pin games to the V-Cache die, and trial the driver's cache mode

- Status: Accepted, cache mode pending a live trial
- Date: 2026-12-31

## Context

ali-desktop has a 9950X3D. One die (CPUs 0-7,16-23) has 96 MiB of L3, the
other (8-15,24-31) has 32 MiB and clocks higher.

In its default `frequency` mode, the `amd_3d_vcache` driver ranks every fast
core (206-236) above every cache core (166-201). scx_lavd 1.1.4 calls a CPU
big/little when the highest ranking is at least 1.3 times the lowest. Here it
is 1.42 times, so lavd takes the cache cores for little cores and steers
performance-critical tasks away from them. No lavd option changes that.

GameMode's `pin_cores` puts a game on the cache die, but only games launched
through it. It can also set the GPU level to `high`, while the VR session's
LACT profile (ADR 0070) needs `manual`. In practice it never touched that
profile: `gpu_device` was 0, which is the CPU's integrated GPU. The RX 9070 XT
is card 1.

## Decision

- `pkgs/vcache-run` runs a command on the CPUs with the largest L3. It reads
  sysfs, so it names no CPU and does nothing where the caches are equal. A
  failed pin is logged and the game still starts.
- steam-command-runner decides whether a launch is VR (runner ADR 0013) and
  uses `vr.preCommand` for those: `steamvr-ready`, `obs-gamecapture`,
  `vcache-run`, then `gamemoderun`. Flat games use GameMode's own pin. It knows
  VR-only games from Steam's own metadata, so none are listed here.
- GameMode leaves the GPU alone on ali-desktop
  (`modules.desktop.gaming.gamemodeGpu = false`), so LACT is the only thing
  that sets the 9070 XT, and VR games can use GameMode as well.
- The `x3d-cache` specialisation adds a boot menu entry with
  `amd_3d_vcache.x3d_mode=cache`. The normal entry is unchanged. It is a boot
  entry, not a runtime switch, because lavd reads the rankings once, at
  startup, and stopping lavd can hang (sched-ext/scx#4106).

## Confirmed and assumed

Confirmed: the driver takes `x3d_mode`; `vcache-run` pins to 0-7,16-23 on
ali-desktop; both boot entries evaluate.

Also confirmed, with a stand-in game and SteamVR down: the runner calls the
VR-only games VR and pins them, and calls the mixed ones flat.

Confirmed from the GameMode 1.8.2 source and this machine's log: all its GPU
calls went to device 0, and its pin picks the largest L3, like `vcache-run`.
Its renice was refused about 1,190 times because the priority was already -5,
probably set by ananicy-cpp, and its I/O priority was skipped as often. So
what it gives a VR game is the `performance` governor and split-lock
mitigation off.

Assumed until the trial: that `cache` mode flips lavd's big and little cores,
that `vcache-run` and GameMode's pin work together in a real game, and that
any of this improves frame times. No VR game has been launched this way in a headset yet.

## Consequences

- Flat games lose no GPU boost on the 9070 XT, because GameMode never gave
  them one.
- A VR game is only pinned when its Steam launch options go through the
  runner (`gamescope -- %command%`), and only with a runner that has ADR 0013.
- A pinned game gets 8 cores and 16 threads. One that needs more may slow.
- In `cache` mode other demanding work also moves to the cache die, so it can
  compete with a pinned game.
- The specialisation is a second system to evaluate. Remove it after the
  trial: make the parameter permanent, or drop it.

## Alternatives

- **Put the wrappers in each VR game's launch options.** The runner is where
  launches are told apart, so the choice belongs there, once.
- **Point GameMode at the 9070 XT** (`gpuDevice = 1`). Flat games would get
  the `high` level, but a VR game would then replace LACT's `manual`, and LACT
  puts it back only on a later DRM event. GameMode has no per-game switch.
- **Patch lavd** to ignore the ranking gap: a from-source scx build to carry.
  Only if the trial shows a need.
- **scx_x3d_vcache** (sched-ext/scx#4063): places tasks by measured cache
  misses. Unmerged, with no game results, on 2026-12-31.
- **scx_cake**: follows the same driver mode.
