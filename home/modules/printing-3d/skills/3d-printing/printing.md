# Printing over Moonraker

The X-Max 4 runs Klipper with Moonraker on port 7125. Its hostname is
`qidi-max4.lan`, a DHCP reservation, so use the name, not an IP: the IP has
changed before. `scripts/printer.sh` picks the host in this order:

1. `QIDI_PRINTER_HOST`, if set.
2. `qidi-max4.lan`, if it resolves.
3. The `print_host` field of
   `~/.config/QIDIStudio/user/default/physical_printer/*.json`. It never reads
   the key or password fields. This IP can be stale.

## Before starting a print

Only when the user asked to print in this conversation.

1. `scripts/printer.sh status` and confirm the state is `standby`, `complete`
   or `cancelled`, not `printing`, `paused` or `error`.
2. An idle printer is not a ready one. Ask the user to confirm, and wait for
   the answer, that:
   - the bed is clear: the last part is off, nothing is left on the plate, and
     they are not partway through clearing it;
   - the right plate is fitted, matching the bed type sliced for;
   - the sliced material is loaded in the filament box slot the slice used
     (`QIDI_SLOT`, 0 = slot 1A), in the colour they want.
   Ask even when they just said to print. Ask again for every start attempt,
   including a retry after a cancel or failure: the bed may no longer be clear.
3. `scripts/printer.sh start FILE.gcode --bed-clear` uploads and starts in one
   call. Pass the flag only after step 2.

## After starting

- First layers decide the print. Within a few minutes of plastic touching the
  bed, fetch the webcam snapshot `http://qidi-max4.lan/webcam/?action=snapshot` and look
  for good adhesion, no lifted corners and no stringing. If the part shifts or
  strings (spider webbing), cancel and re-check the slice against a known-good
  project (slicing.md) before retrying.
- Check `status` once heating begins. It reports state, file, temperatures and
  progress. Do not poll in a loop; report and let the user ask.
- Say plainly what was checked ("heating, no plastic laid yet") and not more.
- `scripts/printer.sh cancel` stops a running job. Use it only when the user asks.

## Switching off when idle

`scripts/printer.sh off` turns the case light and the filament box, nozzle, bed
and chamber heaters off. It refuses unless the printer is idle (`standby`, `complete`, `cancelled`).
It leaves the motors alone.

The case light is not a plain switch. The firmware's `smart_output_pin caselight`
turns it on while the screen is awake or a print is running, and off when the
screen sleeps and the printer is in `standby`. A paused or just-cancelled job
keeps the screen awake, so the light stays on. `off` forces it off now; the
firmware can relight it the next time the screen wakes or a print starts.

## Failure

- State `shutdown` or `error` after a failed print: read the cause from the
  Moonraker `logs` root (`klippy.log`), then `POST /printer/firmware_restart`
  (the user can also restart it) and confirm `printer.sh status` reports
  `standby` before sending anything.
- A failed print is not proof the printer is faulty. Check the slice settings
  first; temperatures held and no MCU errors point at the slice.
- Connection refused or timeout: the printer is off or asleep. Say so; do not
  retry for long.
- HTTP 401 or 403: Moonraker wants a key. Stop and tell the user. Do not look up
  the key in the config.
- Upload succeeds but `print_started` is false: report it and the printer state.
