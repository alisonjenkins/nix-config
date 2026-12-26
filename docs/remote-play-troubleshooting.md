# Remote Play troubleshooting

Symptom first. Each check says what to run, what the answer means, and which
decision record explains the mechanism. How the pieces fit together is in
[`steam-remote-play-streaming.md`](steam-remote-play-streaming.md); why each
one exists is in [`adr/`](adr/README.md).

**The one rule: trust the logs, not the picture.** A desktop stream also shows
the game. A frozen frame looks like a slow one. Most wrong turns so far came
from reasoning about what the client showed instead of what Steam logged.

## Symptoms

| Symptom | Check first | Record |
|---|---|---|
| Camera stops turning at the edge of the client window | [Stream mode](#which-mode-is-the-stream-in). Desktop mode means absolute mouse. | [0007](adr/0007-remote-play-game-mode.md) |
| Stream shows the whole desktop, not just the game | [Stream mode](#which-mode-is-the-stream-in), then [the shim's decision](#did-the-shim-launch-the-game-directly) | [0007](adr/0007-remote-play-game-mode.md) |
| Video frozen on one frame, input still works | [Which process Steam captures](#which-process-is-steam-capturing) | [0007](adr/0007-remote-play-game-mode.md) |
| Stream is a near-black rectangle | `grep 'Capture method' streaming_log.txt`: `Desktop Black Frame` that never becomes `Game Vulkan` or `PipeWire`, after `no more input formats` earlier in the log, means Steam's capture died. Restart Steam | PENDING.md item 9 |
| `Desktop Black Frame` and never `Desktop PipeWire`, no `no more input formats` | Steam's desktop capture waits for portal consent. Look for an `xdg-desktop-portal-gnome` "Share Screen" window (`niri msg windows`), often behind the game; choose the `steam` output, tick "Remember this selection", Share | PENDING.md item 9 |
| Black stream after `Switching video stream ... to GameOverlay_MovieStream_<pid>`, no `Capture method set to Game` after it | Steam's game capture stalled. After six client reports (about 30s) with no capture, stream-mode moves focus to an empty workspace on the streamed output (or a non-Steam window if there is none) and back to the game at the next report (`game capture has not started` in its journal). By hand: `niri msg action focus-workspace <empty idx>`, wait a couple of seconds, then `niri msg action focus-window --id <game>`. Straight back is too fast, and a Steam window as the other one gets recorded instead: either way Steam stays on a desktop capture that shows black | |
| After a reconnect the camera works but movement and buttons don't | Which `/dev/input/event*` the game's `winedevice.exe` holds vs the newest `Microsoft X-Box 360 pad N`; `touch` the new node. stream-mode does this when `virtualgamepadinfo.txt` changes (`re-announced Steam gamepads` in its journal) | [0014](adr/0014-reannounce-steam-virtual-gamepads.md) |
| One button misbehaves (A won't select), the rest work | A mouse button held on extest's device after a Desktop-layout swap. Check with an `EVIOCGKEY` read of the `extest fake device` node; release by focusing an empty workspace (Desktop layout), pressing R2 once, and focusing the game again | PENDING.md item 13 |
| Picture frozen but the stream is alive (steady bitrate) and the game renders on the host | Steam's game capture froze after a rebind. Focus an empty workspace, wait a few seconds, focus the game again. Keep hands off R2 and the trackpad meanwhile | PENDING.md item 14 |
| Black stream, no `GameOverlay_MovieStream` line at all, game renders on the host and Shift+Tab draws Steam's overlay over it | The game presents into a child window, which Steam's game capture does not take (FH6, DX12). `xwininfo -root -tree`: a full-size unnamed child under the game's window means this. Stream it in desktop mode instead: make sure `Desktop PipeWire` capture works (row above), and give the game a resolution rule if it draws a corner of the output | PENDING.md item 15 |
| Game not fullscreen on the client, window left at its splash size | `niri msg -j windows`: `is_floating: true` on the game. niri floats a game whose first window is a fixed-size splash; stream-mode now tiles and fullscreens it. By hand: `niri msg action move-window-to-tiling --id <id>` then `set-window-fullscreen` | |
| Game not fullscreen in a Steam Link VR (Quest) session | `journalctl --user -u steam-stream-mode \| grep 'no stream announced'` should follow Steam's `>>> Starting desktop stream`. `grep ' app ' ~/.steam-command-runner-shim.log` should say `launching without gamescope`; `no stream target` means the shim did not see `StreamForOpenVR=1` | [0025](adr/0025-steam-link-vr-stream-lifecycle.md) |
| Headset desktop view is skewed: rows shifted sideways, so the picture leans diagonally | `journalctl --user -u steam-stream-mode \| grep 'VR capture is'` should follow the capture. Compare `PipeWire stream format changed (size:` in `streaming_log.txt` with the size in `published target`: a target of another size while SteamVR shows a monitor is the fault | [0078](adr/0078-follow-the-output-steamvr-captures.md) |
| No audio at all on the client while the game plays at the desk | `grep -E 'Recording on device|Signal levels' ~/.steam/steam/logs/streaming_log.txt`: `Recording on device remote-play-binaural.monitor` or `Signal levels: ---` means Steam is not capturing the filtered output. `pactl list sink-inputs` should show the game on `remote-play-binaural`; `journalctl --user -u steam-stream-mode \| grep 'game stream'` shows the moves | [0015](adr/0015-positioned-sink-for-stream-audio.md) |
| Flat game small or 16:10 in a headset's virtual screen (Steam Frame, Quest) | `journalctl --user -u steam-stream-mode \| grep 'VR default'` shows the size a headset with nothing learned got; `niri msg outputs` shows what `steam` runs at. Change `custom.steamStreamMode.vrDefaultWidth`/`vrDefaultHeight` | [0067](adr/0067-steam-frame-vr-stream-size-restart-and-idle.md) |
| Headset stream goes black after a few minutes in a menu, or the desktop is locked afterwards | `journalctl --user -u steam-stream-mode \| grep -E 'idle (actions\|inhibitor)'`: `holding off idle actions` at the start, `released` at the end. `could not hold an idle inhibitor` means no session bus or no jeepney | [0067](adr/0067-steam-frame-vr-stream-size-restart-and-idle.md) |
| Game left unmanaged after `just switch` in a VR session | `journalctl --user -u steam-stream-mode \| grep -e 'resuming the VR stream' -e 'not resuming' -e 'not treating it as VR'`. `no streaming request` means `remote_connections.txt` had no line naming the headset; `not treating it as VR` means the log's scanned tail could not rule out a Remote Play session | [0067](adr/0067-steam-frame-vr-stream-size-restart-and-idle.md) |
| No mouse cursor in the headset (Steam Link VR) | `journalctl --user -u steam-stream-mode \| grep 'screencast cursor'`: no line means it was turned on. Check niri took it: `journalctl --user -b \| grep record_monitor` shows Steam asking for `Hidden`, which is expected. The pointer must be over the `steam` output | [0028](adr/0028-draw-cursor-into-vr-stream-capture.md) |
| A login box or launcher prompt never reaches the client | Steam streams the focused window. stream-mode takes focus back to the game only when focus falls to an older window; a window opened after the game keeps it. If it is hidden anyway, `niri msg action focus-window --id <dialog>` | |
| Stream goes black and the game mutes after Alt+Enter or a full screen change, or FH6 shrinks to 640x400 | FH6 opens an untitled, black, output-sized window with its own app id, and niri focuses it. FH6 then seems to leave full screen (inferred: its windowed size is 640x400). stream-mode takes focus back from an untitled window of the game when the game's window has a title (`lost focus; taking it back`). By hand: `niri msg action focus-window --id <titled window>`, then Alt+Enter in the game to return to full screen | PENDING.md item 15 |
| Voices or effects missing from a streamed game, music fine | `pactl list sink-inputs`: the game playing surround straight into `steam-streaming-playback` (channel map `aux0,aux1`) loses everything but the front pair. `journalctl --user -u steam-stream-mode \| grep audio` should show `audio for <client> through remote-play-…`; if it says `no … audio sink`, `/etc/steam-remote-play` is missing | [0015](adr/0015-positioned-sink-for-stream-audio.md) |
| No game audio on the client at all, `steam-streaming-playback` SUSPENDED | `pactl list sink-inputs`: `Remote Play … 7.1` (or `remote-play-stereo-out`) must play into `steam-streaming-playback`. In `easyeffects_sink` instead means EasyEffects moved it and the audio loops back through the sink; the outputs carry `node.dont-move` to stop that. By hand: `pactl move-sink-input <index> steam-streaming-playback` | [0015](adr/0015-positioned-sink-for-stream-audio.md) |
| Occasional crackle in a streamed game's audio | `journalctl --user -u steam-stream-mode \| grep -c 'moved .* game stream'`: dozens a minute means stream-mode and EasyEffects are moving the game back and forth, a break in the audio each time. `grep processAllOutputs ~/.config/easyeffects/db/easyeffectsrc` must say `false` (set on activation); EasyEffects reads it at start, so restart it after changing it | [0015](adr/0015-positioned-sink-for-stream-audio.md) |
| Choppy/stuttering audio to a VR headset (video smooth), Beat Saber and other VR games | The originally-cited `driver_vrlink.txt` `CAudioJitterBuffer` signature could not be reproduced from surviving logs — don't trust that citation. Instead run `pw-top -b` during the session for host-side xruns, and check `streaming_log.txt`'s per-minute `Audio source [System Pulse]: mixed=, adjustment=, drop_before=, drop_after=` counters: zero host xruns and `drop_before/after=0` with client-side starvation lines still appearing rules out the host entirely (network/Quest-side). Also check `powerprofilesctl get` mid-session (should be `performance` while `vrserver` runs, held by the `steamvr-power-profile` service — confirm with `powerprofilesctl list-holds`) and try `pw-metadata -n settings 0 clock.force-rate 48000` to rule out a graph rate switch reconfiguring the binaural filter-chain mid-session | [0016](adr/0016-performance-power-profile-during-vr.md) |
| A dialog never appears on the monitor (KDE Wallet prompt, so `gh` and other keyring users hang), no stream running | It opened on the `steam` output: `niri msg -j outputs` shows `steam` still enabled beside DP-2, and `niri msg -j windows` puts the window on a `steam` workspace. stream-mode leaves `steam` on while it is the only output and turns it off when another returns; if it has not, `niri msg action move-window-to-monitor --id <id> DP-2` | [0013](adr/0013-disarm-on-client-disconnect.md) |
| Client can't start a stream, host log shows nothing | No `connected`/`streaming request` line in `remote_connections.txt` means the client never reached Steam. Restart the client | |
| Game went through gamescope while streaming | Target withdrawn before launch? `journalctl --user -u steam-stream-mode \| grep -E 'published\|withdrew'` | [0013](adr/0013-disarm-on-client-disconnect.md) |
| Aspect stretched or wrong size | `cat ~/.local/state/stream-mode/clients.json`; `grep -E 'Maximum capture\|Client resolution\|output size' streaming_log.txt` | [0012](adr/0012-size-output-from-client-reports.md), [0069](adr/0069-headset-launches-before-its-stream.md) |
| Game launched from a headset opens on the desktop monitor | `journalctl --user -u steam-stream-mode \| grep -E 'connected;\|moved workspace\|in use on'`. The workspace should move at the connect line. `in use on` means a window was already on it | [0069](adr/0069-headset-launches-before-its-stream.md) |
| Stream is a white or grey window | [Focus and helper windows](#which-window-has-focus) | [0005](adr/0005-stream-mode-owns-stream-state.md) |
| Stream flips between game and desktop mode | [`GAMESCOPE_*` atoms on `:0`](#gamescope-atoms-on-the-host-display) | [0007](adr/0007-remote-play-game-mode.md) |
| Clicks land on the wrong monitor | [extest loaded and current](#is-the-current-extest-loaded) | [0006](adr/0006-extest-remote-play-input.md) |
| Game letterboxed on the client | Display filter armed? `cat ~/.local/state/stream-mode/target` | [0003](adr/0003-steam-display-filter.md) |
| Overview keeps opening | Hot corner on the virtual output: [niri config valid?](#is-niris-config-actually-loaded) | [0002](adr/0002-virtual-output-for-remote-play.md) |
| A niri config change had no effect | [niri config valid?](#is-niris-config-actually-loaded) | [0010](adr/0010-niri-config-kdl.md) |
| MangoHud on the host but not in the stream | `VK_LOADER_DEBUG=layer vulkaninfo --summary`: MangoHud must be inserted last | [0011](adr/0011-mangohud-first-vulkan-layer.md) |
| No hardware encoding | `grep 'Capture method' streaming_log.txt` should end `+ VAAPI H264` | [0008](adr/0008-steam-libva.md) |
| Game dies at launch with `bwrap: Unexpected capabilities` | bubblewrap patch or the umu wrapper missing | [0009](adr/0009-gamescope-capabilities-and-bubblewrap.md) |

## Checks

All of Steam's logs are in `~/.steam/steam/logs/`.

### Which mode is the stream in?

```sh
grep -E 'setting activity|Switching video stream|Capture method|foreground' \
  ~/.steam/steam/logs/streaming_log.txt | tail
```

- `k_EStreamActivityGame`, `GameOverlay_MovieStream_<pid>` and
  `Capture method set to Game Vulkan ...` mean **game mode**: the client
  captures the mouse and sends relative motion.
- `Desktop_MovieStream` and `Bringing streamed game to foreground - failed`
  mean **desktop mode**: absolute cursor, confined to the client's window.

Steam decides the mode when the stream starts. After fixing something, start a
new stream.

### Did the shim launch the game directly?

```sh
grep ' app ' ~/.steam-command-runner-shim.log | tail -5
```

Every launch writes one line here, whatever `shim_debug` says. Steam throws
away the game's stderr, so the journal never has it. A streamed launch reads
`... app 553850: streaming to steam, launching without gamescope, overlay X86_64 only (from ...)`.
`no stream target, launching through gamescope` means the target was absent
when the game started. No line at all means the shim never ran. Then check,
in order:

1. Launch Options are `/home/ali/.local/bin/gamescope -- %command%`. A bare
   `gamescope` can skip the shim silently.
2. Steam can see the target:
   `tr '\0' '\n' < /proc/$(pgrep -x steam)/environ | grep STREAM_TARGET`
   must show `STEAM_COMMAND_RUNNER_STREAM_TARGET`.
3. The target exists while streaming:
   `cat ~/.local/state/stream-mode/target.json`.

### Which process is Steam capturing?

```sh
grep -E 'GameOverlay_MovieStream|Changing record window' ~/.steam/steam/logs/streaming_log.txt | tail -3
grep -E 'adding PID|no longer tracking' ~/.steam/steam/logs/gameprocess_log.txt | tail
```

Take the pid from `GameOverlay_MovieStream_<pid>` and check it is alive
(`ls /proc/<pid>`). A dead pid means a short-lived helper (an anti-cheat, a
launcher) registered the window first, and Steam never re-binds. Identify it
with a process logger during launch. Short-lived processes are gone before you
can look.

`Changing record window: (nil)` means the game window is not on `:0` at all.
It is probably inside gamescope.

### Which window has focus?

```sh
niri msg windows            # look for "(focused)" and the game's app id
DISPLAY=:0 xprop -root _NET_ACTIVE_WINDOW
```

Steam records `:0`'s active window. If that is a small, untitled window with
the game's app id, a helper window has focus, often Wine's tray window. If
focus keeps moving back after you change it, steam-stream-mode is re-asserting
it: `systemctl --user stop steam-stream-mode` while you investigate. A
`just switch` starts it again.

### `GAMESCOPE_*` atoms on the host display

```sh
DISPLAY=:0 xprop -root | grep GAMESCOPE
```

Any output means Steam will act as if it runs inside gamescope. stream-mode
clears these at stream start. By hand:
`DISPLAY=:0 xprop -root -remove <ATOM>`.

### Is the current extest loaded?

```sh
nix-store -qR /run/current-system | grep extest
tr '\0' '\n' < /proc/$(pgrep -x steam)/environ | grep -o '[^:]*extest[^:]*'
```

The store paths must match. Since 2026-11 there are two, an i686 and an
x86_64 build ([0068](adr/0068-extest-for-64-bit-steam.md)). Being listed is
not the same as being loaded. Check that the client process mapped it:

```sh
grep -c libextest /proc/$(pgrep -f 'steamrt64/steam ' | head -1)/maps
grep -l 'extest fake device' /sys/class/input/*/name
```

A `0` means the loader skipped it in that process.
`journalctl --user | grep 'libextest.*wrong ELF class'` names which build was
skipped. One such line per process is normal, because each process skips the
build for the other ABI. Every process skipping it is the fault.

A non-zero count with no fake device has two causes. extest creates its
device lazily, on the first XTEST call, so either nothing has called it yet,
or the device is being rebuilt: the patched extest replaces it whenever the
bounding box of the outputs changes size, so it can be missing for a moment
after earlier calls. Look again a second later, and check which process makes
the XTEST calls while a client streams.

Steam reads `LD_PRELOAD` once, at start.
**After a switch, fully restart Steam** or it keeps the old build. On
2026-09-23 a whole evening of testing ran against a stale extest because of
this.

### What input is actually arriving?

```sh
nix shell nixpkgs#evtest --command evtest /dev/input/eventN > capture.log
```

Find `N` from `evtest`'s device list ("extest fake device"). Your user needs
the `input` group. extest rebuilds the device when outputs change, so re-check
the node after the virtual output appears.

Reading the capture:

- Absolute and relative events together: Steam sent positions, and extest
  derived motion from them. That is desktop mode.
- Relative events only: real relative motion from a game-mode stream.
- **Measure dwell time, not event count.** The kernel drops an absolute event
  that repeats the last value, so a position pinned at an edge produces no
  events at all. 66 events can hide 12 seconds of silence.
- **Analyse a copy, not a file still being written**, and say where a test
  window starts and ends. A capture that keeps growing makes "the log ends
  here" meaningless.

### Is niri's config actually loaded?

```sh
niri validate -c ~/.config/niri/config.kdl
```

If it fails, niri is running an older config and ignoring every change since.
See [0010](adr/0010-niri-config-kdl.md).

## Reaching the desktop with no screen

When DP-2 is off and you only have SSH, the virtual output can be shared over
VNC. Turn the output on if it is off, then:

```sh
export WAYLAND_DISPLAY=wayland-1 XDG_RUNTIME_DIR=/run/user/1000
nix shell nixpkgs#wayvnc --command wayvnc -o steam -r localhost
```

Tunnel `5900` over SSH and use TigerVNC. Traps:

- `-w` means websocket, not "no auth". A plain VNC client hangs on connect.
- `-a` (all outputs) crashes when no output is enabled.
- `NIRI_SOCKET` in an old shell can point at a niri that no longer exists. Find
  the live one with `pgrep -af 'niri --session'`.
- Size the output to the viewer's screen (`niri msg output steam custom-mode 1440x900@60`)
  rather than scaling in the client. TigerVNC 1.16 has no scaling option.
- The Super key only reaches niri from TigerVNC in fullscreen, and not
  reliably on macOS. `niri msg action ...` over SSH is the dependable way to
  move focus.

## Habits that saved time

- Change one thing per test, and restart Steam when the change is in its
  environment.
- A log line that appears once proves a code path is reachable, not that it
  runs. The single `XTestFakeRelativeMotionEvent` line in a desktop-mode
  session was a stray call, not evidence of relative motion.
- When a theory survives two tests but the symptom does not change, look one
  layer up. The camera fault was never in the input path. It was the stream
  mode.
