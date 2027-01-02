# Tasks: Camera fan-out

**Input**: Design documents from `specs/010-camera-fanout/`

**Prerequisites**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/daemon.md](./contracts/daemon.md), [quickstart.md](./quickstart.md)

**Tests**: Included. Constitution II (test first) and the plan ask for failing tests before code on pack, scale, skip and recovery paths.

**Commits**: One commit per task or per tightly coupled pair. Each commit must build on its own (constitution I). Sign every commit, no AI attribution.

All paths are relative to the repository root. The crate lives in `pkgs/camera-fanout/`.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: can run in parallel (different files, no dependency on an unfinished task).
- **[Story]**: user story from spec.md (US1 to US5).

---

## Phase 1: Setup

**Purpose**: Facts and baselines that must exist before anything changes on ali-desktop.

- [X] T001 Record five 1920x1080@60 MJPG frames from `/dev/webcam` with `v4l2-ctl -d /dev/webcam --set-fmt-video=width=1920,height=1080,pixelformat=MJPG --stream-mmap --stream-count=5 --stream-to=pkgs/camera-fanout/tests/fixtures/frames.mjpg`, split into `pkgs/camera-fanout/tests/fixtures/frame-{0..4}.jpg`, and record the chroma subsampling (`identify -verbose` or the SOF0 sampling factors) in `pkgs/camera-fanout/tests/fixtures/README.md`. Stop the stopgap `vcam2-direct` unit only after asking the user; it holds the camera. Done with synthetic 4:2:2 frames (public repo, user choice 2026-12-02); real stream properties are in the README.
- [X] T002 Record the gst-bridge baseline before any bridge is removed: with every current slot read, run `perf record -g -p <bridge pids> -- sleep 60` and `pidstat -p <pids> 1 60`, render with `inferno-collapse-perf | inferno-flamegraph`, and write CPU % per process plus the SVG path into a new `docs/camera-fanout-profiling.md` under a "Baseline (gst bridges)" heading. Kernel stacks need the user to run `sudo sysctl kernel.perf_event_paranoid=1 kernel.kptr_restrict=0` for the session; ask, never put it in config (FR-019). Store SVGs under `docs/camera-fanout-profiling/`. Done 2026-12-02: live bridges stall within 100 ms of a reader (runs 1-2), so the baseline is their decode chain on the fixtures (run 3, about half a core, a lower bound).
- [X] T003 Create the crate skeleton `pkgs/camera-fanout/Cargo.toml` (edition 2021; deps `turbojpeg = "1.5"`, `fast_image_resize = "6.2"`, `rustix = { version = "1.1", features = ["fs", "mm", "event", "process"] }`, `sd-notify = "0.5"`, `clap = { version = "4", features = ["derive"] }`, `tracing`, `tracing-journald`, `tracing-subscriber`, `thiserror`; dev-deps `criterion`, `proptest`; `[profile.release] debug = "line-tables-only"`), an empty `pkgs/camera-fanout/src/main.rs`, and generate `pkgs/camera-fanout/Cargo.lock` with `cargo generate-lockfile` in a `nix shell nixpkgs#cargo` shell.
- [X] T004 Write `pkgs/camera-fanout/default.nix` with `rustPlatform.buildRustPackage` (copy the shape of `pkgs/update-policy/default.nix`): `cargoLock.lockFile`, `nativeBuildInputs = [ pkg-config ]`, `buildInputs = [ libjpeg_turbo ]`, `RUSTFLAGS = "-C force-frame-pointers=yes"`, a `checkPhase` running `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and `cargo test`. Register it in `pkgs/default.nix`. Verify with `nix build .#camera-fanout`.
- [X] T005 [P] Add a `devShells.camera-fanout` (or extend the package with `passthru.devShell`) providing `cargo`, `rustc`, `clippy`, `rustfmt`, `rust-analyzer`, `perf`, `cargo-flamegraph`, `inferno`, `bcc`, `v4l-utils`, `libjpeg_turbo`, `pkg-config`, in `flake-modules/dev-shells.nix`.

**Checkpoint**: Fixtures and subsampling known; baseline recorded; empty crate builds through Nix.

---

## Phase 2: Foundational

**Purpose**: Core pieces every story uses. No story work starts before this phase is done.

- [X] T006 [P] Write failing tests, then implement `parse_mode("1920x1080@60")` and `parse_output("/dev/video11=1280x720@30")` plus slot validation from data-model.md (duplicate paths, odd width, fps not dividing input fps, slot larger than input) in `pkgs/camera-fanout/src/config.rs`. Errors name the bad value.
- [X] T007 [P] Write V4L2 structs and ioctl opcodes over `rustix::ioctl` (QUERYCAP, G_FMT, S_FMT, S_PARM, REQBUFS, QUERYBUF, QBUF, DQBUF, STREAMON, STREAMOFF) in `pkgs/camera-fanout/src/v4l2/sys.rs`. Add `const _: () = assert!(size_of::<v4l2_format>() == 208)` style layout checks against the kernel's sizes for x86_64.
- [X] T008 Define the `Device` trait (open, set_format, request_buffers, mmap buffers, dqbuf, qbuf, stream_on, stream_off, poll fd) and the real `V4l2Device` over `sys.rs` in `pkgs/camera-fanout/src/v4l2/mod.rs`. Every error wraps device path, ioctl name and errno (`thiserror`). Depends on T007.
- [X] T009 [P] Implement a scripted fake device (`#[cfg(test)]`) that replays frames, returns `EAGAIN`, `ENODEV`, `EIO` or silence on command, in `pkgs/camera-fanout/src/v4l2/fake.rs`. Depends on T008's trait.
- [X] T010 [P] Write failing tests decoding `tests/fixtures/frame-0.jpg` into preallocated planes and checking plane sizes for the subsampling from T001, then implement the turbojpeg wrapper (`Decompressor::decompress_to_yuv`, no allocation after construction) in `pkgs/camera-fanout/src/decode.rs`.
- [X] T011 [P] Write failing proptests (random planes, 4:2:2 and 4:2:0, even widths, padded strides) checking each YUYV byte against a slow reference, then implement planar-to-YUYV pack into `&mut [u8]` in `pkgs/camera-fanout/src/pack.rs`.
- [X] T012 [P] Write failing tests for 1920x1080 to 1280x720 plane scaling (sizes, a flat-colour plane stays flat), then implement the per-size scaler over `fast_image_resize` `U8` images with buffers preallocated, in `pkgs/camera-fanout/src/scale.rs`.

**Checkpoint**: `cargo test` green for config, decode, pack, scale; fake and real device compile.

---

## Phase 3: User Story 1 - Every app sees the camera at once (P1) 🎯 MVP

**Goal**: One daemon feeds slots 2-6; four readers get frames together; PipeWire shows only slots 5 and 6.

**Independent test**: quickstart.md section 3 steps 2-4 and 7.

### Tests

- [X] T013 [P] [US1] Failing tests in `pkgs/camera-fanout/src/fanout.rs`: 30 fps slots take every second frame; a slot returning `EAGAIN` on dequeue is skipped and counted while other slots are written that same frame (FR-006); buffers are queued back after pack.

### Implementation

- [X] T014 [US1] Implement slot scheduling, per-slot free buffer lists on `O_NONBLOCK` loopbacks, skip logic and written/skipped counters in `pkgs/camera-fanout/src/fanout.rs`.
- [X] T015 [US1] Wire `main.rs`: clap flags per contracts/daemon.md, open and format loopbacks (exit 3 on failure), open the camera, the single-threaded loop poll → DQBUF → decode → QBUF → scale per size → fan out; exit 2 on bad flags; `tracing-journald` logging. In `pkgs/camera-fanout/src/main.rs`.
- [X] T016 [US1] Add module options `source`, `device`, `input`, `slots.<N>.{width,height,framerate,exclusiveCaps,pipewire,fed}` to `modules/virtual-cameras/default.nix`, with unset slot fields falling back to the globals; render per-slot `exclusive_caps` in the modprobe line. No behaviour change when `source = "pipewire"`.
- [X] T017 [US1] In device mode in `modules/virtual-cameras/default.nix`: render `systemd.user.services.camera-fanout` per contracts/daemon.md with `--output` flags from fed slots; skip the `virtual-camera@` template; make `vcam` act on `camera-fanout.service` (FR-023).
- [X] T018 [US1] In device mode, replace the "hide all loopbacks" WirePlumber rule (`55-hide-v4l2loopback.conf`) with: disable the device matching `api.v4l2.cap.card` of the physical camera, and hide slots with `pipewire = false` by `api.v4l2.path`, in `modules/virtual-cameras/default.nix`. Update the module's top comment (FR-026).
- [X] T019 [US1] Switch ali-desktop: `count = 6`, `source = "device"`, slot table from spec FR-005, in `flake-modules/hosts/ali-desktop/default.nix`. Keep `modules.opentrack.virtualCameraIndex = 4` (FR-024).
- [X] T020 [US1] Remove `obsbot-raw-camera`, `obsbot-raw-camera-720p`, `custom.obsbotRawCamera.*` and the `virtual-camera@2` drop-in from `home/machines/ali-desktop/pipewire-camera-bridges/default.nix` (FR-022). Must follow T002. Build `nix build .#nixosConfigurations.ali-desktop.config.system.build.toplevel`.
- [x] T021 [US1] Hand the switch to the user (`just switch`), then run quickstart.md section 3 steps 1-4 and record output. Ask the user before removing the `vcam2-direct` stopgap. User repoints OBS to the slot 5 node and checks Zoom (step 7). Done 2026-12-05T14:40:00Z: after `just switch` the module still had 6 loopback devices, so camera-fanout exited 3 (loopback) on the missing /dev/video16 until `modprobe -r v4l2loopback && modprobe v4l2loopback` reloaded it with devices=7 (a switch cannot reload a kernel module; reboot or reload after any change to the slot list). Then: service active; slots 11 and 13 read 29.99 fps while slot 5 (video14) read 59.97 fps with no EBUSY; PipeWire lists virtual-camera-5, -6, -7 and no physical camera. Seven `decode error` lines at daemon start, none after. Open: the daemon logs 'camera-fanout stopped' with no reason on a loopback failure; it should name the device. User still to repoint OBS to slot 5 and check Zoom (step 7).

**Checkpoint**: SC-001 and SC-002 met on ali-desktop.

---

## Phase 4: User Story 2 - The camera recovers by itself (P1)

**Goal**: Stalls, unplugs and hangs recover with no manual step.

**Independent test**: quickstart.md section 3 step 5; `tests/recovery.rs`; VM test.

### Tests

- [X] T022 [P] [US2] Failing tests in `pkgs/camera-fanout/tests/recovery.rs` against the fake device: 2 s silence → reopen; `ENODEV` → backoff 250, 500, 1000 ... capped at 5000 ms; success resets the 60 s give-up timer; 60 s of failures → exit code 1; loopbacks are not reopened during camera reopen.
  Tests landed as unit tests in `src/supervisor.rs` (pure state machine, clock passed in). Loopbacks stay open by construction: the `Pipeline` that owns them lives across camera reopens.

### Implementation

- [X] T023 [US2] Implement the supervisor state machine (Opening, Streaming, Backoff, Exit) from data-model.md in `pkgs/camera-fanout/src/supervisor.rs`, with an injectable clock for tests, and route `main.rs` through it.
- [X] T024 [US2] Add `sd-notify`: `READY=1` after the first frame written, `WATCHDOG=1` per frame batch, in `pkgs/camera-fanout/src/supervisor.rs`. Confirm the unit from T017 has `Type=notify`, `NotifyAccess=main`, `WatchdogSec=5`, `Restart=always`, `RestartSec=2`, `StartLimitIntervalSec=0`.
- [X] T025 [US2] Log every reopen and slot error with device, op and errno per contracts/daemon.md (FR-015), in `pkgs/camera-fanout/src/supervisor.rs` and `pkgs/camera-fanout/src/fanout.rs`.
- [X] T026 [US2] Set `services.camera-resume.restartUserUnits = [ "camera-fanout.service" ]` for ali-desktop in `flake-modules/hosts/ali-desktop/default.nix` (FR-013).
- [X] T027 [US2] Write the VM test in `flake-modules/camera-fanout-tests.nix` (pattern: `flake-modules/wifi-regdom-tests.nix`): v4l2loopback in the guest, an ffmpeg writer loops `tests/fixtures/frame-*.jpg` as MJPG into a "camera" loopback, the daemon fans out, four `v4l2-ctl --stream-mmap --stream-count=60` readers run together, then the writer is killed and restarted and readers get frames again. First confirm v4l2loopback accepts MJPG output (research R10 risk); if not, record that and fall back to a fake-only recovery test. Done: v4l2loopback accepts MJPG; all four subtests pass (`nix build .#camera-fanout-vm`).
- [ ] T028 [US2] User runs the USB unbind/rebind from quickstart.md section 3 step 5; record time to first frame (SC-003).

**Checkpoint**: SC-003 met; recovery tests and VM test green.

---

## Phase 5: User Story 3 - Light enough to leave on (P2)

**Goal**: No per-frame allocation, small RSS, CPU below baseline, per-minute stats.

**Independent test**: quickstart.md section 3 step 6; stats line in the journal.

- [X] T029 [P] [US3] Failing tests for a fixed-bucket histogram (p50/p99 within one bucket of a sorted reference) and the stats line format from contracts/daemon.md, then implement in `pkgs/camera-fanout/src/stats.rs`. Emit one line per minute from the main loop (FR-014).
- [X] T030 [US3] Add a test that runs 600 frames through decode → scale → pack with a counting global allocator and asserts zero allocations after warm-up (FR-016), in `pkgs/camera-fanout/tests/no_alloc.rs`. The test is `#[ignore]`d: `PlaneScaler::scale` allocates ~2378 times per frame inside fast_image_resize; T030a fixes it.
- [X] T030a [US3] Remove the per-frame allocations in `PlaneScaler::scale` (`pkgs/camera-fanout/src/scale.rs`), then drop the `#[ignore]` on `tests/no_alloc.rs` (FR-016). Done: own fixed-point bilinear kernels, within 1 of fast_image_resize; the Y plane 1080p→720p costs 3.2 ms against 1.3 ms before, to be measured in T032.
- [ ] T031 [US3] After one hour live, record RSS (`ps -o rss= -C camera-fanout`) and CPU (`pidstat -p $(pidof camera-fanout) 1 60`) in `docs/camera-fanout-profiling.md` against the T002 baseline (SC-005, SC-006).

**Checkpoint**: SC-006 met; SC-005 measured.

---

## Phase 6: User Story 4 - Optimised by measurement (P2)

**Goal**: Each kept optimisation has before and after flamegraphs and a CPU figure.

**Independent test**: `docs/camera-fanout-profiling.md` has one entry per iteration with both SVGs and numbers.

- [X] T032 [P] [US4] Add criterion benches for decode, scale and pack on the fixtures in `pkgs/camera-fanout/benches/pipeline.rs`. Done: own Y scaler 3.56 ms vs fast_image_resize 1.40 ms (`--quick` runs, noisy).
- [ ] T033 [US4] Record the first daemon flamegraph under live load (every slot read, 60 s): `cargo flamegraph --pid $(pidof camera-fanout)` on-CPU, and `offcputime-bpfcc -p <pid> 30` off-CPU. Add both to `docs/camera-fanout-profiling.md` under "Iteration 0". Kernel stacks need the user's temporary sysctl (FR-019).
- [ ] T034 [US4] Iterate: pick the widest non-decode bar, make one change in the owning file under `pkgs/camera-fanout/src/`, rerun T032 benches and T033 graphs, record before/after in `docs/camera-fanout-profiling.md`, commit only if it gains ≥1% of one core. Repeat as T034a, T034b, ... Stop when the remaining time is libjpeg-turbo decode or gains fall under 1% (FR-018).
- [X] T034a [US4] Flat fixed-width kernel tables in `pkgs/camera-fanout/src/scale.rs`. Done: scale -30 %, pipeline -22 %, about 5.6 % of one core saved; bit-identical, no allocations. Next candidate (T034b): pack once per output size, est. 1.5 % of a core, decided after live numbers.

**Checkpoint**: SC-007 met.

---

## Phase 7: User Story 5 - Other machines unchanged (P3)

**Goal**: Hosts on `source = "pipewire"` render byte-identical config.

**Independent test**: quickstart.md section 4.

- [X] T035 [P] [US5] Add a module eval check `checks.<system>.virtual-cameras-eval` in `flake-modules/camera-fanout-tests.nix`: evaluate `modules/virtual-cameras` with default options and compare `boot.extraModprobeConfig`, the rendered WirePlumber file and the `virtual-camera@` unit text against golden strings captured from `main` before T016.
- [X] T036 [US5] Compare `nix eval --raw .#nixosConfigurations.ali-framework-laptop.config.boot.extraModprobeConfig` (and `ali-work-laptop`) on this branch against `main`; record the identical output in the PR description (SC-008).

**Checkpoint**: SC-008 met.

---

## Phase 8: Polish and cross-cutting

- [X] T037 [P] Write `docs/adr/0072-one-decoder-owns-the-webcam.md`: the `EBUSY` finding, the client-node stall, options A/B/C/eBPF and why A, VA-API reset, final CPU and RSS numbers (FR-025). Link it from `docs/subsystems.md` and the module's top comment. Done except final CPU and RSS, which T031 fills in.
- [X] T038 [P] Add a `camera-fanout` entry to `docs/subsystems.md` and a one-line pointer under Subsystems in `AGENTS.md`.
- [ ] T039 Run `just check`, `nix build .#camera-fanout`, `nix build .#checks.x86_64-linux.camera-fanout-vm`, `nix build .#checks.x86_64-linux.virtual-cameras-eval`, `prek run --all-files`; fix failures.
- [X] T039a Add an MJPEG passthrough slot kind (`--output <path>=mjpeg`, module `slots.<N>.format = "mjpeg"`) and ali-desktop slot 7 `/dev/video16` for Photon. Tested by crate unit tests, `checks.<system>.virtual-cameras-mjpeg-eval` and a passthrough subtest in `camera-fanout-vm`. Live once v4l2loopback is reloaded (reboot).
- [ ] T040 Discard the `nix-config-wt-watchdog` worktree after asking the user.
- [ ] T041 One week after deploy, check the journal for reopens and any manual restarts; record the result in the ADR (SC-004).

---

## Dependencies and execution order

### Phases

- Setup (T001-T005): no dependencies. T002 must finish before T020.
- Foundational (T006-T012): after T003-T004. Blocks every story.
- US1 (T013-T021): after Foundational. MVP.
- US2 (T022-T028): after Foundational. T023 changes `main.rs` from T015, so start after T015. T026 and T019 touch the same host file: do them in sequence.
- US3 (T029-T031): T029-T030 after Foundational; T031 needs US1 deployed.
- US4 (T032-T034): T032 after Foundational; T033-T034 need US1 deployed and T002.
- US5 (T035-T036): golden strings for T035 are captured from `main` before T016 lands; checks can be written in parallel with US1.
- Polish: after the stories it reports on.

### Story order

US1 → US2 (shares `main.rs`) → US3 and US5 in parallel → US4 (needs everything live) → Polish.

## Parallel examples

Foundational, all different files:

```text
T006 config.rs   T007 v4l2/sys.rs   T010 decode.rs   T011 pack.rs   T012 scale.rs
```

US1 and US5 together:

```text
T013 fanout tests (crate)   T035 module eval check (flake-modules/camera-fanout-tests.nix)
```

Polish:

```text
T037 ADR   T038 subsystems + AGENTS.md
```

## Implementation strategy

1. **MVP**: Setup → Foundational → US1. Stop and validate with quickstart.md section 3. This already fixes the user's problem: every app sees the camera.
2. **Reliability**: US2. Deploy, then wait the week for SC-004 in the background.
3. **Light + safe**: US3 and US5.
4. **Optimise**: US4 loop until the stop rule fires.
5. **Record**: Polish, ADR numbers last.

Delegation: T006, T007, T010-T012, T029, T032 are clear-spec code tasks, suitable for a cheaper model in its own worktree. Live-hardware tasks (T001, T002, T021, T028, T031, T033, T034) stay with the main session and the user.
