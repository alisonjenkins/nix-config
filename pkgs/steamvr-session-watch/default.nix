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
# command that does its work and exits 0 is done for that session. One that
# exits non-zero mid-session is started again after RETRY_SECONDS, up to
# MAX_RETRIES times a session, so a hold lost to a daemon restart comes back.
# STEAMVR_SESSION_TICK_SECONDS (default 10) is how often the command is checked
# for an exit that wait -n missed.
# Meant to run as a long-lived service, system-wide or per user.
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

    RETRY_SECONDS="''${STEAMVR_SESSION_RETRY_SECONDS:-5}"
    MAX_RETRIES="''${STEAMVR_SESSION_MAX_RETRIES:-5}"
    TICK_SECONDS="''${STEAMVR_SESSION_TICK_SECONDS:-10}"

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

    in_session=false
    child=""
    watch_pid=""
    tick=""
    workdir="$(mktemp -d)"

    stop_watch() {
      if [ -n "$watch_pid" ]; then
        kill "$watch_pid" 2>/dev/null || true
        wait "$watch_pid" 2>/dev/null || true
        watch_pid=""
      fi
      if [ -n "$tick" ]; then
        kill "$tick" 2>/dev/null || true
        wait "$tick" 2>/dev/null || true
        tick=""
      fi
    }

    end_session() {
      $in_session || return 0
      in_session=false
      log "event=session state=end"
      if [ -n "$child" ]; then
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
    trap 'stop_watch; end_session; rm -rf "$workdir"; exit 0' TERM INT

    # Starts an inotifywait on /dev/shm and returns once its watch is in
    # place, so a segment created from here on can't be missed. Without -q
    # inotifywait reports "Watches established." on stderr when it is.
    arm_create_watch() {
      local fifo="$workdir/ready"
      rm -f "$fifo"
      mkfifo "$fifo"
      inotifywait -e create /dev/shm >/dev/null 2>"$fifo" &
      watch_pid=$!
      local line
      while IFS= read -r line; do
        case "$line" in *"Watches established"*) break ;; esac
      done < "$fifo"
      rm -f "$fifo"
    }

    while true; do
      shm="$(find_shm)" || {
        arm_create_watch
        # Checked again with the watch in place: a segment made while it
        # was being set up has no event coming.
        if shm="$(find_shm)"; then
          stop_watch
        else
          wait "$watch_pid" || true
          watch_pid=""
          continue
        fi
      }

      if ! $in_session; then
        in_session=true
        retries=0
        log "event=session state=start shm=$shm"
        "$@" &
        child=$!
      fi

      # Fails at once if the segment has already gone, which ends the wait.
      # Removing a file that a process still holds open only raises attrib,
      # and Steam holds the segment open after vrserver has gone.
      inotifywait -qq -e attrib -e delete_self "$shm" &
      watch_pid=$!
      while true; do
        status=0
        finished=""
        if [ -n "$child" ] && ! kill -0 "$child" 2>/dev/null; then
          # Already gone and reaped. A wait on the PID still returns its
          # status.
          wait "$child" || status=$?
          finished=$child
        elif [ -n "$child" ]; then
          # Bash 5.2's wait -n misses a job that exits between the check
          # above and the wait, and would sit on the deletion watch. The
          # tick bounds that: when it ends, the loop checks the command again.
          sleep "$TICK_SECONDS" &
          tick=$!
          wait -n -p finished "$watch_pid" "$child" "$tick" || status=$?
          if [ "$finished" = "$tick" ]; then
            tick=""
            continue
          fi
          kill "$tick" 2>/dev/null || true
          wait "$tick" 2>/dev/null || true
          tick=""
        else
          wait "$watch_pid" || true
          finished=$watch_pid
        fi
        if [ "$finished" = "$watch_pid" ]; then
          watch_pid=""
          break
        fi
        # The command finished while the session runs.
        child=""
        if [ "$status" -eq 0 ]; then
          continue
        fi
        if [ "$retries" -ge "$MAX_RETRIES" ]; then
          log "event=command state=failed status=$status retries=$retries giving_up=true"
          continue
        fi
        retries=$((retries + 1))
        log "event=command state=failed status=$status retry=$retries"
        sleep "$RETRY_SECONDS"
        if find_shm >/dev/null; then
          "$@" &
          child=$!
        fi
      done

      # A new vrserver can recreate the segment before this wakes. The
      # session only ends when none is left.
      if ! find_shm >/dev/null; then
        end_session
      fi
    done
  '';
}
