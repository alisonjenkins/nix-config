# aquaero-ctl

Read, compare and set the stored configuration of an Aquacomputer aquaero fan
controller from Linux. It reads (`dump`, `diff`, `show`, `plan`,
`list-backups`) and sets a fan curve (`apply`, `restore`); see
`specs/011-aquaero-linux-config/`. `aquaero-tui` does the same from a terminal
interface, and `aquaero-gui` from a window.

It talks to the device through its `hidraw` node, from user space, and works
beside the kernel's `aquacomputer_d5next` driver without unloading it.

## Commands

```
aquaero-ctl dump --out DIR [--label TEXT] [--redact-serial]
aquaero-ctl diff A.bin B.bin [--baseline C.bin]
aquaero-ctl show [--snapshot SNAP.bin]
aquaero-ctl plan --desired FILE [--snapshot SNAP.bin]
aquaero-ctl apply --desired FILE [--check] [--fail-on-drift] [--backup-dir DIR]
aquaero-ctl restore SNAP.bin [--yes] [--backup-dir DIR]
aquaero-ctl list-backups [--backup-dir DIR]
```

- `dump` saves the device's configuration as `DIR/<UTC time>-<label>.bin` (the
  raw 2707 bytes) and a `.json` beside it (serial, firmware, time, SHA-256).
  It only reads from the device, and it never overwrites an existing snapshot.
- `diff` lists the bytes that differ between two snapshots, as hex runs. Give
  `--baseline C.bin`, a second snapshot of the same untouched state as `A`, and
  positions that changed on their own (counters, timestamps) are marked
  `(volatile)`, so they are not mistaken for settings.
- `show` decodes the settings this tool manages (every fan and curve controller)
  from the device, or offline from `--snapshot`. It needs a profile for the
  configuration's data version, and exits 3 naming the known versions if there
  is none.
- `plan` is a dry run: it reads the device (or `--snapshot`) and prints one line
  per change, `name: old -> new (bytes 0x024c..0x024e)`, then
  `N changes; every other byte is unchanged` or
  `already as desired; nothing to write`. It never writes and never saves a
  backup. `--json` gives `changes` (`name`, `old`, `new`, `positions` as
  `[start, end]` pairs), `already_applied` and `untouched_equal`.
- `apply` reads the desired-state JSON first (exit 2 if it is invalid), then
  plans against the device and, unless it is a check, backs up the current
  configuration, writes the new one, tells the device to keep it and reads it
  back. It prints, in order: `profile:` (data version and the firmware the
  layout was verified on), then either `already as desired; nothing written`,
  or the `drift:` lines (check mode), or `backup:` with the path of the `.bin`,
  one `wrote:` line per change, `saved:` and `read-back:`.
  - Check mode is `--check` or `"mode": "check"` in the file. It writes nothing
    and saves no backup. `--fail-on-drift` makes it exit 10 when the device
    differs.
  - With no aquaero connected, `apply` prints a warning on stderr and exits 0,
    so a missing device never fails a system switch. Every other command exits
    1 in that case.
  - The file's `device_serial` picks the device when `--serial` is not given.
  - It takes the device lock for the whole sequence.
- `restore` writes a snapshot back and reads it back to verify. It needs a
  profile for the snapshot's own data version (exit 3 otherwise), and refuses a
  snapshot from another device (exit 2) or another data version than the
  device's (exit 3). On a terminal it asks `restore <path> to the device?
  [y/N]` and aborts with exit 1 unless the answer is `y`; without a terminal it
  refuses with exit 2 unless `--yes` is given. It saves a backup of the
  configuration it replaces and prints its path.
- `list-backups` lists the `.json` sidecars in the backup directory, newest
  first: time taken, label, serial, data version and the `.bin` path. `--serial`
  filters; `--json` prints an array. It does not touch the device. An empty or
  missing directory prints `no backups`.

### Backup directory

`apply` and `restore` save the previous configuration, and `list-backups`
reads them, from `--backup-dir` or else:

1. `$STATE_DIRECTORY/backups` (set by systemd for a unit with `StateDirectory=`)
2. `$XDG_STATE_HOME/aquaero-ctl/backups`
3. `$HOME/.local/state/aquaero-ctl/backups`

A missing directory is created when the first backup is written. Backup names
start with the UTC time (`20261013T095012Z-pre-apply.bin`), so they sort in
time order. If a write fails after the device was touched, the error says where
the backup is and the `restore` command that puts it back.

Global options: `--json` for machine-readable output, `-v`/`-vv` for logging,
`--serial` to pick a device when more than one is connected, `--hidraw PATH` to
skip the search, `--lock-file PATH` (default `$XDG_RUNTIME_DIR/aquaero-ctl.lock`
when the session has a runtime directory, else `/run/aquaero-ctl.lock`).

## Terminal interface

`aquaero-tui` shows the same configuration in the terminal and edits any fan's
curve:

```
aquaero-tui [--serial SERIAL | --hidraw PATH] [--lock-file PATH] [--backup-dir DIR]
```

With more than one aquaero connected and no `--serial`, it first lists them to
pick from. The screen shows each fan's mode, minimum and maximum power, hold
minimum power and controller, and the curve that drives the selected fan. A
panel for live temperatures and fan speeds is a placeholder: those reports are
not decoded yet.

| Key | Does |
|---|---|
| `↑`/`↓` or `k`/`j` | move between fans, or between rows in the editor |
| `Enter` or `e` | edit the selected fan |
| `←`/`→`, `h`/`l`, `Tab` | pick the temperature or percent column |
| `+`/`-` | change the value by 0.5 °C or 1 % |
| `]`/`[` (`PgUp`/`PgDn`) | change it ten times as much |
| `c` | move the fan to the next curve controller |
| `m` | switch between PWM signal and fan power (PWM-capable fans only) |
| `p` | review what would be written |
| `y` | write it, on the review screen only |
| `Esc` | go back without writing |
| `r` | read the device again |
| `q` or `Ctrl-c` | quit |

The editor opens on the first fan that already follows a curve, else fan 1.
The profile lets only fan 4 send a PWM signal, the only fan seen in PWM mode
(not checked against a vendor document); `m` on another fan says so and keeps
it power controlled. When the chosen curve controller already drives
another fan, the editor and the review screen name that fan: the write replaces
that controller's curve with the draft's points, so the other fan's speed
changes too.

Writes to fans 1-3 and to curve controllers 2-4 are planned from the decoded
layout and tested on the fake device only; the hardware writes so far were to
fan 4 and curve controller 1.

The write is the same path `aquaero-ctl` takes: a backup first, then the
write, save and read-back. Just before it writes, the TUI plans again; if the
device changed since the review, it shows the new plan and writes nothing.
It also refuses a plan that would change bytes outside the changes it lists,
since the review would not show them.
Backup names have one-second precision, so a second write in the same second
is refused (nothing is written) and can be retried.

For development, build with the `fake` feature to run against an in-memory
device holding a dump; its backups go under the temp directory:

```
cargo run -p aquaero-tui --features fake -- --fake crates/aquaero/tests/fixtures/after-reflash.bin
```

The Nix package builds the TUI and the GUI without that feature.

## Graphical interface

`aquaero-gui` opens a window with the same screens as the TUI and takes the
same options:

```
aquaero-gui [--serial SERIAL | --hidraw PATH] [--lock-file PATH] [--backup-dir DIR]
```

With more than one aquaero connected and no `--serial`, it shows a button for
each. The first screen lists the fans and plots the curve that drives the
selected one. "Edit the fan N curve" opens the editor for the selected fan: drag a point on the
plot, or type a temperature or power into the table below it. Values snap to
the 0.5 °C and 1 % steps the device stores. "Next controller" and "Switch PWM / power"
match the TUI's `c` and `m`. "Review the change" shows each
change as its old and new value, and "Write these changes" writes them.

The write is the TUI's: both use the lib's editing session
(`aquaero::editor`), so it backs up first, plans again just before writing,
and refuses a plan that would change bytes the review does not list.

It runs on Wayland or X11 through OpenGL. The Nix package wraps the binary
with the windowing and GL libraries, which are loaded at run time, and the
dev shell (`nix develop ./scripts/aquaero-ctl`) puts the same libraries on
`LD_LIBRARY_PATH` for `cargo run`. For development the `fake` feature works as
in the TUI:

```
cargo run -p aquaero-gui --features fake -- --fake crates/aquaero/tests/fixtures/after-reflash.bin
```

## Access to the device

The `hidraw` node is root-owned by default. Either run with `sudo`, or give
your login session access with a udev rule:

```
# /etc/udev/rules.d/70-aquaero.rules
SUBSYSTEM=="hidraw", ATTRS{idVendor}=="0c70", ATTRS{idProduct}=="f001", TAG+="uaccess"
```

The lock file defaults to your user runtime directory, so no root is needed.
Runs as root and as a user use different lock files unless you pass the same
`--lock-file` to both.

A running Windows VM with the aquaero passed through takes the device away
from Linux; shut it down first.

## Exit codes

| Code | Meaning |
|------|---------|
| 0 | success, including "already as desired" and, for `apply` only, no device connected (a warning on stderr) |
| 1 | an error; the message names the operation and the path. Also: `restore` declined at the prompt |
| 2 | bad command line, invalid or unreadable desired state or curve, `restore` without `--yes` and without a terminal, or a snapshot from another device |
| 3 | no profile for this configuration's data version, or the snapshot's differs from the device's |
| 4 | more than one aquaero, or the serial given matches none |
| 5 | no hidraw node could be opened for lack of permission |
| 6 | the write was rejected, the save failed, or the read-back failed or differs; the message names the backup and the restore command |
| 7 | another aquaero-ctl holds the lock |
| 10 | drift found, only with `apply --check --fail-on-drift` |

## Committing a snapshot

A snapshot's `.json` holds the device's serial number (it is the USB serial;
the 2707 bytes in the `.bin` do not contain it, observed). Use `--redact-serial`
to clear it in the metadata before committing a snapshot. The fixtures under
`crates/aquaero/tests/fixtures/` are committed as bare `.bin` files for that
reason.

## Development

The directory is a Cargo workspace:

- `crates/aquaero` is the library: device access, snapshots, profiles, curves,
  plans and the write path, and the editing session both interfaces share
  (`editor`). It has no command-line dependencies. Its `fake`
  feature adds an in-memory device and clock for tests.
- `crates/aquaero-ctl` is the command line on top of it.
- `crates/aquaero-tui` is the terminal interface on top of it. Its state and
  key handling are tested against the fake device; drawing is not.
- `crates/aquaero-gui` is the window (egui). Its state is tested against the
  fake device, and the window itself is clicked through headless with
  egui_kittest.

```
nix develop ./scripts/aquaero-ctl   # cargo, clippy, rustfmt
cargo test --workspace
nix build .#aquaero-ctl             # also runs cargo fmt --check and clippy -D warnings
```
