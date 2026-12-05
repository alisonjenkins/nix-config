# Research: Camera fan-out

Feature: [spec.md](./spec.md). Decisions behind [plan.md](./plan.md).

## R1. Fan-out architecture

- **Decision**: one decoder, one v4l2loopback per consumer (option A).
- **Rationale**: v4l2loopback 0.15.4 allows one streaming reader per device. Tested 2026-12-02: three `v4l2-ctl --stream-mmap` readers on `/dev/video11`, the second and third got `VIDIOC_REQBUFS returned -1 (Device or resource busy)`. Module parameters (`max_openers`, `exclusive_caps`, `max_buffers`, ...) do not change it.
- **Alternatives**:
  - B, patch v4l2loopback for many readers: saves ~3% of one core of copies; costs a carried kernel patch and slow-reader buffer races. A can grow into B by changing only the sink side.
  - C, keep PipeWire as hub: the client `pipewiresink` to client `pipewiresrc` link stalls after ~20 buffers every time (2026-12-01, PipeWire 1.6.11); root cause unknown; decodes twice.
  - eBPF: no hook turns `EBUSY` into success, no V4L2 struct_ops, cannot manage vb2 buffers. Only for tracing.

## R2. PipeWire consumers

- **Decision**: PipeWire reads slots 5 and 6 through its own v4l2 monitor (`exclusive_caps=0`).
- **Rationale**: a daemon v4l2 node to client link delivered 60 frames in ~1 s in the same test that showed the client-client stall. `exclusive_caps=1` would make WirePlumber see an output-only device at probe time and never create a node.
- **Alternatives**: the daemon publishing a PipeWire node itself: same client-node path that stalls.

## R3. MJPG decode

- **Decision**: `turbojpeg` 1.5 crate, `Decompressor::decompress_to_yuv` (confirmed on docs.rs 2026-12-02), CPU only.
- **Rationale**: decodes to planar YUV in the JPEG's subsampling, skipping colour conversion. libjpeg-turbo is the fastest CPU JPEG decoder with SIMD IDCT.
- **Alternatives**: `zune-jpeg` (pure Rust, outputs RGB/YCbCr interleaved; slower Huffman in past benches; candidate if flamegraphs say so); `jpeg-decoder` (slower); VA-API (resets the RX 9070's JPEG engine, ruled out).
- **Open**: the camera's subsampling (4:2:2 or 4:2:0). First implementation task records frames and reads it from the JPEG header. Pack handles both regardless.

## R4. Scaling

- **Decision**: `fast_image_resize` 6.2, `U8` single-channel images per plane, bilinear first.
- **Rationale**: SIMD (AVX2) resize, works on planes directly, reuses a `Resizer` with no per-call allocation.
- **Alternatives**: libswscale (pulls in ffmpeg; heavier dependency); hand-written 1.5x downscale (only if flamegraphs show resize dominating).

## R5. V4L2 access

- **Decision**: in-crate ioctl module over `rustix` 1.1 (`rustix::ioctl`), about ten ioctls: QUERYCAP, G/S_FMT, S_PARM, REQBUFS, QUERYBUF, QBUF, DQBUF, STREAMON, STREAMOFF.
- **Rationale**: full control of buffer lifetime, non-blocking DQBUF on outputs, and errno handling for the recovery paths. Small surface.
- **Alternatives**: `v4l` crate (fallback if the ioctl work grows; less control of the output-queue paths); `nix` ioctl macros (works, but rustix is already the dependency for poll and mmap).

## R6. Loopback output without blocking

- **Decision**: open loopbacks `O_NONBLOCK`, request 2-4 mmap buffers, keep a per-slot free list; DQBUF returning `EAGAIN` means skip the frame.
- **Rationale**: one stuck reader must never delay another slot or the camera (FR-006).
- **Alternatives**: `write()` I/O on the loopback (extra copy; drops zero-copy pack into kernel buffer).

## R7. Supervision

- **Decision**: systemd user unit, `Type=notify`, `WatchdogSec=5`, `Restart=always`, `RestartSec=2`, `StartLimitIntervalSec=0`; `sd-notify` 0.5.
- **Rationale**: matches spec FR-010 to FR-012; reuses systemd instead of an in-process supervisor thread.

## R8. Logging and stats

- **Decision**: `tracing` + `tracing-journald`; per-minute summary with p50/p99 from a fixed-bucket histogram (no allocation).
- **Rationale**: FR-014/015 and FR-016 together.

## R9. Profiling tooling

- **Decision**: `perf` + `cargo-flamegraph` + `inferno` for on-CPU; bcc `offcputime` for off-CPU. Provided by the package dev shell.
- **Rationale**: kernel stacks matter here (uvcvideo, v4l2loopback, faults). Needs `perf_event_paranoid <= 1`, `kptr_restrict = 0`, set by hand for the session (FR-019).

## R10. VM test

- **Decision**: `nixosTest` with v4l2loopback in the guest. An `ffmpeg` writer plays recorded MJPG into a "camera" loopback; the daemon fans out; `v4l2-ctl --stream-mmap` readers check all slots together; then the writer is killed and restarted and outputs must recover.
- **Rationale**: tests real ioctls without the hardware.
- **Risk**: a loopback fed MJPG must accept `V4L2_PIX_FMT_MJPEG` as an output format. v4l2loopback supports compressed formats; first VM task verifies it.
