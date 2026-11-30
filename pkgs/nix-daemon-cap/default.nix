{
  writeShellApplication,
  coreutils,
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
# reboot. The directory comes from systemd-tmpfiles. With GameMode on it is
# sticky and writable by the gamemode group, since GameMode's hooks run as
# the user; otherwise only root writes it. Holders are trusted, so it is
# never writable by everyone.
writeShellApplication {
  name = "nix-daemon-cap";
  runtimeInputs = [ coreutils systemd util-linux ];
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

    valid_quota() {
      [[ "$1" =~ ^[1-9][0-9]*%$ ]]
    }

    # The lowest quota any holder asked for, or nothing. A holder file that
    # isn't a quota is skipped.
    lowest_held() {
      local f q
      for f in "$dir"/holder-*; do
        # Holders come from gamemode members, so only a plain file counts:
        # a symlink could point root at anything.
        [ -f "$f" ] && [ ! -L "$f" ] || continue
        q="$(head -n 1 "$f" 2>/dev/null)" || continue
        if valid_quota "$q"; then printf '%s\n' "''${q%\%}"; fi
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
      valid_quota "$2" || { echo "nix-daemon-cap: bad quota: $2" >&2; exit 2; }
      # Written beside it and renamed into place, which replaces a symlink a
      # gamemode member left at that name, where a plain > would write through it.
      tmp="$(mktemp "$dir/.new-XXXXXX")"
      printf '%s\n' "$2" > "$tmp"
      chmod 644 "$tmp"
      mv -fT "$tmp" "$dir/holder-$holder"
      apply "$3"
    else
      rm -f "$dir/holder-$holder"
      apply "$2"
    fi
  '';
}
