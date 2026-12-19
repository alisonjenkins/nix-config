# Quickstart: validate camera fan-out

Contracts: [contracts/daemon.md](./contracts/daemon.md). Spec criteria: [spec.md](./spec.md).

## 1. Offline checks

```bash
nix build .#camera-fanout          # fmt, clippy, unit + recovery tests in checkPhase
just check
nix build .#checks.x86_64-linux.camera-fanout-vm
nix build .#checks.x86_64-linux.virtual-cameras-eval
```

Expected: all pass. The VM test reads every slot at once, kills the fake camera writer, and sees frames resume.

## 2. Baseline (before switching ali-desktop)

Record the gst bridges' CPU and flamegraph at the same outputs. Steps in `docs/camera-fanout-profiling.md`. Needed for SC-005.

## 3. After switch on ali-desktop

1. Service is up:

   ```bash
   systemctl --user status camera-fanout
   ```

2. All V4L2-only slots at once (SC-001). Slots 14 and 15 are read by PipeWire, which holds each as its single reader, so a second reader there gets `EBUSY` by design. Run together, each must report frames:

   ```bash
   for n in 11 12 13; do v4l2-ctl -d /dev/video$n --stream-mmap --stream-count=60 & done; wait
   ```

   If slots 11 to 13 are read from several `v4l2-ctl` processes started at the same instant, one may fail with `VIDIOC_CREATE_BUFS` (tool race); stagger the starts by a second.

3. PipeWire sees only slots 5 and 6:

   ```bash
   pw-cli ls Node | grep -i -e 'video1[0-5]' -e obsbot
   ```

   Expected: slot 5 and 6 nodes; no physical camera, no slots 1-4.

4. OBS at 1080p60 while Zoom's slot is read (SC-002): start `v4l2-ctl -d /dev/video11 --stream-mmap` and read slot 5's node with `gst-launch-1.0 pipewiresrc target-object=<slot5 node> ! fakesink -v`.

5. Unplug recovery (SC-003): while reading slot 2, unbind and rebind the camera's USB device (sudo, run by the user). Frames resume within 10 s of rebind; the reader never exits.

6. Light (SC-006): `ps -o rss= -C camera-fanout` under 30000 KB after one hour.

7. Zoom test call and OBS both show live video.

## 4. Laptop unchanged (SC-008)

```bash
nix eval --raw .#nixosConfigurations.ali-framework-laptop.config.boot.extraModprobeConfig
```

Compare with the same command on `main`: identical.
