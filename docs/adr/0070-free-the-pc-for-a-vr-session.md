# 0070. Free the GPU and CPU for a SteamVR session, from one session watcher

- Status: Accepted, pending live test
- Date: 2026-11-30

## Context

GameMode caps nix-daemon at 80% CPU and raises the GPU's performance level,
but only for games launched through `gamemoderun`. VR games on ali-desktop
are launched with `steamvr-ready %command%` and never go through it, so a
VR session got neither.

Three things compete with a VR game here:

- **nix-daemon.** Its declared cap is 2880% of 32 threads. Nightly builds can
  run during a session.
- **The local LLM.** A delegate-to-local profile stays loaded until it is
  stopped. The quality and fast profiles use 13.9 to 14.9 GiB of the RX 9070
  XT's 16 GiB (home/machines/ali-desktop).
- **GPU clock heuristics.** A VR compositor renders a frame, then idles until
  the next refresh. The default 3D workload profile reads those gaps as
  falling load and drops clocks, so the next frame can start slow. AMD's VR
  workload profile (`PP_SMC_POWER_PROFILE_VR`, index 4 of
  `pp_power_profile_mode`) raises clocks faster and keeps them up. It is the
  Linux VR wiki's standard advice for AMD
  (https://vronlinux.org/docs/performance/).

Neither stream-mode nor steam-command-runner sees every VR session.
stream-mode's VR stream only covers a flat game shown in the headset (ADR
0025), and steam-command-runner execs the game and is gone.

The audit also found that GameMode's end hook ran `systemctl set-property
nix-daemon.service CPUQuota=` without `--runtime`. That writes
`/etc/systemd/system.control`, which outranks the unit's own drop-ins, so
the first GameMode game removed the declared 2880% cap for good.

Later (2026-12-31): steam-command-runner now tells VR launches apart and
wraps them itself, without GameMode (ADR 0081). It also stays up until the
game exits. It still sees only the games launched through it, so the session
watcher stands.

## Decision

`pkgs/steamvr-session-watch` runs a command for as long as vrserver's IPC
segment `/dev/shm/u*-ValveIPCSharedObj-SteamVR` exists, the same signal as
ADR 0016, waited on with inotify. The command gets SIGTERM when the session
ends or the watcher stops. A command that exits non-zero mid-session is
started again, up to five times, so a LACT hold lost to a lactd restart
comes back. One that exits 0 is done for the session. The end of a session
is an `attrib` or `delete_self` event on the segment: Steam can keep the
removed file open, and then `delete_self` never comes. Three services use
it, each behind its own option:

- `modules.vr.session.nixDaemonCpuQuota` (system): holds a cap through
  `pkgs/nix-daemon-cap`, which GameMode's hooks use too. Each holder is a
  file under `/run/nix-daemon-cap`, the lowest quota held applies, and the
  declared quota comes back only when the last holder releases. A game
  ending mid-session, or the session ending mid-game, keeps the cap.
  ali-desktop uses GameMode's 80%.
- `modules.vr.session.gpuProfile` (system): holds a LACT profile over
  `/run/lactd.sock` (`hold_profile`, LACT 0.10). lactd drops the hold when
  the connection closes and goes back to its previous profile, so nothing is
  written to LACT's read-only config, and a crash or restart releases it.
  lactd also clears its current profile when its config file changes, and
  then leaves the connection open. So `pkgs/lact-hold-profile` asks every
  30 s which profile is current, and exits for a new hold if it is not ours.
  ali-desktop's `VR` profile is its normal GPU settings plus
  `performance_level = "manual"` and `power_profile_mode_index = 4`.
- `modules.vr.session.stopLocalLlm` (home-manager): runs the delegation
  skill's `stop-local-profile.sh` with `LOCAL_LLM_FORCE_SWITCH=1` at session
  start. Nothing is reloaded at the end.

GameMode's hooks now go through `nix-daemon-cap`, which always sets the
quota with `--runtime`. An activation script deletes the stale
`50-CPUQuota.conf` the old hook left, on every host.

## Confirmed and assumed

Confirmed: the watcher starts, stops and restarts its command as a fake
segment comes and goes, stops it when the watcher itself gets TERM, retries
a failing command up to its limit, and leaves a command that exited 0 alone
(fake inotifywait in a cloud session). The create watch is confirmed in
place ("Watches established.") before the last check for a segment, so one
made in between is not missed. `nix-daemon-cap` keeps the lowest held quota
until the last holder releases (fake systemctl). `lact-hold-profile` sends
`hold_profile`, keeps the socket open and exits cleanly on TERM (fake lactd
socket). LACT's `hold_profile` does not save the config
(lact-daemon/src/server/handler.rs, `hold_profile`).

Later (2026-12-31), found on ali-desktop: a session from 2026-12-27 had not
ended for the watchers, because Steam still held the removed segment open.
Its VR profile was gone too, since lactd had reloaded its config that
morning. `checks.steamvr-session-watch` and `checks.lact-hold-profile` cover
both. The second uses a fake lactd, so the new hold after a real reload is
not tested.

Assumed, to check on ali-desktop: index 4 is the VR row on this card
(`cat /sys/class/drm/card*/device/pp_power_profile_mode`); the VR profile
measurably helps (SteamVR frame timing with the hold on and off); the store
copy of the delegation scripts can start the queue worker.

## Alternatives rejected

- **Put it in stream-mode.** It does not see native VR games.
- **LACT's own process rule with `auto_switch_profiles`.** Would work, but
  keeps LACT polling processes all the time, and a hold composes with a
  profile picked by hand.
- **Restart the GPU profile service with `restartTriggers` on LACT's
  config.** It can run before lactd has reloaded, and then the reload clears
  the new hold.
- **Fold it into `steamvr-power-profile`.** That service holds a
  power-profiles-daemon profile through `powerprofilesctl launch`. Keeping
  it separate leaves ADR 0016 as it is.

## Revisit when

SteamVR stops creating `ValveIPCSharedObj-SteamVR` for a session, LACT
changes the hold API, or a live test shows the VR profile does not help.
