# Contract: `hardware.aquaeroCtl` NixOS module

**Spec**: [../spec.md](../spec.md) | **CLI**: [cli.md](cli.md)

File: `modules/hardware-aquaero-ctl.nix`, exported as `flake.nixosModules.hardware-aquaero-ctl`. Enabled per host; machine-specific values live in the host configuration, not here.

## Options

| Option | Type | Default | Meaning |
|--------|------|---------|---------|
| `enable` | bool | `false` | Turn the module on |
| `package` | package | `pkgs.aquaero-ctl` | The tool |
| `mode` | `"apply"` or `"check"` | `"apply"` | `apply` writes when the device differs; `check` only reports drift and never writes |
| `serial` | string or null | `null` | Which device; null means the only aquaero present |
| `fans.<n>` | fans `"1"` to `"4"` | none | One entry per fan to put on a curve |
| `fans.<n>.sensor` | integer 1 to 64 | none | Controlling temperature sensor |
| `fans.<n>.controller` | integer 1 to 4 or null | `null` | Curve controller the fan follows; null keeps the one it follows, else the lowest free one |
| `fans.<n>.mode` | `"pwm"`, `"power"` or null | `null` | How the fan is driven; null leaves it as it is. Only fan 4 can send PWM |
| `fans.<n>.minPercent` | integer 0 to 100 | none | Speed floor |
| `fans.<n>.points` | list of `{ temp, percent }` | none | Curve points, °C and percent |
| `backupDir` | path | `/var/lib/aquaero-ctl/backups` | Where automatic backups go |

Example of intent for `ali-desktop` (radiators on fan 4, coolant on Sensor 1):

```nix
hardware.aquaeroCtl = {
  enable = true;
  fans."4" = {
    sensor = 1;
    minPercent = 30;
    points = [ { temp = 30; percent = 30; } { temp = 45; percent = 100; } ];
  };
};
```

## Evaluation-time assertions (FR-016)

The build fails, naming the value, when: `minPercent` is outside 0 to 100; fewer than 2 points; temperatures are not strictly increasing; a point's percent is below `minPercent` or decreases; the fan, sensor or controller does not exist; `mode = "pwm"` on a fan that cannot send it; two fans name one controller with different curves. Fans in the config that share a controller with the same curve are allowed. At run time `aquaero-ctl apply` refuses to plan when a fan left out of the config follows a controller it would rewrite, since that fan's speed would change too; the TUI and GUI allow it and name that fan. Writes to fans 1 to 3 and controllers 2 to 4 have not been tried on the hardware yet.

## Generated units

| Unit | Behaviour |
|------|-----------|
| `aquaero-ctl-apply.service` | Oneshot running `aquaero-ctl apply --desired <store json>` (with `--check` in `check` mode). Restarted when the desired-state JSON changes, so a switch applies it. |
| udev rule | On the aquaero appearing (`ATTRS{idVendor}=="0c70"`, `ATTRS{idProduct}=="f001"`), starts the service through `TAG+="systemd"` and `SYSTEMD_WANTS`, the pattern used by `hardware-scarlett-mixer.nix`. |
| udev permission rule | Gives the service the access to the `hidraw` node it needs without running anything else as root. |

## Behaviour guarantees

- Applying twice in a row writes nothing the second time (SC-004).
- A missing device does not fail the switch: the service exits 0 with a warning in the journal (FR-015).
- In `check` mode the service never writes; drift is logged.
- The kernel driver is not touched; nothing in the module unloads it.
- The module does not enable anything that writes `pwmN` through the driver.
