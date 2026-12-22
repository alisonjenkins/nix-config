# Feature Specification: Camera fan-out

**Feature Branch**: `docs/camera-fanout-design`

**Created**: 2026-12-02

**Status**: Draft

**Input**: User description: "Camera fan-out for ali-desktop: one Rust daemon owns the OBSBOT Tiny 2 Lite webcam, decodes MJPG once, and fans it out to one v4l2loopback per consumer (Zoom, opentrack, spare, two PipeWire-visible slots for OBS and browsers), replacing the stalling gst pipewiresink bridges."

## Background

The OBSBOT Tiny 2 Lite on ali-desktop must feed two kinds of app at the same time:

- **PipeWire apps:** OBS, browsers, the desktop portal.
- **V4L2-only apps:** Zoom, opentrack.

Today the camera keeps freezing. The chain is: PipeWire owns the camera, then gst bridges republish it as client nodes, then per-slot feeders write loopback devices. The client-to-client link stalls every time (measured 2026-12-01 on PipeWire 1.6.11: about 20 buffers, then the node is never scheduled). Restarting the bridge does not help, because it stalls again.

Facts that shape the feature, all measured:

- The camera is USB 2.0. It delivers 1080p60 only as MJPG; raw output stops at 640x360. One JPEG decode per frame is unavoidable, so end-to-end zero copy is impossible.
- The decode must run on the CPU. The GPU's JPEG decoder resets the RX 9070.
- A loopback device allows one streaming reader at a time. A second reader gets `EBUSY` (tested 2026-12-02). No module parameter changes this. So each V4L2 app needs its own loopback device.
- A PipeWire daemon v4l2 node feeding a client works. Only client-to-client links stall.

Options weighed (detail in ADR 0072, written with this feature):

| Option | Verdict |
|---|---|
| A. One decoder, one loopback per consumer | Chosen |
| B. Patch v4l2loopback for many readers | Rejected for now: saves ~3% of one core, costs a carried kernel patch and buffer-lifetime races. A can grow into B later. |
| C. Keep PipeWire as hub, fix the stall | Rejected: root cause unknown; decodes twice. |
| eBPF | Not viable for fan-out: cannot turn `EBUSY` into success or manage video buffers. Useful only for stall tracing. |

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Every app sees the camera at once (Priority: P1)

Alison joins a Zoom call while OBS records and opentrack tracks her head. A browser tab also uses the camera. Every app shows live video at the same time, and none blocks another.

**Why this priority**: This is the reason for the feature. Today one app freezes or takes the camera from the others.

**Independent Test**: Open the Zoom slot, the opentrack slot, the OBS PipeWire source and the browser PipeWire source at the same time. Each must deliver frames for 60 seconds.

**Acceptance Scenarios**:

1. **Given** the camera is plugged in and the service runs, **When** Zoom, opentrack, OBS and a browser open their camera at once, **Then** each gets live video at its own size and rate.
2. **Given** Zoom is reading its slot, **When** a second V4L2 app opens the same slot, **Then** the second app gets "device busy", and Zoom keeps its video.
3. **Given** one reader stops reading but keeps its device open, **When** the other slots run, **Then** their frame rate does not drop.

---

### User Story 2 - The camera recovers by itself (Priority: P1)

The camera drops off the USB bus, stalls without an error, or the service crashes. Video comes back on its own within seconds. Alison does not restart anything.

**Why this priority**: Freezes are today's main pain. Recovery that needs a manual restart does not fix it.

**Independent Test**: Unbind the camera's USB device while a slot is read, then rebind it. Frames resume without any manual step.

**Acceptance Scenarios**:

1. **Given** a slot is being read, **When** the camera is unplugged and plugged back, **Then** frames resume within 10 seconds of the replug, and the reader keeps its device open the whole time.
2. **Given** the camera stops sending frames without an error, **When** 2 seconds pass with no frame, **Then** the service reopens the camera.
3. **Given** the service hangs, **When** 5 seconds pass without a heartbeat, **Then** the service manager kills and restarts it.
4. **Given** the camera stays absent, **When** reopening fails for 60 seconds, **Then** the service exits with an error and the service manager keeps retrying.

---

### User Story 3 - Light enough to leave on (Priority: P2)

The camera service runs all the time. It costs less CPU than today's bridges and stays small in memory, so leaving it on costs nothing noticeable while gaming or streaming.

**Why this priority**: Always-on is a user decision. It is only acceptable if the cost is low.

**Independent Test**: Run all slots under load for 60 seconds. Compare CPU against the recorded baseline of today's bridges at the same outputs, and read the resident memory.

**Acceptance Scenarios**:

1. **Given** every slot is read, **When** CPU is measured over 60 seconds, **Then** it is below today's bridge pipeline at the same outputs.
2. **Given** the service has run for an hour, **When** memory is read, **Then** it is under 30 MB resident and has not grown.

---

### User Story 4 - Optimised by measurement, not guesses (Priority: P2)

Every optimisation after the first version is chosen from a flamegraph and kept only if a second flamegraph shows the gain. The results are written down so a later change can be judged against them.

**Why this priority**: Alison asked for the lightest possible service, found with flamegraphs.

**Independent Test**: Read the profiling document. Each iteration has before and after flamegraphs and a CPU figure.

**Acceptance Scenarios**:

1. **Given** the first working version, **When** it is profiled under live load, **Then** on-CPU (kernel stacks included) and off-CPU flamegraphs are recorded.
2. **Given** a flamegraph, **When** an optimisation is made, **Then** it targets the widest bar, and a new flamegraph and CPU figure are recorded.
3. **Given** the remaining time is in the JPEG decode itself, or the last gain was under 1% of one core, **When** the loop is judged, **Then** profiling stops and the final numbers go into the ADR.

---

### User Story 5 - Other machines unchanged (Priority: P3)

The laptops keep today's camera setup. Nothing about them changes.

**Why this priority**: The change is for ali-desktop only. The shared module must not break other hosts.

**Independent Test**: Evaluate a laptop's configuration before and after. The rendered camera config is identical.

**Acceptance Scenarios**:

1. **Given** a host that does not opt in, **When** its configuration is built, **Then** its loopback, PipeWire and service config match the previous build byte for byte.

### Edge Cases

- **Nobody reads any slot.** The camera keeps streaming (always-on), but the service decodes and writes only one frame a second (FR-004a). The stall detector watches the camera, so it must not fire for lack of readers.
- **A reader is slow.** That slot skips frames. Other slots are unaffected.
- **A loopback write fails.** That slot drops the frame and retries on the next one. Other slots continue.
- **OBS's own virtual camera.** Slot 1 stays written by OBS, not by this service.
- **A browser tries to use a V4L2 slot.** Slots 1-4 are hidden from PipeWire, so it cannot.
- **The camera re-enumerates with a new device node.** The service follows the stable `/dev/webcam` name.
- **The service starts before the camera exists.** It waits with backoff, the same as after an unplug.

## Requirements *(mandatory)*

### Functional Requirements

**Camera ownership and fan-out**

- **FR-001**: One service MUST be the only opener of the physical camera on ali-desktop. PipeWire MUST NOT open it.
- **FR-002**: The service MUST capture the camera at 1920x1080, 60 fps, MJPG, and keep it open while the session runs (always-on).
- **FR-003**: The service MUST decode each camera frame at most once, on the CPU, and never through the GPU.
- **FR-004**: The service MUST write each enabled output slot at that slot's configured size and rate.
- **FR-004a**: The service MUST NOT decode, scale or write frames for a slot no app is reading, beyond one frame a second, and MUST return to the slot's full rate within one of its frames once an app starts reading. If the driver cannot report readers, the slot is always written.
- **FR-005**: The service MUST serve these slots:

  | Slot | Device | Written by | Size and rate | Read by | Visible to PipeWire |
  |---|---|---|---|---|---|
  | 1 | video10 | OBS | n/a | OBS virtual-camera bridge | no |
  | 2 | video11 | service | 1280x720@30 | Zoom | no |
  | 3 | video12 | service | 1280x720@30 | spare V4L2 app | no |
  | 4 | video13 | service | 1280x720@30 | opentrack | no |
  | 5 | video14 | service | 1920x1080@60 | OBS (through PipeWire) | yes |
  | 6 | video15 | service | 1280x720@30 | browsers, portal | yes |

- **FR-006**: A slot whose reader is not ready MUST skip that frame, and MUST NOT delay any other slot.
- **FR-007**: PipeWire MUST expose slots 5 and 6 as camera sources, and MUST hide the physical camera and slots 1-4.

**Recovery**

- **FR-008**: The service MUST reopen the camera after 2 seconds with no frame.
- **FR-009**: The service MUST reopen the camera after a device-gone or I/O error, retrying with backoff capped at 5 seconds. Loopback devices MUST stay open and keep their format during this, so readers see a pause, not a lost device.
- **FR-010**: The service MUST exit with a non-zero status after 60 seconds of failed reopens, and the service manager MUST restart it without a retry limit.
- **FR-011**: The service MUST send a liveness heartbeat while frames flow, and MUST be killed and restarted when 5 seconds pass without one.
- **FR-012**: The service MUST report ready only after it writes its first frame.
- **FR-013**: The existing camera resume hook MUST restart this service on camera re-enumeration, as a backstop.

**Observability**

- **FR-014**: The service MUST log one summary line per minute to the journal: input fps, decode time p50 and p99, frames written and skipped per slot, and reopen count.
- **FR-015**: Every reopen and slot error MUST log the device, the failing operation and the error code.

**Efficiency and measurement**

- **FR-016**: The service MUST NOT allocate memory per frame. Buffers are allocated at start-up and on format change only.
- **FR-017**: The service MUST be written in Rust, as the user asked.
- **FR-018**: Optimisation MUST follow the profiling loop in User Story 4, starting from a recorded flamegraph baseline of today's bridges. Results MUST go in `docs/camera-fanout-profiling.md`.
- **FR-019**: Profiling MUST NOT permanently loosen kernel profiling settings in the configuration. Any loosening is temporary and done by hand by the user.

**Configuration and scope**

- **FR-020**: The shared virtual-camera module MUST let a host choose between today's PipeWire-fed loopbacks and the new single-decoder mode, with per-slot size, rate, exclusivity, PipeWire visibility and writer.
- **FR-021**: Hosts that do not choose the new mode MUST render the same configuration as before.
- **FR-022**: On ali-desktop the old bridges, their options and the per-slot feeder override MUST be removed.
- **FR-023**: The camera control script (`vcam start|stop|restart|status`) MUST act on the new service in the new mode.
- **FR-024**: opentrack MUST keep reading slot 4.

**Documentation**

- **FR-025**: ADR 0072, "One decoder owns the webcam", MUST record the `EBUSY` finding, the client-node stall, the rejected options and the final measured numbers.
- **FR-026**: The module's top comment MUST stop saying PipeWire owns the camera.

### Key Entities

- **Camera**: the OBSBOT Tiny 2 Lite, reached through the stable name `/dev/webcam`. One opener only.
- **Slot**: one loopback device with a fixed size, rate, writer and PipeWire visibility. Serves one streaming reader.
- **Service**: the always-on decoder that owns the camera and writes slots 2-6.
- **Profiling iteration**: one optimisation, with before and after flamegraphs and CPU figures.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Slots 2, 4, 5 and 6 each deliver 60 frames at the same time, with no "device busy" error.
- **SC-002**: OBS gets 1080p60 from slot 5 while Zoom's slot is read at the same time.
- **SC-003**: After a camera unplug and replug, frames resume within 10 seconds, with no manual step.
- **SC-004**: Over one week of normal use, no camera freeze needs a manual restart.
- **SC-005**: CPU use is below today's bridge pipeline at the same outputs, measured and recorded in the ADR.
- **SC-006**: Resident memory stays under 30 MB after one hour of running.
- **SC-007**: Every optimisation kept has before and after flamegraphs and a CPU figure in the profiling document.
- **SC-008**: Laptop configurations are unchanged, byte for byte.

## Assumptions

- **Host scope**: ali-desktop only. The laptops keep today's setup.
- **Camera mode**: 1080p60 MJPG is the only mode needed. Nothing uses 4K30 today.
- **Stable name**: `services.camera-resume` keeps providing `/dev/webcam`.
- **OBS repoint**: OBS's camera source is repointed once, by hand, to the slot 5 node after the first switch.
- **Browsers**: browsers are not trusted to accept 1080p, so they get their own 720p slot.
- **JPEG subsampling**: unknown until a frame is recorded (4:2:2 or 4:2:0). The first implementation task records one and checks.
- **Stopgap**: the hand-started `vcam2-direct` unit is removed once this feature is live.
- **Discarded work**: the `fix/camera-bridge-watchdog` worktree is dropped; this feature replaces it.

## Out of Scope

- The `obs-virtual-camera` bridge (slot 1 to PipeWire). It still uses a client node and could move to a PipeWire-visible loopback later.
- Option B, the multi-reader kernel patch. Revisit only if measured copy cost matters.
