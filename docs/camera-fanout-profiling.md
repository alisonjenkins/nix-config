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
