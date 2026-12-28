# 0079. Cap nix-daemon from GameMode through a root unit, not set-property

- Status: Accepted
- Date: 2026-12-27
- Amends: [0070](0070-free-the-pc-for-a-vr-session.md)

## Context

A password dialog opened at every game start and end on ali-desktop:

```text
Authentication is required to set properties on 'nix-daemon.service'.
```

GameMode runs its `[custom]` hooks as the user. Since 0070 they called
`nix-daemon-cap`, which runs `systemctl set-property --runtime
nix-daemon.service CPUQuota=...`. systemd asks polkit about that as
`org.freedesktop.systemd1.manage-units`, which needs an admin password.

## Decision

`modules/desktop/gamemode-nix-daemon-cap.nix` holds the whole path. A
root-owned oneshot, `gamemode-nix-daemon-cap.service`, takes the cap when it
starts and releases it when it stops. The hooks only start and stop it. A
polkit rule lets the `gamemode` group do those two verbs on that one unit.
`/run/nix-daemon-cap` goes back to being writable by root alone.

The hooks pass `--no-ask-password`, so a refusal fails in the journal instead
of opening a dialog over the game.

## Alternatives rejected

- **Allow `set-property` on nix-daemon.service in polkit.** Polkit is told the
  unit and the verb, not the property. The rule would let any process of the
  user change every runtime property of a root daemon.
- **A NOPASSWD sudo rule for `nix-daemon-cap`.** Its arguments pick the quota
  and the holder, so the rule has to pin them too, and it adds a setuid path
  where a unit does the job.
- **Drop the cap.** nix-daemon already has a low CPU weight, but the cap is
  what keeps a build off the cores a game uses.

## Consequences

Any process of a `gamemode` member can turn the 80% cap on or off without a
password. That is all it can do: the quota is fixed in the unit.

If gamemoded dies mid-game its end hook never runs, and the cap stays until
the next game ends or `systemctl stop gamemode-nix-daemon-cap`.

A running gamemoded keeps the config it started with, so
`gamemode-restart-stale` now restarts it when gamemode.ini changes too.

## Evidence

`nix build .#gamemode-nix-daemon-cap` boots a VM and runs the real hooks as an
unprivileged user. They cap and restore nix-daemon, a SteamVR hold outlives
the game, and `set-property`, `restart`, `kill`, stopping nix-daemon and
writing a holder file are all refused, as is a user outside the group.

## Revisit when

polkit learns which property `set-property` changes, or GameMode can set a
cgroup limit itself.
