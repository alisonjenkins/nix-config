{
  writeShellApplication,
  coreutils,
  inotify-tools,
  ...
}:
# Runs a command for as long as a SteamVR session lasts:
# `steamvr-session-watch <command> [args...]`. The command starts with the
# session and gets SIGTERM when the session ends, so it can hold something
# (a D-Bus or socket connection) or undo its own changes in a TERM trap. A
# command that just does its work and exits is fine too. Meant to run as a
# long-lived service, system-wide or per user.
#
# A session is vrserver's IPC shared-memory segment,
# /dev/shm/u*-ValveIPCSharedObj-SteamVR, which exists for exactly as long as
# vrserver runs. steamvr-power-profile and steamvr-setcap use the same signal
# (ADR 0016). inotifywait blocks on it instead of polling, per ADR 0005.
#
# Stopping the watcher mid-session stops the command the same way, so a
# restart or a rebuild never leaves a session's changes behind.
writeShellApplication {
  name = "steamvr-session-watch";
  runtimeInputs = [ coreutils inotify-tools ];
  text = ''
    if [ "$#" -eq 0 ]; then
      echo "usage: steamvr-session-watch <command> [args...]" >&2
      exit 2
    fi

    log() { echo "steamvr-session-watch: $*" >&2; }

    find_shm() {
      local f
      for f in /dev/shm/u*-ValveIPCSharedObj-SteamVR; do
        [ -e "$f" ] || continue
        printf '%s\n' "$f"
        return 0
      done
      return 1
    }

    child=""
    end_session() {
      if [ -n "$child" ]; then
        log "event=session state=end"
        kill -TERM "$child" 2>/dev/null || true
        local status=0
        wait "$child" || status=$?
        # 143 is the command dying of the TERM it was sent.
        if [ "$status" -ne 0 ] && [ "$status" -ne 143 ]; then
          log "event=command state=failed status=$status"
        fi
        child=""
      fi
    }
    trap 'end_session; exit 0' TERM INT

    while true; do
      shm="$(find_shm)" || {
        # Any create in /dev/shm wakes this; the loop then checks again.
        # Run in the background and waited on, so a TERM is handled at once.
        inotifywait -qq -e create /dev/shm &
        wait $! || true
        continue
      }

      if [ -z "$child" ]; then
        log "event=session state=start shm=$shm"
        "$@" &
        child=$!
      fi

      # Returns at once if the segment has already gone.
      if [ -e "$shm" ]; then
        inotifywait -qq -e delete_self "$shm" &
        wait $! || true
      fi
      # A new vrserver can recreate the segment before this wakes. The
      # session only ends when none is left.
      if ! find_shm >/dev/null; then
        end_session
      fi
    done
  '';
}
