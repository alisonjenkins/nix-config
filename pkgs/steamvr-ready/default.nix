{
  writeShellApplication,
  coreutils,
  procps,
  util-linux,
  vcache-run,
  ...
}:
# Launch-option wrapper for VR games: `steamvr-ready %command%`. Proton's
# OpenXR loader looks for the runtime once, at game start: a game launched
# before vrserver and vrcompositor are running gets
# XR_ERROR_RUNTIME_UNAVAILABLE and never retries, so it sits in flat mode
# until it is restarted. This starts SteamVR if needed, waits for it, then
# runs the game, on the V-Cache CPUs where there are any (vcache-run). The
# game always runs, even when the wait times out.
writeShellApplication {
  name = "steamvr-ready";
  runtimeInputs = [ coreutils procps util-linux vcache-run ];
  text = ''
    if [ "$#" -eq 0 ]; then
      echo "usage: steamvr-ready <command> [args...]  (Steam: steamvr-ready %command%)" >&2
      exit 2
    fi

    # SteamVR's own app id.
    STEAMVR_APPID=250820
    # A cold SteamVR start with the Frame took ~2 s to the compositor on
    # ali-desktop; 90 s leaves room for a SteamVR update or a slow link.
    TIMEOUT_SECONDS="''${STEAMVR_READY_TIMEOUT:-90}"
    # The compositor process exists slightly before it accepts clients.
    SETTLE_SECONDS="''${STEAMVR_READY_SETTLE:-5}"

    log() { echo "steamvr-ready: $*" >&2; }

    running() {
      pgrep -x vrserver >/dev/null && pgrep -x vrcompositor >/dev/null
    }

    wait_for_steamvr() {
      if running; then
        log "event=steamvr_ready state=already_running"
        return
      fi

      # The launch chain's PATH is Steam's, so look in the profile dirs too.
      local steam
      steam="$(PATH="$PATH:''${HOME:-}/.nix-profile/bin:/etc/profiles/per-user/''${USER:-}/bin:/run/current-system/sw/bin" command -v steam || true)"
      if [ -z "$steam" ]; then
        log "event=steamvr_ready state=failed reason=steam_not_on_path"
        return
      fi

      log "event=steamvr_ready state=starting appid=$STEAMVR_APPID"
      # A running Steam takes the URL over its pipe and the command exits; it
      # is detached so a Steam that does not answer cannot hold the launch.
      setsid "$steam" "steam://rungameid/$STEAMVR_APPID" >/dev/null 2>&1 < /dev/null &

      local deadline=$(( $(date +%s) + TIMEOUT_SECONDS ))
      until running; do
        if (( $(date +%s) >= deadline )); then
          log "event=steamvr_ready state=timeout seconds=$TIMEOUT_SECONDS vrserver=$(pgrep -x vrserver >/dev/null && echo up || echo down) vrcompositor=$(pgrep -x vrcompositor >/dev/null && echo up || echo down)"
          return
        fi
        sleep 1
      done

      sleep "$SETTLE_SECONDS"
      log "event=steamvr_ready state=started"
    }

    wait_for_steamvr
    exec vcache-run "$@"
  '';
}
