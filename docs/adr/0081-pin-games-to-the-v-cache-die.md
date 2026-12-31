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
through it. VR games launched with `steamvr-ready %command%` are not (ADR
0070).

## Decision

- `pkgs/vcache-run` runs a command on the CPUs with the largest L3. It reads
  sysfs, so it names no CPU and does nothing where the caches are equal. A
  failed pin is logged and the game still starts.
- `steamvr-ready` starts its game through it.
- The `x3d-cache` specialisation adds a boot menu entry with
  `amd_3d_vcache.x3d_mode=cache`. The normal entry is unchanged. It is a boot
  entry, not a runtime switch, because lavd reads the rankings once, at
  startup, and stopping lavd can hang (sched-ext/scx#4106).

## Confirmed and assumed

Confirmed: the driver takes `x3d_mode`; `vcache-run` pins to 0-7,16-23 on
ali-desktop; both boot entries evaluate.

Assumed until the trial: that `cache` mode flips lavd's big and little cores,
and that either change improves frame times.

## Consequences

- A pinned game gets 8 cores and 16 threads. One that needs more may slow.
- In `cache` mode other demanding work also moves to the cache die, so it can
  compete with a pinned game.
- The specialisation is a second system to evaluate. Remove it after the
  trial: make the parameter permanent, or drop it.

## Alternatives

- **Patch lavd** to ignore the ranking gap: a from-source scx build to carry.
  Only if the trial shows a need.
- **scx_x3d_vcache** (sched-ext/scx#4063): places tasks by measured cache
  misses. Unmerged, with no game results, on 2026-12-31.
- **scx_cake**: follows the same driver mode.
