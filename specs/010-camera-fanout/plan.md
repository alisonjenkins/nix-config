# Implementation Plan: Camera fan-out

**Branch**: `docs/camera-fanout-design` | **Date**: 2026-12-02 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `specs/010-camera-fanout/spec.md`

## Summary

One Rust daemon, `camera-fanout`, owns the OBSBOT Tiny 2 Lite on ali-desktop.

- It captures 1080p60 MJPG and decodes each frame once on the CPU, straight to planar YUV.
- It scales once per output size, then packs YUYV directly into each loopback's mmap'd kernel buffer.
- One loopback per consumer: Zoom, spare, opentrack, and two PipeWire-visible slots (OBS 1080p60, browsers 720p30).
- PipeWire reads slots 5 and 6 through its own v4l2 monitor, the daemon-node path that works. The physical camera is hidden from it.
- Recovery is built in: stall reopen, unplug backoff, watchdog.
- After the first working version, flamegraphs pick every optimisation.

`modules.virtual-cameras` gains a `source = "device"` mode and per-slot options. Hosts that keep `source = "pipewire"` render exactly as before.

## Technical Context

**Language/Version**: Rust, edition 2021, the nixpkgs `rustc` (`rustPlatform.buildRustPackage`). Nix for the module.

**Primary Dependencies** (versions current on crates.io 2026-12-02; see [research.md](./research.md)):

| Crate | Version | Use |
|---|---|---|
| `turbojpeg` | 1.5 | `Decompressor::decompress_to_yuv`: MJPG to planar YUV, no RGB step |
| `fast_image_resize` | 6.2 | SIMD scale of single-channel `U8` planes |
| `rustix` | 1.1 | `ioctl`, `poll`, `mmap`, `open`; V4L2 ioctls written in-crate |
| `sd-notify` | 0.5 | `READY=1`, `WATCHDOG=1` |
| `clap` | 4 | `--device --input --output` flags |
| `tracing` + `tracing-journald` | current | structured journal lines |
| dev: `criterion`, `proptest` | current | benches, pack property tests |

System: `libjpeg-turbo` (nixpkgs), linked by `turbojpeg`.

**Storage**: N/A. Golden test frames are checked in under `pkgs/camera-fanout/tests/fixtures/`.

**Testing**: `cargo test` (unit, property, fake-device), `criterion` benches, a `nixosTest` VM test, a Nix eval check of the module, `just check`, live checks in [quickstart.md](./quickstart.md).

**Target Platform**: Linux x86_64, ali-desktop (CachyOS kernel, v4l2loopback 0.15.4, PipeWire 1.6.x, WirePlumber 0.5).

**Project Type**: Single-binary system daemon plus a NixOS module change.

**Performance Goals**: 60 fps input with no dropped camera frames. Decode plus scale plus pack under the 16.7 ms frame budget on one thread.

**Constraints**: CPU below the gst baseline at the same outputs; RSS under 30 MB; no allocation per frame; no GPU decode; no blocking on any reader.

**Scale/Scope**: One camera, five written slots (2-6), one host.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle | Status | How |
|---|---|---|
| I. Atomic, revertable history | Pass | Tasks land as separate commits: package, module options, WirePlumber rules, host switch, old-bridge removal, ADR. Each builds alone. |
| II. Test first, evidence before done | Pass | Pack, scale, reopen and skip-slot paths start as failing tests. Fake device trait covers recovery without hardware. VM test and live checks give the evidence. |
| III. IaC, live changes by consent | Pass | All config in the flake. The profiling `sysctl` loosening is a manual, temporary user action (FR-019), never in config. Stopgap `vcam2-direct` removal is done after asking. |
| IV. Errors carry context | Pass | Every ioctl error is wrapped with device path, ioctl name and errno. `cargo fmt --check` and `clippy -D warnings` in the package's `checkPhase`. No `unwrap` outside tests and `main`. |
| V. Right altitude, single source | Pass | Slot table lives once in the module; the unit's `--output` flags, the modprobe line and the WirePlumber rules render from it. No multi-camera generality. |
| VI. Record the why | Pass | ADR 0072 plus `docs/camera-fanout-profiling.md` in the same PR. |
| VII. Fork patches generated | N/A | No kernel or upstream patch (option B rejected). |

No violations. Complexity Tracking left empty.

**Post-design re-check (after Phase 1)**: still passes. The in-crate ioctl module is about ten ioctls, used once; not a speculative abstraction. The `Device` trait exists for the fake in tests, which is its second use.

## Design

### Frame path, per camera frame

1. `poll()` the camera fd (2 s timeout), then `VIDIOC_DQBUF` an mmap buffer holding one MJPG frame. No copy.
2. `turbojpeg` decodes straight to planar YUV in the JPEG's own subsampling. This skips the YCbCr-to-RGB conversion. `VIDIOC_QBUF` the camera buffer back at once.
3. For each distinct output size, scale the Y, U and V planes once with `fast_image_resize`. 1080p needs no scale.
4. For each slot due a frame: `VIDIOC_DQBUF` a free output buffer, pack planes into YUYV directly in that mmap'd buffer, `VIDIOC_QBUF`. No intermediate frame, no extra `memcpy`.
5. 30 fps slots take every second frame. A slot with no free buffer (`EAGAIN` on a non-blocking fd) is skipped for that frame.

Single-threaded. Estimated decode ~4 ms plus scale and pack ~2 ms, inside 16.7 ms. Threads only if measurement shows the budget is missed.

### Code layout

```text
pkgs/camera-fanout/
├── Cargo.toml / Cargo.lock
├── default.nix             # buildRustPackage; checkPhase runs fmt, clippy, tests
├── src/
│   ├── main.rs             # flags, logging, sd_notify, run loop wiring
│   ├── config.rs           # parse --input/--output (WxH@F)
│   ├── v4l2/
│   │   ├── mod.rs          # Device trait: open, set_format, buffers, dqbuf, qbuf, stream on/off, poll
│   │   ├── sys.rs          # V4L2 structs + ioctl opcodes over rustix
│   │   └── fake.rs         # #[cfg(test)] scripted fake device
│   ├── decode.rs           # turbojpeg wrapper, planar output into preallocated planes
│   ├── scale.rs            # per-size plane scaler, buffers preallocated
│   ├── pack.rs             # planar 4:2:x -> YUYV into &mut [u8]
│   ├── fanout.rs           # slot scheduling, skip logic, per-slot counters
│   ├── supervisor.rs       # state machine: open, stream, stall, reopen, backoff, give up
│   └── stats.rs            # per-minute summary, p50/p99 without allocation (fixed histogram)
├── benches/pipeline.rs     # criterion: decode, scale, pack on fixtures
└── tests/
    ├── fixtures/           # recorded 1080p MJPG frames + expected YUYV hashes
    └── recovery.rs         # supervisor against fake device

modules/virtual-cameras/default.nix   # source, device, slots.<N>; renders unit + WirePlumber rules
flake-modules/hosts/ali-desktop/default.nix
home/machines/ali-desktop/pipewire-camera-bridges/default.nix  # drop obsbot-raw bridges
flake-modules/camera-fanout-tests.nix  # nixosTest VM test + module eval check
docs/adr/0072-one-decoder-owns-the-webcam.md
docs/camera-fanout-profiling.md
```

**Structure Decision**: single Rust package under `pkgs/`, copied from `pkgs/update-policy`'s pattern and registered in `pkgs/default.nix`. Tests as a new haumea-discovered `flake-modules/camera-fanout-tests.nix`, like `wifi-regdom-tests.nix`.

### Reliability

Detail in [data-model.md](./data-model.md) (supervisor state machine).

| Event | Behaviour |
|---|---|
| No frame in 2 s | Stream off, close, reopen camera. |
| `ENODEV` / `EIO` on camera | Close, wait for `/dev/webcam`, backoff 250 ms doubling to 5 s cap, reopen. Loopbacks stay open and keep format. |
| Loopback ioctl error | Log, skip slot this frame, retry next frame. |
| Reopen failing 60 s | Exit 1; `Restart=always`, `RestartSec=2`, `StartLimitIntervalSec=0`. |
| Hang | `WATCHDOG=1` once per frame batch; `WatchdogSec=5`. `READY=1` after first frame written. |

Writes never block, so nobody reading cannot trigger the stall timer.

### Module changes (`modules/virtual-cameras`)

- `source`: `"pipewire"` (default) or `"device"`.
- `device`: path the decoder opens, default `/dev/webcam`.
- `input`: `{ width, height, framerate }`, default 1920x1080@60.
- `slots.<N>`: `width`, `height`, `framerate`, `exclusiveCaps`, `pipewire`, `fed`. Unset fields fall back to today's globals, so `source = "pipewire"` hosts render byte-for-byte the same.
- `exclusive_caps` in the modprobe line becomes per-slot.
- In device mode: render `systemd.user.services.camera-fanout` with `--output` flags from fed slots, skip `virtual-camera@`, make `vcam` act on `camera-fanout.service`.
- WirePlumber in device mode: disable the physical camera device (match `api.v4l2.cap.card`), and hide slots whose `pipewire = false` by `api.v4l2.path`. Replaces the blanket "hide all loopbacks" rule only in device mode.

### ali-desktop changes

- `count = 6`, `source = "device"`, slot table from spec FR-005.
- Remove `obsbot-raw-camera`, `obsbot-raw-camera-720p`, `custom.obsbotRawCamera.*`, the `virtual-camera@2` drop-in.
- `services.camera-resume.restartUserUnits = [ "camera-fanout.service" ]`.
- `modules.opentrack.virtualCameraIndex` stays 4.
- OBS's camera source is pinned declaratively to slot 5's node (`virtual-camera-5`), so no manual repoint is needed after switch.

### Profiling loop

1. **Baseline**: profile today's gst bridges at the same outputs with `perf record -g`, render with `inferno`. Save SVG and CPU %. Must happen before the old bridges are removed.
2. **On-CPU graph of the daemon** under live load: camera at 1080p60, every slot read, 60 s. `cargo flamegraph --pid`, release profile with `debug = "line-tables-only"` and `-C force-frame-pointers=yes`.
3. **Kernel stacks**: needs `kernel.perf_event_paranoid <= 1` and `kernel.kptr_restrict = 0`, set by the user with sudo for the session only (today 2 and 1).
4. **Off-CPU graph** (`offcputime` from bcc, or `perf sched`): confirm the daemon sleeps only in `poll`.
5. **Iterate**: fix the widest bar, re-profile, one change per iteration. Stop when the rest is libjpeg-turbo's decode itself, or the gain is under 1% of one core.

Candidates to check against the graphs, not to do blind: pack loop vectorisation (check asm first), Huffman versus IDCT time, per-frame syscall overhead, first-touch page faults on mmap'd buffers, cache misses from multi-size scaling.

The package dev shell provides `perf`, `cargo-flamegraph`, `inferno`, `bcc`.

## Complexity Tracking

No constitution violations.
