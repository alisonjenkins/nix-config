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
          # Reports the held profile until the file "reloaded" exists, as
          # lactd 0.10.1 does when its config file changes under a hold.
          lactd = pkgs.writers.writePython3 "fake-lactd" { } ''
            import json
            import os
            import socket

            server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            server.bind("lactd.sock")
            server.listen()
            while True:
                conn, _ = server.accept()
                held = None
                for line in conn.makefile():
                    message = json.loads(line)
                    if message["command"] == "hold_profile":
                        if message["args"]["name"] == "Missing":
                            reply = {"status": "error", "data": "no profile"}
                        else:
                            held = message["args"]["name"]
                            reply = {"status": "ok", "data": 1}
                    else:
                        if os.path.exists("closing"):
                            break
                        if os.path.exists("reloaded"):
                            held = None
                        reply = {"status": "ok",
                                 "data": {"current_profile": held}}
                    conn.sendall(json.dumps(reply).encode() + b"\n")
                conn.shutdown(socket.SHUT_RDWR)
                conn.close()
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

          touch $out
        '';
    };
}
