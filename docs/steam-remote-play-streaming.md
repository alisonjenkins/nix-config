# Steam Remote Play at the client's resolution

How the host streams to a Steam Deck (or a TV, or a phone) at *that client's*
resolution, while a 5120x1440 ultrawide stays connected and usable.

This document is the map. Each component's own comments carry the detail; what
is written down here is the part no single file can tell you — how the
pieces fit together, and which of the couplings between them are load-bearing.

Why each piece is the way it is, with the evidence, is in the decision records
under [`adr/`](adr/README.md). When something is wrong, start with
[`remote-play-troubleshooting.md`](remote-play-troubleshooting.md).

## The problem

Two independent faults, which look like one symptom.

**Remote Play captures a whole output.** Its portal picker has no "Window" tab —
other clients' pickers on the same portal do — so no window-scoped source can
reach it. Stream an ultrawide to a 16:10 Deck and the game is letterboxed into a
fraction of the client's frame.

**Steam sizes the encoder from its own idea of the desktop, not from the
PipeWire stream the portal handed it.** So merely giving it a correctly-sized
output to capture is not enough: the capture is right, and Steam still encodes
at the wrong geometry. That idea of the desktop comes from **SDL3**, not from X
— `steamui.so` calls `SDL_GetDisplays(NULL)`, walks the NULL-terminated array
calling `SDL_GetDisplayBounds` on each, and unions them. With two outputs
present, the union is the ultrawide.

Fixing one without the other changes nothing visible, which is why this took
several wrong turns. See `PENDING.md` for the full archaeology.

## The pieces

| Component | Lives in | Does |
|---|---|---|
| niri virtual-output fork | `niri-virtual` flake input (`alisonjenkins/niri`) | Gives the compositor an output that has no monitor behind it |
| Output declaration | `home/programs/linux-only/niri/module.nix` | Declares the `steam` output in niri's config, disabled |
| Watcher | `home/programs/linux-only/steam-stream-mode/` | Reacts to stream and compositor events; owns all state |
| SDL filter | `pkgs/steam-display-filter/` | Makes Steam see one display, sized to the stream |
| Host wiring | `flake-modules/hosts/ali-desktop/default.nix` | `LD_PRELOAD` and the target paths into Steam's environment |
| Input shim | `patches/extest-remote-play-relative-motion.patch` | Turns Steam's XTEST input into a uinput device mapped onto the streamed output ([ADR 0006](adr/0006-extest-remote-play-input.md)) |
| Launch shim | steam-command-runner, installed as `~/.local/bin/gamescope` | Launches streamed games without gamescope, so Steam can stream them in game mode ([ADR 0007](adr/0007-remote-play-game-mode.md)) |

### 1. niri virtual-output patch

A rebase of `QaidVoid/niri` `feat/virtual` onto upstream niri `1f03391e`, plus
local fixes.
Adds a `virtual` output kind that can be declared in the config file like any
other output, so it takes part in normal `output` handling — enable, disable,
`mode`, workspace assignment — rather than being a special object created over
IPC.

Local fixes on top, all worth keeping if this is ever upstreamed:

- **A real physical size.** Upstream reports `0mm x 0mm` for virtual outputs.
  Steam *discards* such outputs entirely, so the streamed output was never even
  a candidate. The patch derives millimetres from the mode at ~96dpi.
- **No crash on output reconnect**, which the original hit whenever DP-2 came
  back.
- **A fresh output each time `steam` is turned off**, and only the current mode
  advertised. Reusing one output made GTK 3 apps, and Qt apps using the gtk3
  platform theme, corrupt their heap on every toggle. See
  [ADR 0018](adr/0018-fresh-output-per-virtual-output-disable.md).
- **Virtual outputs are visible from the desk.** The overview reserves a band at
  DP-2's right edge listing every enabled virtual output's workspaces
  ([ADR 0020](adr/0020-virtual-output-overview-band.md)), and `Mod+Ctrl+V`
  (`niri msg view-output steam`) shows `steam` letterboxed on DP-2 with input
  going to it; `Mod+Ctrl+Shift+V` returns. See
  [ADR 0019](adr/0019-virtual-output-projection.md).

Gated behind `modules.desktop.niriVirtualOutputs`, **off by default**. When off,
the stock upstream niri is used and none of this is built.

ali-desktop builds niri straight from the fork: the `niri-virtual` flake input
points at `alisonjenkins/niri` `rebase-feat-virtual`. Fixes belong there as
commits — so they keep their rationale and their tests — and
`nix flake update niri-virtual` picks them up. To follow upstream niri, rebase
the fork onto upstream main; it is kept as a linear series so it can go
upstream as a PR.

Until 2026-09-29 the fork was shipped as a patch generated against the upstream
niri rev the flake pinned. The patch had to be regenerated after every fork
change and after every niri bump; once it had been cut from a base 49 commits
older than the pinned niri, old hunks applied with fuzz until new ones didn't,
and the build broke at patch time. Building from the fork removes that step.

### 2. Output declaration

`niri/module.nix` renders a `virtual-output` block per entry in
`custom.niri.virtualOutputs`:

```nix
custom.niri.virtualOutputs.steam = {
  width = 1280;
  height = 800;
  refresh = 90;   # the OLED Deck's panel; caps the client's rate
};
```

The watcher's defaults are read straight back out of this
(`home/machines/ali-desktop/default.nix`), so the declared output and the size
used for an unknown client cannot drift apart.

The output is declared **once, at config load, and left disabled**. It is not
created on demand.

> This is the second design. The first created and destroyed the output over
> IPC per stream, which raced with niri's own output handling and produced
> outputs that held their name but were unusable. Toggling a declared output is
> the same operation niri already performs when a monitor is plugged in, and it
> inherited that path's correctness for free.

### 3. The watcher — `stream-mode`

A single Python program, event-driven, no polling. It is the only component
holding state, and it is the only one that decides anything.

**Inputs** — two tailed logs and one event stream:

| Source | Watched for |
|---|---|
| `streaming_log.txt` | `Streaming started to <client>` and `PipeWire: Deinitializing streaming` (session start and end), `Maximum capture: WxH FPS` (a Steam Frame logs `Client resolution: WxH, maximum capture: WxH -nan FPS` instead), `CLIENT: Video size: …, output size: WxH`, `Adding window … for process … and gameID …`. Not `>>> Starting/Stopped desktop stream`: those mark Steam swapping between desktop and game capture, several times a session |
| `connections_log.txt` | `Client N (name) connected via direct connection`, `Received streaming request N with device ID N` |
| `niri --json event-stream` | `WindowOpenedOrChanged`, `WindowLayoutsChanged`, `WorkspacesChanged`, `WindowClosed` |

The two client-identifying patterns exist because clients do not announce
themselves the same way. The Deck uses direct connection; an Android TV client
arrives as a streaming request with a device ID.

**Outputs** — `niri msg` actions, and one file.

**The sequence, on connect:**

1. Look up the client's learned size in
   `$XDG_STATE_HOME/stream-mode/clients.json`. Unknown client → the
   configured default (1280x800, the Deck's panel).
2. `set_output_mode` on the declared `steam` output, then `set_output_enabled`.
3. `publish_target` writes `WIDTHxHEIGHT` to the target file. **This is what
   arms the SDL filter** — until the file exists, the filter does nothing.
4. `borrow_game_workspace` moves the whole `game` workspace onto the streamed
   output with `move-workspace-to-monitor --reference`. Games are pinned to
   that workspace by a niri window rule, so moving the workspace moves every
   game, present and future, without per-window handling.
5. As windows appear, `fill_streamed_output` fullscreens the game with
   `set-window-fullscreen`, and `refocus_streamed_window` focuses it.
   Both idempotent, both capped (`WIDEN_LIMIT`, `REFOCUS_LIMIT`) so a window
   that genuinely cannot be corrected does not loop forever. Floating windows
   and anything under 320x240 are skipped, so a helper window such as Wine's
   tray window is never mistaken for the game.
6. `learn` records the client's real size from `CLIENT: Video size: …, output
   size: WxH` for next time.

**On teardown — the order matters:**

1. `set_output_enabled false`
2. *then* `withdraw_target`
3. `return_game_workspace`

Turning the output off **before** withdrawing the target is load-bearing. The
reverse order leaves the output present with the filter inert; Steam recomputes
in that window, caches the union of both monitors (6400x1440), and sizes the
*next* stream to it. This is the single most easily reintroduced bug in the
system.

### 4. The SDL filter

An `LD_PRELOAD` shim, ~370 lines of C, hooking exactly two symbols:
`SDL_GetDisplays` and `SDL_GetDisplayBounds`. It presents one display, sized to
the published stream target, placed at the origin.

Three properties that are not obvious:

- **It terminates the array, not just the count.** Steam calls
  `SDL_GetDisplays(NULL)` — the count argument is genuinely unused (`push 0`
  immediately before the call). Anything that only shortens the count has no
  effect on the routine that decides the geometry.
- **It is scoped to the Steam client** by `/proc/self/exe` basename (`steam`,
  `steamwebhelper`). Games, Proton and gamescope launched from Steam inherit the
  `LD_PRELOAD` but the filter is inert in them.
- **It is inert unless armed.** No `STEAM_STREAM_SIZE` and no readable
  `STEAM_STREAM_TARGET` file means every hook falls straight through to the
  real SDL.

**Nothing in it is compositor-specific.** `STEAM_STREAM_SIZE=1280x800` before
starting Steam is enough on its own, on any Wayland compositor or none. The
watcher is the niri-specific half; the filter is reusable as-is.

The multiarch layout in `pkgs/default.nix` matters: Steam runs both 32- and
64-bit processes, and a single-ABI `LD_PRELOAD` makes every process of the
other ABI print `wrong ELF class` before ignoring it. The path uses `$LIB` so
the loader picks the right one per process.

### 5. Host wiring

`flake-modules/hosts/ali-desktop/default.nix` sets, in Steam's environment:

- `LD_PRELOAD` — the multiarch filter (and `extest`, repeated because the Steam
  module's own `LD_PRELOAD` would otherwise be overwritten)
- `STEAM_STREAM_TARGET` — the size file the watcher publishes and the filter reads
- `STEAM_COMMAND_RUNNER_STREAM_TARGET` — the JSON target the launch shim reads.
  Without it the shim looks in `/run/user`, which Steam's container cannot see,
  and never notices a stream ([ADR 0004](adr/0004-stream-target-files.md))
- `EXTEST_TARGET_OUTPUT` — the streamed output's name, taken from its
  declaration

## Game mode

The client only captures the mouse, and sends relative motion for camera look,
when Steam streams in **game mode**. In desktop mode it sends absolute
positions confined to its own window, and camera look stops at the edge.

Steam enters game mode only when it can find, foreground and capture the game
window on its own X display. Four things used to prevent that: gamescope
hiding the window on a nested display, stale `GAMESCOPE_*` atoms on `:0`, an
anti-cheat helper claiming the window through the other-architecture overlay,
and Wine's tray window being fullscreened as the game. The launch shim handles
the first and third, the watcher the second and fourth. The full account,
including every approach that failed, is
[ADR 0007](adr/0007-remote-play-game-mode.md).

## How the couplings actually work

```text
        Steam logs ─────────────┐
                                ▼
  niri event-stream ───────► stream-mode ──► niri msg  (output mode/enable,
                                │             workspace move, column width,
                                │             focus)
                                │
                                └──► target file ──► SDL filter ──► Steam's
                                     (WIDTHxHEIGHT)   (in Steam)     desktop
                                                                     geometry
```

The target file is the entire interface between the two halves. The watcher
never talks to the filter and the filter never talks to niri; a file containing
nine bytes is the whole contract. That is deliberate — it is what lets the
filter be useful without the watcher, and lets the watcher be replaced by
anything that can write a file.

## What each side may assume

| | May assume |
|---|---|
| Filter | Only that the target file, if present and readable, holds `WIDTHxHEIGHT`. Nothing about niri, workspaces, or who wrote it. |
| Watcher | Only that Steam writes its logs and that niri answers IPC. Nothing about whether the filter is loaded — a Steam without it still streams, just at the wrong geometry. |

Each degrades independently, which is why diagnosing this is tractable at all:
a wrong capture size implicates the filter, a wrong window placement implicates
the watcher, and the two symptoms do not overlap.

## How niri hands workspaces between outputs

Observed on ali-desktop with niri 26.04 (02fdd8e), 2026-09-28, by turning DP-2
off and on with `steam` enabled and a window parked on a `steam` workspace. Every
rule below decides where a window ends up when the monitor or `steam` comes and
goes, so check them against this again after a niri upgrade.

| Event | What niri does |
|---|---|
| The monitor goes off while `steam` is enabled | Every DP-2 workspace, named ones and their windows included, moves onto `steam` after `steam`'s own. |
| The monitor comes back | niri returns only the workspaces that **came from** DP-2, in their old order. Workspaces **created on** `steam` stay on `steam` with their windows. DP-2 gets a fresh empty workspace at the end. |
| `steam` is turned off while DP-2 is active | Its non-empty workspaces move to DP-2 with their windows, keeping their ids, placed before DP-2's trailing empty workspace. Its empty workspaces are dropped. |
| A new window opens while `steam` is the only output | It lands on a `steam` workspace (the KDE Wallet prompt did, on workspace 70). |

What that means for `stream-mode`:

- **An enabled idle `steam` output strands windows.** A window that opens while
  the monitor is off lands on a `steam` workspace, and the monitor coming back
  does not bring it along. On 2026-09-28 that hid a KDE Wallet unlock prompt,
  and every `gh` call hung on the locked wallet behind it.
- **Turning `steam` off is how windows come home.** Nothing needs moving by
  hand: turning the output off hands its windows to DP-2. So stream-mode turns
  `steam` off as soon as another output is back
  (`Session.release_left_on_alone`, [ADR 0013](adr/0013-disarm-on-client-disconnect.md)).
- **Never turn off the last output.** With the monitor off, turning `steam`
  off leaves niri with no outputs at all. The workspaces then have nowhere to
  go, and a restarted Steam cannot open its login window. That is why `steam` is
  left on alone in the first place.

To repeat the check: `stream-mode on`, then
`niri msg action move-window-to-monitor --id <id> steam` for a harmless window.
Turn the monitor off and on, then run `stream-mode off`. Compare
`niri msg -j workspaces` and `niri msg -j windows` after each step. Use the
newest `/run/user/$UID/niri*.sock` as `NIRI_SOCKET`; a stale one from an
earlier niri fails to connect.

## Covering the output

`set_window_fullscreen(window_id, True)` — genuine fullscreen, not a maximised
column. This matters because **a column is laid out inside the working area**,
so anything reserving an exclusive zone on the streamed output takes its space.
The desktop bar (noctalia here) renders on every output by default and reserved
34px on the virtual one, so a client asking for 1280x800 received 1280x766 of
game with a status bar above it. Fullscreen ignores struts, gaps and borders,
and needs no cooperation from whatever else runs on the desktop.

Getting there took two false starts, both worth not repeating:

- **A maximised column** (`set-column-width "100%"`) was chosen because it is
  idempotent and needs no state. It gets the width right and can never get the
  height right against an exclusive zone.
- **`fullscreen-window`** is upstream niri's only option and is a *toggle*,
  with no fullscreen state exposed to read first (niri-wm/niri#2836, #338).
  Inferring the state from geometry once turned an already-fullscreen game back
  into a windowed one.

The niri fork therefore adds `set-window-fullscreen`,
which says what the state should be. The layout layer already took a bool
(`Layout::set_fullscreen`); only the IPC surface was missing. Being idempotent,
it can be sent on every event reporting the wrong size without tracking what
was already done — the property the column-width workaround was picked for in
the first place, now with correct geometry.

The window is taken **back out** of fullscreen when the game workspace returns
to its own monitor, so a game outliving the stream does not keep it. The niri
window rule deliberately does not force fullscreen on games, because that
overrode gamescope's own borderless sizing; the stream borrows that state and
gives it back.

`warn_if_short_of_output` remains as the guard: it logs once per window when a
window still does not exactly equal the output.

### Telling a shortfall's causes apart

Worth knowing, because it cost a wrong theory: a window short of the output
looks the same whatever the cause. **Read the horizontal loss.** Gaps and
borders are symmetric, so they cost width as well as height; a layer-shell
exclusive zone costs height only. The streamed window lost 0 horizontally and
34 vertically, which ruled out gaps and borders before any code changed — and
pointed at the bar rather than at the window's sizing mode.

## What gets touched

Only the staged game, and — while a game is staged — anything else that arrives
on the streamed output, because a game with a splash screen replaces its window
after staging has happened and the replacement matches nothing by name.

Acting on whatever sat on the output regardless once resized a terminal that
drifted there ninety seconds *after* the game exited. A staged game's pid is
cleared on exit, and that is what separates the two cases. The distinction
matters more now than it did: the same mistake that produced an oddly wide
terminal would now produce a fullscreen one.

## Testing without fooling yourself

The traps here are unusually good at producing false passes. In short:

- **Two outputs must be present.** With DP-2 detached there is nothing to filter
  and every probe trivially passes. Use a synthetic second output, and remove it
  afterwards — a stray virtual output left behind once became the focused output
  and read as a hung machine.
- **Verify through the path Steam uses.** `steamui.so` has
  `DT_NEEDED libSDL3.so.0`, so its calls go through the PLT and `LD_PRELOAD`
  interposes them. A probe that `dlopen`s SDL and resolves with a handle-scoped
  `dlsym` bypasses the preload and reports "unfiltered" however well the filter
  works. `pkgs/steam-display-filter/sdl_probe.c` does it correctly.
- **Force a recompute in seconds** rather than reconnecting a Deck:
  `niri msg create-virtual-output --name trigger --width 1920 --height 1080
  --refresh-rate 60`, then remove it. Each create/remove makes Steam re-emit
  `Desktop state changed`.
- The watcher's own behaviour is covered by `tests/test_stream_mode.py`
  (145 tests), which runs against a temporary state directory:
  `python3 -m unittest home/programs/linux-only/steam-stream-mode/tests/test_stream_mode.py`.
- Read the stream mode from `streaming_log.txt`, never from the picture. See
  [`remote-play-troubleshooting.md`](remote-play-troubleshooting.md).

`PENDING.md` carries the longer list, including the diagnostics that once cost
more than the fault they were diagnosing.
