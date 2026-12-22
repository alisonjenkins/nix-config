# Contract: `aquaero-ctl` command line

**Spec**: [../spec.md](../spec.md) | **Data model**: [../data-model.md](../data-model.md)

All times ISO 8601 UTC. Human output goes to stdout, diagnostics to stderr. `--json` gives machine-readable output for every command that reports.

## Global options

| Option | Meaning |
|--------|---------|
| `--serial <serial>` | Pick the device. Required when more than one aquaero is present (FR-018). |
| `--hidraw <path>` | Use this node instead of discovery (diagnostics only). |
| `--lock-file <path>` | Where the lock and the last-operation time are kept (default `/run/aquaero-ctl.lock`). |
| `--json` | Machine-readable output. |
| `-v` / `-vv` | More logging on stderr. |

## Commands

### `dump --out <path> [--label <text>]` (read-only)

Reads report 0x0B and writes a snapshot (`.bin` and `.json`). Prints the path, serial (redacted with `--redact-serial`), firmware, length and hash. Changes nothing on the device.

### `diff <a> <b>` (no device access)

Compares two snapshots. Prints each differing run: offset, before, after. Takes `--baseline <c>` (a third snapshot of the untouched device) to mark volatile positions.

### `show [--snapshot <path>]`

Decodes the in-scope settings (needs a profile for the firmware; says so and exits 3 if there is none).

### `plan --desired <file.json>` (read-only)

Dry run (FR-009). Prints each setting that would change with old and new values and the byte positions touched. Writes nothing and saves no backup.

### `apply --desired <file.json> [--check]`

1. Read the device and refuse if no profile matches the firmware (exit 3).
2. Validate the desired state before any access that writes (exit 2 on invalid values).
3. Compute the plan. If nothing changes, report that and exit 0 without writing (SC-004).
4. With `--check`, print the plan as drift and exit 0 (or 10 if there is drift and `--fail-on-drift` was given). Write nothing.
5. Otherwise save a backup, write, read back, and compare. Report success or the mismatch.

Takes the advisory lock for the whole sequence. Waits at least 200 ms between control operations.

### `restore <snapshot> [--yes]`

Writes the snapshot back and verifies by reading back. Refuses a snapshot for a different serial or an unsupported firmware. Without `--yes` on a terminal it asks first.

### `status [--watch] [--timeout <seconds>]` (read-only, no lock)

Prints the live readings from the status report the aquaero sends by itself about once a second: serial, firmware, each connected temperature sensor in °C, and each fan's rpm, voltage, current and power. It also says whether 12 V reaches the fans, inferred from any fan voltage above 1.00 V; this is a heuristic, not a reading of the supply itself. With `--json`, one object per reading: `serial`, `firmware`, `supply` (`present` or `not_detected`), `sensors_c`, `virtual_sensors_c`, `calculated_sensors_c` (`null` for a sensor not connected) and `fans` (`fan`, `rpm`, `volts`, `milliamps`, `watts`).

It opens the node read-only and sends no report, so it takes no lock and runs while `apply` holds it. It tries the interface whose report descriptor uses the vendor usage page first, then the others; a node that sends nothing within `--timeout` (default 3) is skipped. `--watch` prints every reading until interrupted, and exits 1 when the device goes away.

### `list-backups`

Lists the automatic backups for the device, newest first.

## Exit codes

| Code | Meaning |
|------|---------|
| 0 | Success, including "already as desired" and, for `apply` only, "device absent" (which prints a warning to stderr) |
| 1 | Unexpected error (message names the operation and inputs) |
| 2 | Invalid desired state or arguments |
| 3 | No profile for this firmware, or the device is not an aquaero the tool understands |
| 4 | More than one device and no `--serial` |
| 5 | Permission denied (message says which access is missing) |
| 6 | Write rejected or read-back mismatch (message shows both values and the restore command) |
| 7 | Another instance holds the lock |
| 10 | Drift found, only with `apply --check --fail-on-drift` |

For `apply`, "device absent" maps to 0 so a missing device never fails a system switch (FR-015); the warning is the only trace and the module surfaces it in the journal. For every other command (`dump`, `plan`, `restore`, `status`, `show` on a live device) an absent device is exit 1 with "no aquaero is connected", because a command a person runs by hand that silently produces nothing would mislead.

## Output guarantees

- Every `apply` prints, in order: the firmware and profile used, the backup path, the writes made, and the read-back result (SC-003).
- Errors name the failing operation and its inputs: device path, report id, byte offset (FR-017).
- No command writes without a saved backup. `dump`, `diff`, `show`, `plan`, `status`, `list-backups` and `apply --check` never write to the device.
