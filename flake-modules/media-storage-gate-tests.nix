{ inputs, self, ... }:
let
  lib = inputs.nixpkgs.lib;
  host = self.nixosConfigurations.download-server-1.config;
  gate = "media-storage-ready.service";
  gatedApps = [ "qbittorrent" "sonarr" "radarr" "bazarr" ];
in
{
  # NixOS VM test for download-server-1's storage gate and stale-mount
  # watchdog, run against the host's own unit definitions and script.
  #
  # Under `packages`, not `checks`, for the same reason as hetzner-tests.nix:
  # `nix flake check` builds every check, and a VM boot is too slow for that.
  #
  # Run with: nix build .#media-storage-gate
  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      packages.media-storage-gate = pkgs.testers.runNixOSTest {
        name = "media-storage-gate";

        nodes.machine = { pkgs, ... }: {
          environment.etc."media-storage-watchdog.sh" = {
            mode = "0755";
            inherit (host.environment.etc."media-storage-watchdog.sh") text;
          };

          systemd.services = {
            media-storage-ready = {
              inherit (host.systemd.services.media-storage-ready) startLimitIntervalSec;
              serviceConfig = {
                inherit (host.systemd.services.media-storage-ready.serviceConfig)
                  Type RemainAfterExit TimeoutStartSec Restart RestartSec ExecStart;
              };
            };
            seerr = {
              wantedBy = [ "multi-user.target" ];
              serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
            };
          } // lib.genAttrs gatedApps (name: {
            wantedBy = [ "multi-user.target" ];
            wants = lib.filter (u: u == gate) host.systemd.services.${name}.wants;
            after = lib.filter (u: u == gate) host.systemd.services.${name}.after;
            serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
          });
        };

        testScript = ''
          from datetime import timedelta

          apps = ${builtins.toJSON gatedApps}

          def state(unit):
              return machine.succeed(f"systemctl show -P ActiveState {unit}").strip()

          def assert_held():
              for app in apps:
                  assert state(app) == "inactive", f"{app} started without storage"

          def wait_started():
              for app in apps:
                  machine.wait_for_unit(app)

          machine.wait_until_succeeds("systemctl is-active seerr")

          with subtest("the gate never gives up"):
              timeout = machine.succeed("systemctl show -P TimeoutStartUSec media-storage-ready").strip()
              assert timeout == "infinity", timeout

          with subtest("apps stay queued without storage"):
              machine.sleep(duration=timedelta(seconds=10))
              assert state("media-storage-ready") == "activating"
              assert_held()

          with subtest("apps start by themselves once storage appears"):
              machine.succeed("mkdir -p /media/storage/downloads")
              wait_started()

          with subtest("a failed remount holds the apps, and they recover"):
              machine.succeed("mv /media/storage /media/away")
              # A stub ls stands in for ESTALE, which needs a real NFS server.
              machine.succeed(
                  "printf '#!/bin/sh\\necho Stale file handle >&2\\nexit 2\\n' > /tmp/ls && chmod +x /tmp/ls",
                  "sed 's#[^ ]*/bin/ls#/tmp/ls#g' /etc/media-storage-watchdog.sh > /tmp/watchdog.sh",
              )
              machine.fail("bash /tmp/watchdog.sh")
              machine.sleep(duration=timedelta(seconds=10))
              assert_held()
              machine.succeed("mv /media/away /media/storage")
              wait_started()

          with subtest("stopping the gate releases the apps by hand"):
              machine.succeed("systemctl stop media-storage-ready " + " ".join(apps))
              machine.succeed("mv /media/storage /media/away")
              machine.succeed("systemctl start --no-block " + " ".join(apps))
              machine.sleep(duration=timedelta(seconds=5))
              assert_held()
              machine.succeed("systemctl stop media-storage-ready")
              wait_started()
        '';
      };
    };
}
