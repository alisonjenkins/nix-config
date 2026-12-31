{ inputs, self, ... }:
let
  lib = inputs.nixpkgs.lib;
in
{
  # NixOS VM test for modules/desktop/game-priority.nix: the real gamemoded and
  # the real ananicy-cpp, against processes that start the way Steam's do.
  #
  # Under `packages`, not `checks`, for the same reason as hetzner-tests.nix.
  #
  # Run with: nix build .#game-priority
  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      packages.game-priority = pkgs.testers.runNixOSTest {
        name = "game-priority";
        node.pkgsReadOnly = false;

        nodes.machine = { pkgs, ... }:
          let
            # Starts one more thread for each SIGUSR1. RunEditor is a game in
            # the bundled ananicy rules; no rule names plain-game.
            fakeGames = pkgs.runCommandCC "fake-games" { } ''
              mkdir -p $out/bin
              $CC -O1 -pthread -o $out/bin/plain-game ${pkgs.writeText "game.c" ''
                #include <pthread.h>
                #include <signal.h>
                #include <unistd.h>
                static void *idle(void *arg) { for (;;) pause(); return arg; }
                int main(void) {
                  sigset_t set; int sig; pthread_t thread;
                  sigemptyset(&set); sigaddset(&set, SIGUSR1);
                  pthread_sigmask(SIG_BLOCK, &set, 0);
                  for (;;) {
                    sigwait(&set, &sig);
                    pthread_create(&thread, 0, idle, 0);
                  }
                }
              ''}
              for name in RunEditor vrcompositor; do
                cp $out/bin/plain-game $out/bin/$name
              done
            '';
          in
          {
            imports = [ (self + "/modules/desktop/game-priority.nix") ];
            _module.args = { inherit inputs; };

            programs.gamemode.enable = true;
            modules.gamePriority.enable = true;
            services.ananicy = { enable = true; package = pkgs.ananicy-cpp; };

            environment.systemPackages = [ fakeGames ];
            users.users.alice = {
              isNormalUser = true;
              uid = 1000;
              linger = true;
              extraGroups = [ "gamemode" ];
            };
          };

        testScript = ''
          import time

          def start(game, nice):
              machine.succeed(
                  f"systemd-run --unit=game --uid=alice -p Nice={nice} /run/current-system/sw/bin/{game}")
              machine.wait_until_succeeds("test $(systemctl show -P MainPID game) != 0")
              return machine.succeed("systemctl show -P MainPID game").strip()

          def stop():
              machine.succeed("systemctl stop game")

          def nices(pid):
              return set(machine.succeed(f"ps -L -o ni= -p {pid}").split())

          def wait_for_nice(pid, want):
              for _ in range(50):
                  if nices(pid) == {want}:
                      return
                  time.sleep(0.2)
              raise Exception(f"nice {nices(pid)}, want {want}")

          def toggle_gamemode(pid):
              machine.succeed(
                  "su alice -s /bin/sh -c '"
                  "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus "
                  f"gamemoded -r{pid}'")

          machine.wait_for_unit("multi-user.target")
          machine.wait_for_unit("ananicy-cpp.service")
          machine.wait_for_unit("user@1000.service")

          with subtest("gamemode raises a game that has a weaker boost, or none"):
              for inherited in ["-5", "0"]:
                  pid = start("plain-game", inherited)
                  assert nices(pid) == {inherited}, nices(pid)
                  toggle_gamemode(pid)
                  wait_for_nice(pid, "-10")
                  toggle_gamemode(pid)
                  wait_for_nice(pid, "0")
                  stop()

          with subtest("gamemode leaves a stronger boost and background work alone"):
              for inherited in ["-15", "5"]:
                  pid = start("plain-game", inherited)
                  toggle_gamemode(pid)
                  time.sleep(2)
                  assert nices(pid) == {inherited}, nices(pid)
                  stop()

          with subtest("ananicy and gamemode agree while a game starts threads"):
              pid = start("RunEditor", "-5")
              wait_for_nice(pid, "-10")
              toggle_gamemode(pid)
              for _ in range(3):
                  machine.succeed(f"kill -USR1 {pid}")
                  time.sleep(1)
                  assert nices(pid) == {"-10"}, nices(pid)
              assert machine.succeed(f"ls /proc/{pid}/task | wc -l").strip() == "4"
              stop()

          with subtest("the VR compositor outranks the game"):
              pid = start("vrcompositor", "-5")
              wait_for_nice(pid, "-12")
              stop()
        '';
      };
    };
}
