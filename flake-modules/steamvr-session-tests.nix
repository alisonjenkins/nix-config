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
    };
}
