{ inputs, self, ... }:
let
  lib = inputs.nixpkgs.lib;
in
{
  # NixOS VM test for modules/desktop/gamemode-nix-daemon-cap.nix: the real
  # GameMode hooks, run as an ordinary user against the real polkit, cap and
  # restore nix-daemon without a password, and nothing else gets allowed.
  #
  # Under `packages`, not `checks`, for the same reason as hetzner-tests.nix:
  # `nix flake check` builds every check, and a VM boot is too slow for that.
  #
  # Run with: nix build .#gamemode-nix-daemon-cap
  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      packages.gamemode-nix-daemon-cap = pkgs.testers.runNixOSTest {
        name = "gamemode-nix-daemon-cap";
        node.pkgsReadOnly = false;

        nodes.machine = { pkgs, ... }: {
          imports = [ (self + "/modules/desktop/gamemode-nix-daemon-cap.nix") ];

          nixpkgs.overlays = [
            (final: _: { nix-daemon-cap = final.callPackage (self + "/pkgs/nix-daemon-cap") { }; })
          ];

          programs.gamemode.enable = true;
          modules.gamemodeNixDaemonCap.enable = true;
          systemd.services.nix-daemon.serviceConfig.CPUQuota = "200%";
          environment.systemPackages = [ pkgs.nix-daemon-cap ];

          users.users.alice = { isNormalUser = true; extraGroups = [ "gamemode" ]; };
          users.users.bob.isNormalUser = true;
        };

        testScript = { nodes, ... }:
          let hooks = nodes.machine.programs.gamemode.settings.custom; in ''
          start = "${hooks.start}"
          end = "${hooks.end}"
          unit = "gamemode-nix-daemon-cap.service"

          def quota():
              return machine.succeed(
                  "systemctl show -P CPUQuotaPerSecUSec nix-daemon.service").strip()

          def as_user(user, command):
              return f"su {user} -s /bin/sh -c '{command}'"

          machine.wait_for_unit("multi-user.target")
          machine.succeed("systemctl start nix-daemon.service")

          with subtest("the hooks fit on one gamemode.ini line"):
              machine.succeed(f"grep -qx 'start={start}' /etc/gamemode.ini")
              machine.succeed("! grep -E '^.{200,}' /etc/gamemode.ini")

          with subtest("a gamemode member's hooks cap and restore without a password"):
              assert quota() == "2s", quota()
              machine.succeed(as_user("alice", start))
              assert quota() == "800ms", quota()
              machine.succeed(as_user("alice", end))
              assert quota() == "2s", quota()

          with subtest("a VR session's cap outlives the game"):
              machine.succeed("nix-daemon-cap hold steamvr 50% 200%")
              machine.succeed(as_user("alice", start))
              assert quota() == "500ms", quota()
              machine.succeed(as_user("alice", end))
              assert quota() == "500ms", quota()
              machine.succeed("nix-daemon-cap release steamvr 200%")
              assert quota() == "2s", quota()

          with subtest("a holder left by a user is ignored"):
              machine.succeed(
                  "echo 1% > /run/nix-daemon-cap/holder-extra",
                  "chown alice /run/nix-daemon-cap/holder-extra",
              )
              machine.succeed(as_user("alice", start))
              assert quota() == "800ms", quota()
              machine.succeed(as_user("alice", end))
              assert quota() == "2s", quota()

          # The cap is on throughout, so `kill` has a running unit to refuse.
          # Each refusal must be the authorization one, not some other error.
          with subtest("a gamemode member can do nothing else"):
              machine.succeed(as_user("alice", start))
              for command in [
                  "systemctl --no-ask-password set-property --runtime nix-daemon.service CPUQuota=10%",
                  f"systemctl --no-ask-password set-property --runtime {unit} CPUQuota=10%",
                  f"systemctl --no-ask-password restart {unit}",
                  f"systemctl --no-ask-password kill {unit}",
                  "systemctl --no-ask-password stop nix-daemon.service",
                  "systemctl --no-ask-password start rescue.target",
                  "systemd-run --no-ask-password --unit=alice-transient true",
              ]:
                  output = machine.fail(as_user("alice", command) + " 2>&1")
                  assert "interactive authentication" in output, output
              output = machine.fail(as_user("alice", "touch /run/nix-daemon-cap/holder-alice") + " 2>&1")
              assert "Permission denied" in output, output
              machine.succeed(f"systemctl is-active nix-daemon.service {unit}")
              assert quota() == "800ms", quota()
              machine.succeed(as_user("alice", end))
              assert quota() == "2s", quota()

          with subtest("a user outside the gamemode group is refused"):
              output = machine.fail(as_user("bob", start) + " 2>&1")
              assert "interactive authentication" in output, output
              assert quota() == "2s", quota()
        '';
      };
    };
}
