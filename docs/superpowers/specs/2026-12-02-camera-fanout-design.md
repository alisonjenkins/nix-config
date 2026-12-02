# Camera fan-out: one decoder owns the webcam

Date: 2026-12-02
Status: design approved, implementation not started
Host: ali-desktop only. The laptops keep today's PipeWire-fed loopbacks.

## 1. Problem

The OBSBOT Tiny 2 Lite must serve PipeWire clients (OBS, browsers, the portal)
and V4L2-only clients (Zoom, opentrack) at the same time. Today it keeps
freezing.

Today's chain:

1. PipeWire owns the camera (`v4l2_input.pci-0000_15_00.0-usb-0_1.1_1.0`, MJPG
   1080p60).
2. Two gst bridges (`obsbot-raw-camera`, `obsbot-raw-camera-720p`) read it,
   decode, and republish it through `pipewiresink mode=provide` as client nodes
   `obsbot-raw-1080p` and `obsbot-raw`.
3. `virtual-camera@N` feeders read those nodes and write v4l2loopback devices
   `/dev/video10`-`13`.

Step 2 is the fault. Measured on 2026-12-01 with PipeWire 1.6.11:

| Link | Result |
|---|---|
| daemon v4l2 node -> client `pipewiresrc` | 60 frames in ~1 s |
| client `pipewiresink` -> client `pipewiresrc` | stalls every time: ~20 buffers, then the node is never scheduled (pw-top quantum 0) |

The root cause of the client-to-client stall is unknown. A gst `watchdog`
restart does not help, because the bridge stalls again on every restart.

## 2. Constraints found

- **The camera is USB 2.0** (`bcdUSB 2.00`, 480M). A USB 3 port does not help.
- **1080p60 exists only as MJPG.** Raw YUYV stops at 640x360. One MJPG decode
  per frame is unavoidable, so end-to-end zero copy is impossible.
- **The decode must run on the CPU** (`jpegdec`). The VA-API JPEG decoder in
  gst-plugins-bad hangs the RX 9070's JPEG engine and resets the GPU, so
  plugins-bad stays off the plugin path.
- **v4l2loopback 0.15.4 allows one streaming reader per device.** Tested
  2026-12-02: three concurrent `v4l2-ctl --stream-mmap` readers on
  `/dev/video11`; the first ran at 30 fps, the other two failed with
  `VIDIOC_REQBUFS returned -1 (Device or resource busy)`. No module parameter
  changes this. Each V4L2 consumer therefore needs its own loopback.

## 3. Options considered

| Option | Verdict |
|---|---|
| **A. One decoder, one loopback per consumer** | Chosen. |
| B. Patch v4l2loopback for many streaming readers | Rejected for now. Saves only the per-slot copies (~3% of one core); costs a carried kernel patch, buffer-lifetime races with slow readers, ~2-3 days. A can grow into B later: only the sink side changes. |
| C. Keep PipeWire as hub, fix the client-node stall | Rejected. Unknown root cause; decodes twice (bridge and OBS). |
| eBPF | Not viable for fan-out. It cannot change v4l2loopback's EBUSY (no error-injection hook can turn an error into success), has no V4L2 struct_ops, and cannot manage vb2 buffers. Useful only for stall tracing. |

Cost of A, estimated, not measured: MJPG decode 1080p60 ~20-30% of one core
(paid by every option); extra copies ~350 MB/s total (<1% of DDR5 bandwidth,
~3% of one core).

## 4. Design

### 4.1 Decoder service

A purpose-built Rust daemon, `camera-fanout`, in `pkgs/camera-fanout`
(`rustPlatform.buildRustPackage`, like `pkgs/update-policy`). It runs as the
systemd user unit `camera-fanout.service`. The goal is the lightest and most
reliable path, measured, not assumed.

- `/dev/webcam` is the stable name `services.camera-resume` already creates.
- The camera runs at **1080p60 MJPG, always on**. Nothing uses 4K30 today.
- No GStreamer. That removes the plugin-path hazard (plugins-bad's VA-API
  decoder resetting the GPU) along with it.

#### Frame path, per camera frame

1. `poll()` the camera fd, then `VIDIOC_DQBUF` an mmap buffer holding one MJPG
   frame. No copy.
2. Decode with libjpeg-turbo (`turbojpeg` crate) **straight to planar YUV**
   in the JPEG's own subsampling. This skips the YCbCr-to-RGB colour
   conversion a generic decoder does. `VIDIOC_QBUF` the camera buffer back
   at once.
3. For each distinct output size, scale the Y, U and V planes once with
   SIMD (`fast_image_resize`). 1080p needs no scale.
4. For each slot due a frame, `VIDIOC_DQBUF` a loopback output buffer and pack
   the planes into YUYV **directly in that mmap'd kernel buffer**, then
   `VIDIOC_QBUF` it. The pack is the only per-slot cost: no intermediate
   frame and no extra `memcpy`.
5. 30 fps slots take every second frame. A slot whose buffer is not free is
   skipped for that frame, so one slow reader cannot stall the others.

The daemon is single-threaded: decode (~4 ms) plus scale and pack (~2 ms,
estimated) fit inside the 16.7 ms frame budget. Threads are added only if
measurement shows the budget is missed.

#### V4L2 layer

A small in-crate ioctl module over `rustix`/`nix` (QUERYCAP, S_FMT, REQBUFS,
QUERYBUF, QBUF, DQBUF, STREAMON/OFF, S_PARM). It needs about ten ioctls, and
owning them gives full control of buffer handling and error paths. The `v4l`
crate is the fallback if this proves more work than expected.

#### Configuration

Command-line flags rendered by Nix, no config file:

```
camera-fanout --device /dev/webcam --input 1920x1080@60 \
  --output /dev/video11=1280x720@30 --output /dev/video14=1920x1080@60 ...
```

#### Reliability

| Event | Daemon behaviour |
|---|---|
| No frame within 2 s (`poll` timeout) | Stream off, close and reopen the camera. |
| `ENODEV`/`EIO` on the camera (unplug, re-enumeration) | Close, wait for `/dev/webcam` to return (retry with backoff, cap 5 s), reopen. Loopbacks stay open and keep their format, so readers see a pause, not a lost device. |
| Loopback ioctl error | Log it, drop that slot for this frame, retry next frame. Other slots continue. |
| Reopen fails for 60 s | Exit non-zero; systemd restarts the unit. |
| Daemon hangs (bug, deadlock) | `sd_notify` `WATCHDOG=1` once per delivered frame batch; `WatchdogSec=5` lets systemd kill and restart it. `READY=1` only after the first frame is written. |

#### Observability

- One journald line per minute: input fps, decode time p50/p99, per-slot
  frames written and skipped, reopen count.
- Every reopen and slot error logs the device, the ioctl and the errno.

#### Lightness targets

Measured against today's gst bridge as the baseline:

- CPU: below the gst pipeline's at the same outputs, recorded in the ADR.
- RSS: under 30 MB.
- No allocation per frame: all planes and scratch buffers are allocated at
  start-up and on reformat only.

#### Profiling loop

The design above is a starting point. Flamegraphs, not guesses, pick every
optimisation after it.

1. **Baseline.** Profile today's gst bridge with the same outputs:
   `perf record -g` and an `inferno` flamegraph. Save the SVG and its CPU %.
2. **On-CPU flamegraph of the daemon** on a realistic load: the live camera
   at 1080p60 with every slot read, for 60 s (`cargo flamegraph --pid`, built
   with `debug = "line-tables-only"` in the release profile and frame
   pointers on).
3. **Kernel stacks included.** Time spent in uvcvideo, v4l2loopback, ioctls
   and page faults only shows with kernel symbols. That needs
   `kernel.perf_event_paranoid <= 1` and `kernel.kptr_restrict = 0` for the
   profiling session only, set by hand with sudo (today: 2 and 1). It is not
   made permanent in nix-config.
4. **Off-CPU flamegraph** (`perf sched` / `offcputime`) to confirm the daemon
   sleeps in `poll` and never blocks on a loopback or the camera.
5. **Fix the widest bar, re-profile.** One change per iteration, each with
   before and after flamegraphs and CPU %. Stop when the remaining time is in
   libjpeg-turbo's decode itself or the gain is under 1% of one core.

Candidates to check against the flamegraphs, not to do blind:

- the pack loop (auto-vectorised or not: check the assembly first);
- libjpeg-turbo's Huffman decode versus its IDCT;
- `VIDIOC_DQBUF` and `poll` syscall overhead per frame;
- page faults on first touch of the mmap'd buffers;
- cache misses from scaling the 1080p planes for several sizes.

The flamegraph SVGs and the CPU table per iteration go in
`docs/camera-fanout-profiling.md`. The ADR records the final numbers.

The package's dev shell provides `perf`, `cargo-flamegraph` and `inferno`.

### 4.2 Loopback slots

`modules.virtual-cameras` count goes from 4 to 6.

| Slot | Device | Written by | Size | Read by | exclusive_caps | Visible to PipeWire |
|---|---|---|---|---|---|---|
| 1 | video10 | OBS (virtual cam) | n/a | `obs-virtual-camera` bridge | 1 | no |
| 2 | video11 | decoder | 1280x720@30 | Zoom | 1 | no |
| 3 | video12 | decoder | 1280x720@30 | spare V4L2 app | 1 | no |
| 4 | video13 | decoder | 1280x720@30 | opentrack | 1 | no |
| 5 | video14 | decoder | 1920x1080@60 | PipeWire: OBS | 0 | yes |
| 6 | video15 | decoder | 1280x720@30 | PipeWire: browsers, portal | 0 | yes |

- Slots 5 and 6 use `exclusive_caps=0`. WirePlumber probes a device when it
  appears, at module load, before any writer. With `exclusive_caps=1` it would
  see an output-only device and never make a source node.
- PipeWire reads slots 5 and 6 through its own v4l2 monitor: the daemon-node
  path that works. PipeWire fans each out to its own clients.
- Two PipeWire slots, not one, because a loopback holds one fixed format and
  browsers are not trusted to accept 1080p.

### 4.3 WirePlumber rules

- Disable the physical camera device, so only the decoder opens it. Match on
  `api.v4l2.cap.card` = the OBSBOT's card name.
- Replace today's blanket "hide all loopbacks" rule with a per-path rule: hide
  slots 1-4 by `api.v4l2.path`, leave 5 and 6 visible.

### 4.4 Module changes (`modules/virtual-cameras`)

- New option `source`: `"pipewire"` (default, today's per-slot feeders) or
  `"device"` (one decoder fans out).
- New option `device`: the V4L2 path the decoder opens (`/dev/webcam`).
- New per-slot option `slots.<N>` with `width`, `height`, `framerate`,
  `exclusiveCaps`, `pipewire` (visible to PipeWire) and `fed` (false for slot
  1, which OBS writes). Unset slots fall back to today's global values, so the
  laptops render byte-for-byte the same.
- `exclusive_caps` in the modprobe line becomes per-slot.
- In device mode the module renders the `camera-fanout` unit and its
  `--output` flags from the slot table.
- `vcam start|stop|restart|status` acts on `camera-fanout.service` in device
  mode.
- `modules.opentrack` keeps `virtualCameraIndex = 4`. Its feeder reference
  becomes the decoder unit in device mode.

### 4.5 Removed from ali-desktop

- `obsbot-raw-camera` and `obsbot-raw-camera-720p` user services, and the
  `custom.obsbotRawCamera.*` options (only the host's `target` uses them).
- The `virtual-camera@2` drop-in in `flake-modules/hosts/ali-desktop`.
- `services.camera-resume.restartUserUnits` changes to
  `[ "camera-fanout.service" ]`.
- The held worktree `nix-config-wt-watchdog` (branch
  `fix/camera-bridge-watchdog`) is discarded.

### 4.6 Manual step after switch

OBS's camera source points at the physical camera node today. It must be
repointed once to the slot 5 node ("Virtual Camera 5").

## 5. Error handling

| Failure | Behaviour |
|---|---|
| Camera unplugged, USB error, re-enumeration | The daemon reopens the camera itself (§4.1). `camera-resume` also restarts the unit on re-enumeration, as a backstop. |
| Camera stalls without an error | The 2 s `poll` timeout reopens the camera. Loopback writes never block, so this cannot fire just because nobody reads. |
| Daemon hangs | systemd `WatchdogSec=5` kills it; `Restart=always` brings it back. |
| Restart storm | `RestartSec=2`, `StartLimitIntervalSec=0`: keep trying. |
| A V4L2 app grabs the wrong slot | Slots 2-4 are hidden from PipeWire, so browsers cannot take them. A second V4L2 reader on a slot gets EBUSY, the same as a physical camera. |

## 6. Testing

Rust, test-first:

- Unit tests for pack (planar 4:2:2 and 4:2:0 to YUYV) and scale, against
  golden frames recorded from the real camera.
- A fake V4L2 trait behind the ioctl module, so the reopen, skip-slot and
  timeout paths are tested without hardware.
- `criterion` benches for decode, scale and pack on recorded 1080p MJPG
  frames.
- A NixOS VM test (`nixosTest`): v4l2loopback in the guest, an ffmpeg writer
  plays recorded MJPG into a "camera" loopback, the daemon fans out, and
  readers check every output slot at once. Then the writer is killed and
  restarted, and the outputs must recover.

First implementation task: record a few seconds of the camera's raw MJPG and
read its JPEG subsampling (4:2:2 or 4:2:0). The pack routine and the fixtures
depend on it.

Static:

- An eval check that `source = "device"` renders the expected
  `camera-fanout` unit, modprobe line and WirePlumber rule, and that
  `source = "pipewire"` renders the same output as before.
- `just check`.

Live on ali-desktop, after the switch:

1. Slots 2, 4, 5 and 6 each deliver 60 frames to `v4l2-ctl --stream-mmap` at
   the same time.
2. `pw-cli ls Node` lists slots 5 and 6, and no node for the physical camera
   or slots 1-4.
3. A gst `pipewiresrc` on the slot 5 node gets 1080p60 while Zoom's slot is
   also being read.
4. Unbind the camera's USB device while reading slot 2, then rebind it.
   Frames resume within ~10 s of the rebind.
5. Zoom test call shows live video; OBS shows live video from slot 5.

## 7. Documentation

- ADR 0072, "One decoder owns the webcam": the EBUSY finding, the
  client-node stall, and why B, C and eBPF were rejected.
- Update the module's top comment, which says PipeWire owns the camera.

## 8. Follow-up, not in this spec

- The `obs-virtual-camera` bridge (slot 1 -> PipeWire) still uses a gst
  `pipewiresink` client node, the link type that stalls. It could move to a
  WirePlumber-visible loopback like slots 5 and 6.
- Measure real decode and copy cost. If the copies matter, revisit option B.
