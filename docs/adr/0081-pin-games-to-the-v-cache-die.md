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
through it. Two more of its settings did nothing for games here:

- **GPU level.** `gpu_device` was 0, the CPU's integrated GPU. The RX 9070 XT
  is card 1. Pointing GameMode at it would break VR: GameMode writes the level
  straight to sysfs, over the `manual` that the VR LACT profile (ADR 0070)
  needs.
- **Priority.** GameMode 1.8.2 raises a game only when its nice is exactly 0.
  Steam runs at -5 from its ananicy rule and games inherit that, so GameMode
  refused about 1,190 times.

## Decision

- `pkgs/vcache-run` runs a command on the CPUs with the largest L3. It reads
  sysfs, so it names no CPU and does nothing where the caches are equal. A
  failed pin is logged and the game still starts.
- steam-command-runner decides whether a launch is VR (runner ADR 0013) and
  uses `vr.preCommand` for those: `steamvr-ready`, `obs-gamecapture`,
  `vcache-run`, then `gamemoderun`. Flat games use GameMode's own pin. It knows
  VR-only games from Steam's own metadata, so none are listed here.
- LACT is the only thing that sets the 9070 XT. `modules.gamemodeGpuProfile`
  runs a unit from GameMode's hooks (ADR 0079) that holds the `Game` LACT
  profile (`high`) while a game runs, and turns off GameMode's own GPU
  settings. The hold gives way to SteamVR (`lact-hold-profile --yield-to`),
  so VR games can use GameMode as well.
- `modules.gamePriority` gives games nice -10. A GameMode patch raises any
  game that starts between that and 0, and ananicy's game rules use the same
  number so the two don't fight.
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
So what it gives a VR game is the priority, the `performance` governor and
split-lock mitigation off. Its I/O priority is still skipped.

Confirmed in VMs: `nix build .#game-priority` runs the patched GameMode with
ananicy-cpp. `nix build .#gamemode-gpu-profile` runs the real hooks and lactd
through a VR session that starts and ends mid-game. That VM has no GPU, so it
shows the active profile, not the clocks.

Assumed until the trial: that `cache` mode flips lavd's big and little cores,
that `vcache-run` and GameMode's pin work together in a real game, and that
any of this improves frame times. No VR game has been launched this way in a
headset yet. `high` has not been run on the 9070 XT with its -40 mV undervolt,
and that card has hung at deeper undervolts. If it hangs, set the `Game`
profile's `performance_level` to `auto` first.

## Consequences

- Flat games now run the 9070 XT at its highest clocks, which draws more power
  in light games.
- Games at -10 outrank the browser and Signal, which ananicy puts at -7.
- When SteamVR closes mid-game, the boost returns within 30 seconds.
- If GameMode itself crashes mid-game, the card stays at `high` until the next
  game ends, like the nix-daemon cap in ADR 0079.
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
- **Point GameMode at the 9070 XT** (`gpuDevice = 1`). A VR game would replace
  LACT's `manual`, and LACT puts it back only on a later DRM event. GameMode
  has no per-game switch.
- **Drop ananicy's Steam rule** instead of patching GameMode. Steam and its
  downloads would lose their priority, and a game started from any other
  raised process would still be refused.
- **Patch lavd** to ignore the ranking gap: a from-source scx build to carry.
  Only if the trial shows a need.
- **scx_x3d_vcache** (sched-ext/scx#4063): places tasks by measured cache
  misses. Unmerged, with no game results, on 2026-12-31.
- **scx_cake**: follows the same driver mode.
