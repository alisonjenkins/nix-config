{
  writeShellApplication,
  coreutils,
  gnused,
  systemd,
  util-linux,
  ...
}:
# Shares the runtime CPUQuota on nix-daemon between everything that caps it
# while it runs: GameMode's hooks and the SteamVR session watcher
# (modules.vr.session.nixDaemonCpuQuota). Each holder records itself under
# /run/nix-daemon-cap, and the lowest quota held applies. The declared quota
# comes back only when the last holder releases, so a game ending mid-VR
# session (or the reverse) keeps the cap.
#
#   nix-daemon-cap hold <holder> <quota> <declared>
#   nix-daemon-cap release <holder> <declared>
#
# <declared> is nix-daemon's own CPUQuota, empty for none. Always set with
# --runtime: the persistent form outranks the unit's drop-ins and outlives a
# reboot. The directory comes from systemd-tmpfiles (sticky, world-writable)
# because GameMode's hooks run as the user.
writeShellApplication {
  name = "nix-daemon-cap";
  runtimeInputs = [ coreutils gnused systemd util-linux ];
  text = ''
    dir="''${NIX_DAEMON_CAP_DIR:-/run/nix-daemon-cap}"

    usage() {
      echo "usage: nix-daemon-cap hold <holder> <quota> <declared>" >&2
      echo "       nix-daemon-cap release <holder> <declared>" >&2
      exit 2
    }

    set_quota() {
      systemctl set-property --runtime nix-daemon.service "CPUQuota=$1"
    }

    # The lowest quota any holder asked for, or nothing.
    lowest_held() {
      local f
      for f in "$dir"/holder-*; do
        [ -e "$f" ] || continue
        sed 's/%$//' "$f"
      done | sort -n | head -n 1
    }

    apply() {
      local declared=$1 lowest
      lowest="$(lowest_held)"
      if [ -n "$lowest" ]; then
        set_quota "$lowest%"
      else
        set_quota "$declared"
      fi
    }

    [ "$#" -ge 1 ] || usage
    action=$1
    shift
    case "$action" in
      hold) [ "$#" -eq 3 ] || usage ;;
      release) [ "$#" -eq 2 ] || usage ;;
      *) usage ;;
    esac
    holder=$1
    case "$holder" in
      */* | "") echo "nix-daemon-cap: bad holder name: $holder" >&2; exit 2 ;;
    esac

    # Locked on the directory itself: a lock file made by root could not be
    # opened for writing by GameMode's hooks, which run as the user.
    exec 9<"$dir"
    flock 9
    if [ "$action" = hold ]; then
      printf '%s\n' "$2" > "$dir/holder-$holder"
      apply "$3"
    else
      rm -f "$dir/holder-$holder"
      apply "$2"
    fi
  '';
}
