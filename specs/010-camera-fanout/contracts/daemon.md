# Contract: `camera-fanout` daemon

## Command line

```text
camera-fanout --device <path> --input <W>x<H>@<FPS> --output <path>=<W>x<H>@<FPS>|mjpeg [--output ...]
```

| Flag | Required | Example |
|---|---|---|
| `--device` | yes | `/dev/webcam` |
| `--input` | yes | `1920x1080@60` |
| `--output` | one or more | `/dev/video11=1280x720@30`, `/dev/video16=mjpeg` |

`<path>=mjpeg` is a passthrough slot.
It is formatted MJPEG at the input size and fps, and gets each camera JPEG unchanged, with its own `bytesused`.
A JPEG larger than the slot's buffer is dropped and counted, never truncated.

Exit codes:

| Code | Meaning |
|---|---|
| 0 | SIGTERM, clean shutdown |
| 1 | camera reopen failed for 60 s |
| 2 | bad flags or slot validation failed (see data-model.md) |
| 3 | a loopback could not be opened or formatted at start-up |

## systemd user unit (rendered by the module)

```ini
[Unit]
Description=Fan the webcam out to v4l2loopback slots
After=pipewire.service
PartOf=graphical-session.target
StartLimitIntervalSec=0

[Service]
Type=notify
NotifyAccess=main
ExecStart=<camera-fanout> --device ... --input ... --output ...
WatchdogSec=5
Restart=always
RestartSec=2

[Install]
WantedBy=graphical-session.target
```

`READY=1` is sent after the first frame is written. `WATCHDOG=1` once per frame batch.

## Journal

Per-minute summary, one line, `key=value`, ISO 8601 UTC timestamp from journald:

```text
stats input_fps=60.0 decode_ms_p50=3.9 decode_ms_p99=5.2 reopens=0 video11=1800/0 video12=0/1800 video13=1800/0 video14=3600/0 video15=1800/0
```

Per slot `written/skipped`, then `/oversize` once a passthrough slot has dropped a frame too big for its buffer (`video16=1795/0/5`).

Error lines always carry device, operation and errno:

```text
camera reopen device=/dev/webcam op=VIDIOC_DQBUF errno=ENODEV backoff_ms=500
slot error device=/dev/video13 op=VIDIOC_QBUF errno=EINVAL
```

## Module options (`modules.virtual-cameras`)

| Option | Type | Default |
|---|---|---|
| `source` | `"pipewire"` \| `"device"` | `"pipewire"` |
| `device` | path | `/dev/webcam` |
| `input` | `{ width, height, framerate }` | `1920x1080@60` |
| `slots.<N>.width/height/framerate` | int | global `width/height/framerate` |
| `slots.<N>.exclusiveCaps` | bool | global `exclusiveCaps` |
| `slots.<N>.pipewire` | bool | `!hideFromPipewire` |
| `slots.<N>.fed` | bool | `true` |
| `slots.<N>.format` | `"yuyv"` \| `"mjpeg"` | `"yuyv"`; `"mjpeg"` needs device mode and no width/height/framerate |

`source = "pipewire"` with no `slots` set renders the same config as before this feature.
