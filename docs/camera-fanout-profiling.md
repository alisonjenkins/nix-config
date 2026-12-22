# camera-fanout profiling

CPU and memory of the webcam path on ali-desktop, before and after camera-fanout (spec 010, SC-005, SC-006).

## Baseline (gst bridges)

### Run 1: bridges stalled (2026-12-02T19:04:37Z)

State before the run:

| Unit | PID | Up | PipeWire node | State |
|---|---|---|---|---|
| `obsbot-raw-camera-720p` | 3936044 | 2h28m | none (`obsbot-raw` missing) | wedged |
| `obsbot-raw-camera` | 4064266 | 1h44m | `obsbot-raw-1080p`, suspended | stalled |

`vcam2-direct` had already failed. No `virtual-camera@` unit was running.

Method:

1. A reader (`pipewiresrc autoconnect=false ! fakesink`) was linked to `obsbot-raw-1080p:capture_1` with `pw-link`.
   `pipewiresrc target-object=obsbot-raw-1080p` fails with `stream error: target not found`, by name and by serial.
2. `perf record -F 999 -g -p 3936044,4064266 -- sleep 60` and `pidstat -u -r -p 3936044,4064266 1 60` ran together.
3. `perf script | inferno-collapse-perf | inferno-flamegraph` rendered the SVG.

Kernel stacks were enabled for the session (`perf_event_paranoid=1`, `kptr_restrict=0`), set by hand, not in config (FR-019).

Results:

| Process | %usr | %system | %CPU | RSS |
|---|---|---|---|---|
| 720p bridge (3936044) | 0.00 | 0.00 | 0.00 | 34 MB |
| 1080p bridge (4064266) | 0.10 | 0.17 | 0.27 | 96 MB |

- The reader received 20 frames in about 70 s, about 0.3 fps against 60 fps expected.
- perf captured 417 samples in 60 s.
  All are in `pipewire-main-loop` and the `pipewiresrc0` thread; `jpegdec` and `videoconvert` do not appear.
- Flamegraph: [2026-12-02-gst-bridges-stalled.svg](camera-fanout-profiling/2026-12-02-gst-bridges-stalled.svg).

Reading: this run records the stall that camera-fanout replaces, not the cost of a working bridge.
The near-zero CPU means the bridges were not decoding.
A working-bridge CPU figure needs both units restarted and read for 60 s; that is run 2.

### Run 2: bridges restarted (2026-12-02T19:07:43Z)

Both units were restarted first (`obsbot-raw-camera-720p` PID 614290, node `obsbot-raw`; `obsbot-raw-camera` PID 614291, node `obsbot-raw-1080p`).
One reader was linked to each node, as in run 1, and the same `perf` and `pidstat` commands ran for 60 s.

| Process | %usr | %system | %CPU | RSS |
|---|---|---|---|---|
| 720p bridge (614290) | 0.10 | 0.20 | 0.30 | 64 MB |
| 1080p bridge (614291) | 0.08 | 0.18 | 0.27 | 97 MB |

- Each reader received 20 frames in about 70 s.
- Both readers saw the same pattern: 5 frames at 60 fps, a 20 s gap, 15 frames at 60 fps, then nothing.
- `pw-top` showed the camera node running at 60 fps while both bridge nodes sat suspended.
- perf captured 783 samples; `jpegdec` does not appear.
- Flamegraph: [2026-12-02-gst-bridges-restarted.svg](camera-fanout-profiling/2026-12-02-gst-bridges-restarted.svg).

Reading: the stall is not a slow degradation.
Fresh bridges stall within 100 ms of a reader connecting.
A working-bridge figure cannot be measured on this machine, so run 3 measures the bridges' decode chain on its own.

### Run 3: bridge decode chain on fixtures (2026-12-02T19:11:48Z)

The bridges' own pipeline, with `pipewiresrc` and `pipewiresink` swapped for a file source and a paced sink:

```text
multifilesrc location=frame-%d.jpg index=0 stop-index=4 loop=true caps=image/jpeg,width=1920,height=1080,framerate=60/1
  ! queue ! jpegdec ! videoscale ! videoconvert ! video/x-raw,format=YUY2[,width=1280,height=720]
  ! queue ! fakesink sync=true
```

Two instances ran together, 720p and 1080p, as the two bridges do.
The input is the synthetic fixtures in `pkgs/camera-fanout/tests/fixtures/`.

| Pipeline | Frames in ~75 s | %usr | %system | %CPU | RSS |
|---|---|---|---|---|---|
| 720p (decode + scale + convert) | 4499 (60 fps) | 29.03 | 0.32 | 29.35 | 44 MB |
| 1080p (decode + convert) | 4499 (60 fps) | 20.23 | 1.30 | 21.53 | 51 MB |
| Total | | | | 50.88 | 95 MB |

%CPU is a share of one core.

- `libjpeg` holds 70 % of samples, `libgstvideo` (scale and convert) 18 %, ORC kernels 6 %.
- Each pipeline decodes every frame on its own, so the full 1080p decode is paid twice.
- Flamegraph: [2026-12-02-gst-decode-fixtures.svg](camera-fanout-profiling/2026-12-02-gst-decode-fixtures.svg).

Reading: about half a core is the baseline for SC-005.
It is a lower bound: the fixtures are about 121 KB a frame against about 239 KB from the webcam, and decode cost grows with entropy-coded data.
camera-fanout decodes once, so its figure should sit near one pipeline's decode cost, not two.

## camera-fanout iterations (T034)

Rule: change the widest non-decode bar, re-run the benches, keep the change only if it saves at least 1 % of one core.

### Iteration 0: live daemon, no readers (2026-12-02T20:31:25Z start)

| Measure | Value |
|---|---|
| %CPU (one core) | 47.88 |
| VmRSS | 43.5 MB |
| RssAnon | 9.1 MB |
| RssFile | 34.3 MB (mmapped loopback buffers) |

perf shares of daemon samples:

| Function | Share |
|---|---|
| `PlaneScaler::scale` | 41.94 % |
| `decode_mcu` (libjpeg-turbo) | 26.41 % |
| `pack_yuyv` | 14.93 % |
| `jsimd_idct` AVX2 | ~12 % |
| `decompress_onepass` | 3.58 % |

Reading: the scaler is the widest bar, wider than decode.
SC-006 (under 30 MB) holds for anonymous memory; file-backed RSS is the loopback buffers the kernel owns.

### Iteration 1: flat fixed-width scaler kernels

Change: one flat kernel table padded to the widest kernel, and a horizontal pass specialised on the tap count.
Output is bit-identical to the previous scaler; the frame path still allocates nothing.

| Bench | Before | After | Change |
|---|---|---|---|
| `scale_y_1080_to_720` | 3.09 ms | 2.16 ms | -30 % |
| `scale_frame_1080_to_720` | 6.17 ms | 4.30 ms | -30 % |
| `pipeline_720p` | 9.03 ms | 7.06 ms | -22 % |
| `fast_image_resize` reference | 1.31 ms | 1.28 ms | n/a |

Saving: about 5.6 % of one core at 30 scaled frames a second. Kept.

Rejected first attempt: swapping the scaler for `fast_image_resize` failed the no-allocation test (about 2400 allocations a frame), the reason T030a replaced it.

Next candidate: pack YUYV once per distinct output size and copy it to other slots of that size.
Estimated saving is about 1.5 % of one core; live numbers after the switch decide whether it is worth doing.

Live after the switch (2026-12-02T20:51Z, no readers, `pidstat 1 60`): 40.17 % of one core against 47.88 % in iteration 0, a saving of 7.7 % of a core.
RssAnon is 9.0 MB, unchanged.

### Iteration 2: no work for slots nobody reads

Live before the change (2026-12-22, two 20 s samples, Photon reading video14 at 1080p60): 32.4 % and 32.6 % of one core.
The unit's average since it started the day before was about 31 %, so the cost did not depend on a reader.

Change: decode, scale and pack only for slots an app is streaming from, and write one frame a second to the others.
The daemon learns about readers from v4l2loopback's `V4L2_EVENT_PRI_CLIENT_USAGE` event (0.15.4).

Expected: about one sixtieth of the decode work with no reader, no scaling while only the 1080p slot is read, and no per-frame decoding while only the MJPEG slot is read.
Live numbers wait for the next switch.
