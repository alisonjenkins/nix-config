{ inputs, self, ... }:
let
  lib = inputs.nixpkgs.lib;
in
{
  # NixOS VM test for modules/desktop/gamemode-gpu-profile.nix: the real
  # GameMode hooks and the real lactd. The VM has no GPU, so it shows which
  # profile lactd has active, not what reaches a card.
  #
  # Under `packages`, not `checks`: a VM boot is too slow for `nix flake check`.
  #
  # Run with: nix build .#gamemode-gpu-profile
  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      packages.gamemode-gpu-profile = pkgs.testers.runNixOSTest {
        name = "gamemode-gpu-profile";
        node.pkgsReadOnly = false;

        nodes.machine = { pkgs, ... }: {
          imports = [
            (self + "/modules/desktop/gamemode-gpu-profile.nix")
            (self + "/modules/desktop/gamemode-nix-daemon-cap.nix")
          ];

          nixpkgs.overlays = [
            (final: _: {
              lact-hold-profile = final.callPackage (self + "/pkgs/lact-hold-profile") { };
              nix-daemon-cap = final.callPackage (self + "/pkgs/nix-daemon-cap") { };
              steamvr-session-watch = final.callPackage (self + "/pkgs/steamvr-session-watch") { };
            })
          ];

          programs.gamemode.enable = true;
          modules.gamemodeNixDaemonCap.enable = true;
          modules.gamemodeGpuProfile = "Game";

          services.lact = {
            enable = true;
            package = inputs.nixpkgs_unstable.legacyPackages.${system}.lact;
            settings = {
              version = 7;
              daemon.log_level = "info";
              profiles.Game = { };
              profiles.VR = { };
            };
          };

          systemd.services.gamemode-gpu-profile.environment.LACT_HOLD_CHECK_SECONDS = "1";
          # As modules/vr runs it.
          systemd.services.steamvr-session-gpu-profile = {
            wantedBy = [ "graphical.target" ];
            after = [ "lactd.service" ];
            serviceConfig.ExecStart = "${lib.getExe pkgs.steamvr-session-watch} ${lib.getExe pkgs.lact-hold-profile} VR";
          };

          environment.systemPackages = [
            (pkgs.writers.writePython3Bin "active-profile" { } ''
              import json
              import socket

              with socket.socket(socket.AF_UNIX) as sock:
                  sock.connect("/run/lactd.sock")
                  sock.sendall(b'{"command": "list_profiles", "args": {}}\n')
                  reply = json.loads(sock.makefile().readline())
              print(reply["data"]["current_profile"])
            '')
          ];

          users.users.alice = { isNormalUser = true; extraGroups = [ "gamemode" ]; };
        };

        testScript = { nodes, ... }:
          let hooks = nodes.machine.programs.gamemode.settings.custom; in ''
          unit = "gamemode-gpu-profile.service"
          shm = "/dev/shm/u1000-ValveIPCSharedObj-SteamVR"

          def game(hook):
              machine.succeed(f"su alice -s /bin/sh -c '{hook}'")

          def start_game():
              game("${hooks.start}")

          def end_game():
              game("${hooks.end}")

          def wait_profile(name):
              machine.wait_until_succeeds(f"test \"$(active-profile)\" = {name}", timeout=20)

          def stays(name):
              machine.sleep(3)
              machine.succeed(f"test \"$(active-profile)\" = {name}")

          machine.wait_for_unit("multi-user.target")
          machine.systemctl("start graphical.target")
          machine.wait_for_unit("lactd.service")
          machine.wait_for_unit("steamvr-session-gpu-profile.service")
          wait_profile("None")

          with subtest("GameMode does not set the GPU itself"):
              machine.fail("grep -q '^apply_gpu_optimisations' /etc/gamemode.ini")

          with subtest("a flat game holds its profile until it ends"):
              start_game()
              wait_profile("Game")
              stays("Game")
              end_game()
              wait_profile("None")
              machine.fail(f"systemctl is-active {unit}")

          with subtest("VR takes over in the middle of a game, then gives back"):
              start_game()
              wait_profile("Game")
              machine.succeed(f"touch {shm}")
              wait_profile("VR")
              stays("VR")
              machine.succeed(f"rm {shm}")
              wait_profile("Game")
              end_game()
              wait_profile("None")

          with subtest("a game started in VR leaves the VR profile alone"):
              machine.succeed(f"touch {shm}")
              wait_profile("VR")
              start_game()
              machine.wait_for_unit(unit)
              stays("VR")
              end_game()
              stays("VR")
              start_game()
              machine.succeed(f"rm {shm}")
              wait_profile("Game")
              end_game()
              wait_profile("None")

          with subtest("the hold comes back after lactd restarts"):
              start_game()
              wait_profile("Game")
              machine.succeed("systemctl restart lactd.service")
              wait_profile("Game")
              end_game()
              wait_profile("None")
        '';
      };
    };
}
