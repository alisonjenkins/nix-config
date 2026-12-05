# Data Model: Camera fan-out

## InputMode

| Field | Type | Rule |
|---|---|---|
| width, height | u32 | default 1920x1080; must be a mode the camera offers |
| fps | u32 | default 60 |
| pixfmt | fourcc | `MJPG` only |

## Slot

One v4l2loopback device the daemon writes.

| Field | Type | Rule |
|---|---|---|
| path | path | `/dev/videoN`, unique across slots |
| width, height | u32 | even width (YUYV packs pairs); ≤ input size |
| fps | u32 | must divide input fps (60 → 60, 30, 20, ...) |
| every | u32 | derived: input fps / slot fps |
| free_buffers | fixed list | mmap'd buffers not queued to the kernel |
| written, skipped | u64 | counters for the stats line |
| kind | YUYV \| MJPEG passthrough | passthrough: input size and fps, any width, no decode |
| oversize | u64 | passthrough only: JPEGs larger than the buffer, dropped |

Module-side slot (Nix) adds: `exclusiveCaps` (bool), `pipewire` (bool, visible to PipeWire), `fed` (bool, false for slot 1), `format` (`"yuyv"` or `"mjpeg"`). Only `fed = true` slots become `--output` flags.

Validation at start-up, exit with a clear error on failure: duplicate paths, odd width, fps not dividing input fps, slot larger than input. Passthrough slots are checked for duplicate paths only.

## Planes

Preallocated at start-up and on format change only.

- Decoded Y, U, V at input size and camera subsampling.
- One scaled Y, U, V set per distinct output size other than input.

## Supervisor state machine

```text
        start
          │
          ▼
   ┌──► Opening ──ok──► Streaming ◄──frame──┐
   │      │                │  │             │
   │   ENOENT/EIO      2 s no frame         │
   │      │            ENODEV/EIO           │
   │      ▼                │  └─────────────┘
   │   Backoff ◄───────────┘
   │  250 ms ×2, cap 5 s
   │      │
   └──────┘   failing > 60 s ──► Exit(1)
```

- **Opening**: open camera, set format, request buffers, stream on. Loopback slots are opened once at start and stay open across camera reopens.
- **Streaming**: per frame, decode, scale, write due slots, send `WATCHDOG=1`. First write sends `READY=1`.
- **Backoff**: camera closed; slots keep their format; readers see a pause.
- The 60 s give-up timer resets on any successful frame.

## Stats line (per minute)

Fields: `input_fps`, `decode_ms_p50`, `decode_ms_p99`, per slot `written`/`skipped`, `reopens`. Format in [contracts/daemon.md](./contracts/daemon.md).
