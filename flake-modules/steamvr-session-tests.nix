{ inputs, self, ... }:
let
  lib = inputs.nixpkgs.lib;
in
{
  # The SteamVR session helpers, run for real against a stand-in vrserver
  # segment and a stand-in lactd. The Nix sandbox has its own /dev/shm.
  #
  # Run with: nix build .#checks.x86_64-linux.steamvr-session-watch
  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      checks.steamvr-session-watch =
        let
          watch = pkgs.callPackage (self + "/pkgs/steamvr-session-watch") { };
        in
        pkgs.runCommand "steamvr-session-watch-test" { nativeBuildInputs = [ watch ]; } ''
          shm=/dev/shm/u1000-ValveIPCSharedObj-SteamVR
          fail() { echo "FAIL: $*" >&2; cat log >&2 || true; exit 1; }
          count() { grep -c "$1" log || true; }
          wait_for() { # pattern count what
            for _ in $(seq 100); do
              [ "$(count "$1")" -ge "$2" ] && return 0
              sleep 0.1
            done
            fail "$3"
          }
          for f in /dev/shm/u*-ValveIPCSharedObj-SteamVR; do
            [ ! -e "$f" ] || { echo "FAIL: $f exists, /dev/shm is not private" >&2; exit 1; }
          done

          cat > hold <<'EOF'
          echo "hold started" >&2
          trap 'echo "hold stopped" >&2; exit 0' TERM
          while true; do sleep 0.1; done
          EOF

          touch log
          steamvr-session-watch bash ./hold 2>>log &
          watcher=$!

          touch "$shm"
          wait_for "hold started" 1 "command not started with the session"

          chmod 600 "$shm"
          sleep 2
          [ "$(count "state=end")" = 0 ] || fail "a chmod ended the session"
          [ "$(count "hold started")" = 1 ] || fail "a chmod restarted the command"

          # Steam keeps the segment open after vrserver has removed it, so
          # the inode outlives the session.
          exec 7<"$shm"
          rm "$shm"
          wait_for "hold stopped" 1 "session did not end while the removed segment was still open"
          exec 7<&-

          touch "$shm"
          wait_for "hold started" 2 "second session not started"
          rm "$shm"
          wait_for "hold stopped" 2 "second session did not end"

          kill "$watcher"
          wait "$watcher" || fail "watcher exited $? on TERM"
          touch $out
        '';

      checks.lact-hold-profile =
        let
          hold = pkgs.callPackage (self + "/pkgs/lact-hold-profile") { };
          # Keeps holds in a stack, as lactd 0.10 does: the newest one is the
          # current profile, and releasing it brings back the one beneath. The
          # current profile is None while the file "reloaded" exists, as after
          # a config reload.
          lactd = pkgs.writers.writePython3 "fake-lactd" { } ''
            import json
            import os
            import socket
            import threading

            holds = []


            def answer(conn, message):
                if message["command"] == "hold_profile":
                    name = message["args"]["name"]
                    if name == "Missing":
                        return {"status": "error", "data": "no profile"}
                    holds.append((conn, name))
                    return {"status": "ok", "data": len(holds)}
                current = holds[-1][1] if holds else None
                if os.path.exists("reloaded"):
                    current = None
                return {"status": "ok", "data": {"current_profile": current}}


            def serve(conn):
                for line in conn.makefile():
                    message = json.loads(line)
                    if (message["command"] == "list_profiles"
                            and os.path.exists("closing")):
                        break
                    reply = answer(conn, message)
                    conn.sendall(json.dumps(reply).encode() + b"\n")
                holds[:] = [hold for hold in holds if hold[0] is not conn]
                conn.shutdown(socket.SHUT_RDWR)
                conn.close()


            server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            server.bind("lactd.sock")
            server.listen()
            while True:
                conn, _ = server.accept()
                threading.Thread(target=serve, args=(conn,)).start()
          '';
        in
        pkgs.runCommand "lact-hold-profile-test" { nativeBuildInputs = [ hold ]; } ''
          fail() { echo "FAIL: $*" >&2; cat log >&2 || true; exit 1; }
          export LACT_SOCKET=$PWD/lactd.sock LACT_HOLD_CHECK_SECONDS=0.2
          run() { # want_status what
            local rc=0
            timeout 20 lact-hold-profile VR 2>log || rc=$?
            [ "$rc" = "$1" ] || fail "$2: exit code $rc, want $1"
          }

          ${lactd} &
          for _ in $(seq 100); do [ -S lactd.sock ] && break; sleep 0.1; done
          [ -S lactd.sock ] || fail "fake lactd did not start"

          lact-hold-profile VR 2>log &
          pid=$!
          sleep 2
          kill -0 "$pid" 2>/dev/null || fail "gave up a hold that was in place"
          grep -q "holding 'VR'" log || fail "hold not logged"
          kill "$pid"
          rc=0; wait "$pid" || rc=$?
          [ "$rc" = 0 ] || fail "exit code $rc on TERM, want 0"

          touch reloaded
          run 75 "profile cleared by a config reload"
          grep -q "current profile is None" log || fail "lost profile not logged"
          rm reloaded

          touch closing
          run 75 "connection closed"
          grep -q "closed the connection" log || fail "closed connection not logged"
          rm closing

          rc=0; lact-hold-profile Missing 2>log || rc=$?
          [ "$rc" = 1 ] || fail "refused hold: exit code $rc, want 1"

          stop() {
            local rc=0
            kill "$1"
            wait "$1" || rc=$?
            [ "$rc" = 0 ] || fail "exit code $rc on TERM, want 0"
          }
          gives_up() { # what
            local rc=0
            for _ in $(seq 50); do
              kill -0 "$pid" 2>/dev/null || break
              sleep 0.1
            done
            kill -0 "$pid" 2>/dev/null && fail "$1: still running, want exit code 75"
            wait "$pid" || rc=$?
            [ "$rc" = 75 ] || fail "$1: exit code $rc, want 75"
          }
          wait_log() { # file text count
            for _ in $(seq 50); do
              [ "$(grep -c "$2" "$1")" = "$3" ] && return 0
              sleep 0.1
            done
            cat "$1" >&2
            fail "want $3 of '$2' in $1"
          }

          # A strict hold is lost when another profile goes on top.
          lact-hold-profile VR 2>log &
          pid=$!
          wait_log log "holding 'VR'" 1
          lact-hold-profile Other 2>other &
          other=$!
          wait_log log "current profile is 'Other'" 1
          gives_up "covered strict hold"
          stop "$other"

          # A yielding one waits for the file to go before it holds.
          touch session-1
          lact-hold-profile --yield-to "$PWD/session-*" Game 2>log &
          pid=$!
          wait_log log "waiting to hold 'Game'" 1
          sleep 1
          grep -q "holding" log && fail "held during a session"
          rm session-1
          wait_log log "holding 'Game'" 1

          # Covered by the session's own hold, it stays and needs no second one.
          lact-hold-profile VR 2>vr &
          vr=$!
          wait_log vr "holding 'VR'" 1
          touch session-1
          sleep 1
          kill -0 "$vr" 2>/dev/null || fail "the session lost its profile"
          kill -0 "$pid" 2>/dev/null || fail "gave up when covered"
          rm session-1
          stop "$vr"
          sleep 1
          wait_log log "holding 'Game'" 1
          grep -q "released" log && fail "released while covered"

          # On top during a session, it lets go, then holds again.
          touch session-1
          wait_log log "released 'Game'" 1
          wait_log log "waiting to hold 'Game'" 2
          rm session-1
          wait_log log "holding 'Game'" 2
          touch reloaded
          gives_up "yielding hold after a reload"
          rm reloaded

          touch $out
        '';
    };
}
