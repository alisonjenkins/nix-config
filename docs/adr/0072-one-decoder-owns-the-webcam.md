# 0072. One decoder owns the webcam

- Status: Accepted, final numbers pending (T031)
- Date: 2026-12-02

## Context

The OBSBOT Tiny 2 Lite on ali-desktop must serve two kinds of app at once.
PipeWire apps are OBS, browsers and the desktop portal. V4L2-only apps are
Zoom and opentrack. Today the camera keeps freezing.

The old chain had three steps:

1. PipeWire owns the camera.
2. Two gst bridges read it, decode it and republish it through
   `pipewiresink` as client nodes.
3. `virtual-camera@N` feeders copy those nodes into v4l2loopback devices.

Two measured facts break this chain.

### A second V4L2 reader gets EBUSY

A v4l2loopback device allows one streaming reader.
Tested on 2026-12-02 with three `v4l2-ctl --stream-mmap` readers on `/dev/video11`:

- The first reader ran at 30 fps.
- The other two failed with `VIDIOC_REQBUFS returned -1 (Device or resource busy)`.
- No module parameter changes this.

So each V4L2 app needs its own loopback device.

### The client-node link stalls

Measured on 2026-12-01 with PipeWire 1.6.11:

- Daemon v4l2 node to client `pipewiresrc`: 60 frames in about 1 s.
- Client `pipewiresink` to client `pipewiresrc`: about 20 buffers, then the node is never scheduled (`pw-top` quantum 0).

A gst `watchdog` restart does not help, because the bridge stalls again.
The root cause is unknown.

The profiling run 2 on 2026-12-02T19:07:43Z shows the same stall on fresh bridges:

- Both bridges were restarted. One reader was linked to each node.
- Each reader got 5 frames at 60 fps, then a 20 s gap, then 15 frames at 60 fps, then nothing.
- The camera node ran at 60 fps while both bridge nodes sat suspended.
- A fresh bridge stalls within 100 ms of a reader connecting, so the stall is not slow decay.

ADR 0061 moved the bridges' decode to the GPU (`vajpegdec`).
This ADR does not keep that choice. See "Decode on the CPU" below.

## Decision

Use option A: one decoder, one loopback per consumer.

A Rust daemon, `camera-fanout` (`pkgs/camera-fanout`), owns the camera.
It runs as the user unit `camera-fanout.service`, enabled by
`modules.virtual-cameras.source = "device"`.

Per camera frame, the daemon:

1. Dequeues one MJPG buffer from the camera. No copy.
2. Decodes it with libjpeg-turbo straight to planar YUV, in the JPEG's own subsampling.
3. Scales the planes once for each distinct output size.
4. Packs YUYV into each due loopback's kernel buffer, then queues it.

Passthrough slots skip steps 2 to 4.
The daemon copies the camera's JPEG into them, before decoding.
If every slot is passthrough, it never decodes.

Steps 2 to 4 run only for slots an app is reading.
v4l2loopback reports readers with its `V4L2_EVENT_PRI_CLIENT_USAGE` event, and the daemon subscribes to it on every slot.
A slot nobody reads gets one frame a second, not none: a new reader is first handed the last frame written, which would otherwise be as old as the last reader.
The camera itself keeps streaming, so the stall detector and the reopen path work the same with or without readers.
On a driver without the event the slot is always written.

The daemon is single-threaded. It uses no GStreamer.

The loopback slots:

| Slot | Device | Size | Reader | exclusive_caps | Visible to PipeWire |
|---|---|---|---|---|---|
| 1 | video10 | n/a (OBS writes) | obs-virtual-camera bridge | 1 | no |
| 2 | video11 | 1280x720@30 | Zoom | 1 | no |
| 3 | video12 | 1280x720@30 | spare V4L2 app | 1 | no |
| 4 | video13 | 1280x720@30 | opentrack | 1 | no |
| 5 | video14 | 1920x1080@60 | PipeWire: OBS | 0 | yes |
| 6 | video15 | 1280x720@30 | PipeWire: browsers, portal | 0 | yes |
| 7 | video16 | 1920x1080@60 MJPEG, undecoded | PipeWire: Photon | 0 | yes |

Slots 5, 6 and 7 use `exclusive_caps=0`.
WirePlumber probes a device when it appears, before any writer exists.
With `exclusive_caps=1` it would see an output-only device and never make a source node.
PipeWire reads slots 5, 6 and 7 through its own v4l2 monitor, the daemon-node path that works.

WirePlumber disables the physical camera, so only the decoder opens it.
Slots 1 to 4 are hidden from PipeWire by `api.v4l2.path`.

### Decode on the CPU

The camera delivers 1080p60 only as MJPG. It is USB 2.0. One JPEG decode per frame is unavoidable, so zero copy end to end is impossible.

The decode runs on the CPU. The VA-API JPEG decoder in gst-plugins-bad hangs the RX 9070's JPEG engine and resets the GPU.
So gst-plugins-bad stays off the plugin path, and the daemon avoids GStreamer altogether.
This supersedes the GPU decode in ADR 0061.

### Why A

- It needs no kernel patch. v4l2loopback stays as shipped.
- It removes the client-to-client link that stalls. PipeWire reads its loopbacks through the daemon-side v4l2 node, the path that measured 60 frames in about 1 s.
- It decodes the camera once. The gst bridges decoded it twice.
- Option B can still come later. A can grow into B by changing only the sink side.

## Alternatives rejected

| Option | Verdict | Reason |
|---|---|---|
| A. One decoder, one loopback per consumer | Chosen | See "Why A". |
| B. Patch v4l2loopback for many streaming readers | Rejected for now | Saves only the per-slot copies, about 3% of one core. Costs a carried kernel patch, buffer-lifetime races with slow readers, and an estimated 2 to 3 days. |
| C. Keep PipeWire as hub, fix the client-node stall | Rejected | Root cause unknown. Decodes twice, once in the bridge and once in OBS. |
| eBPF | Not viable for fan-out | Cannot turn v4l2loopback's EBUSY into success. No V4L2 struct_ops. Cannot manage vb2 buffers. Useful only for tracing the stall. |

## Consequences

- One process owns the camera. Its failure modes are:
  - No frame within 2 s: stream off, then close and reopen the camera.
  - Unplug or `EIO`/`ENODEV`: reopen with backoff, capped at 5 s. Loopbacks stay open, so readers see a pause.
  - Reopen fails for 60 s: exit non-zero, and systemd restarts the unit.
  - Hang: `WatchdogSec=5` kills and restarts it.
- A loopback ioctl error drops that slot's frame and retries the next one.
  Other slots continue.
- A slow reader skips frames. It cannot stall the camera or another slot.
- The full 1080p decode is paid once, not twice. The daemon's decode cost should be near one bridge pipeline's, not two.
- Extra copies are estimated, not measured: about 350 MB/s in total. That is under 1% of DDR5 bandwidth and about 3% of one core.
- Decode, scale and pack times in the design doc are estimates, not measurements.
- The profiling kernel settings (`perf_event_paranoid`, `kptr_restrict`) are set by hand for each session, not in nix-config.
- OBS must be repointed once to the slot 5 node, a manual step after the switch.
- The `obs-virtual-camera` bridge (slot 1 to PipeWire) still uses the gst `pipewiresink` client-node link, which is the link that stalls.
  Moving it to a WirePlumber-visible loopback like slots 5 and 6 is follow-up work.

## Evidence

### Baseline (gst bridges)

Run 3 of `docs/camera-fanout-profiling.md`, on the bridges' own decode chain.
The source is the synthetic fixtures in `pkgs/camera-fanout/tests/fixtures/`, not the live camera.

| Pipeline | Frames in ~75 s | %usr | %system | %CPU | RSS |
|---|---|---|---|---|---|
| 720p (decode, scale, convert) | 4499 (60 fps) | 29.03 | 0.32 | 29.35 | 44 MB |
| 1080p (decode, convert) | 4499 (60 fps) | 20.23 | 1.30 | 21.53 | 51 MB |
| Total | | | | 50.88 | 95 MB |

%CPU is a share of one core.
About half a core is the SC-005 baseline.
It is a lower bound: the fixtures are about 121 KB a frame, against about 239 KB from the webcam.

### Final numbers

Pending T031: CPU and RSS after one hour live.

The targets are below the baseline for CPU (SC-005) and under 30 MB RSS after one hour (SC-006).

## Revisit when

- Measured CPU misses the 16.7 ms frame budget. Then add threads.
- Measured copy cost matters. Then revisit option B.
- The VA-API JPEG decoder is fixed and proves safe on the RX 9070. Then the decode choice can be reviewed.
