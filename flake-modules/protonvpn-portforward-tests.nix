{ inputs, self, ... }:
let
  lib = inputs.nixpkgs.lib;
  host = self.nixosConfigurations.download-server-1.config;
in
{
  # NixOS VM test for download-server-1's ProtonVPN port-forward script, run
  # against the host's own script and qBittorrent package. Only natpmpc is a
  # stub, because it needs the VPN gateway.
  #
  # Under `packages`, not `checks`, for the same reason as hetzner-tests.nix:
  # `nix flake check` builds every check, and a VM boot is too slow for that.
  #
  # Run with: nix build .#protonvpn-portforward
  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      packages.protonvpn-portforward = pkgs.testers.runNixOSTest {
        name = "protonvpn-portforward";

        nodes.machine = { pkgs, ... }: {
          networking.nftables.enable = true;

          # The host's script edits this chain; the NixOS firewall names its
          # own differently.
          networking.firewall.enable = false;
          networking.nftables.tables.filter = {
            family = "inet";
            content = "chain input { type filter hook input priority 0; policy accept; }";
          };

          environment.systemPackages = [ pkgs.curl pkgs.jq ];
          environment.etc."protonvpn-portforward.sh".text =
            host.environment.etc."protonvpn-portforward.sh".text;
          environment.etc."qbittorrent/config-merger.sh".text =
            host.environment.etc."qbittorrent/config-merger.sh".text;

          # The host's start-up script gives the config file to this user.
          users.users.qbittorrent = {
            isSystemUser = true;
            group = "qbittorrent";
          };
          users.groups.qbittorrent = { };

          systemd.services.qbittorrent = {
            wantedBy = [ "multi-user.target" ];
            preStart = ''
              conf=/var/lib/qBittorrent/qBittorrent/config/qBittorrent.conf
              if [ ! -e "$conf" ]; then
                mkdir -p "$(dirname "$conf")"
                printf '%s\n' \
                  '[BitTorrent]' 'Session\Port=50405' \
                  '[LegalNotice]' 'Accepted=true' \
                  '[Preferences]' 'WebUI\LocalHostAuth=false' > "$conf"
              fi
              ${pkgs.bash}/bin/bash /etc/qbittorrent/config-merger.sh
            '';
            serviceConfig.ExecStart =
              "${host.services.qbittorrent.package}/bin/qbittorrent-nox --profile=/var/lib/qBittorrent/ --webui-port=8080";
          };
        };

        testScript = ''
          api = "http://localhost:8080/api/v2/app/preferences"

          def grant(port):
              machine.succeed(
                  f"printf '#!/bin/sh\\necho Mapped public port {port} protocol TCP\\n' > /tmp/natpmpc",
                  "chmod +x /tmp/natpmpc",
              )

          def live_port():
              return machine.succeed(f"curl -fsS {api} | jq .listen_port").strip()

          def saved_port():
              return machine.succeed("cat /var/lib/qBittorrent/saved-port").strip()

          def block_api():
              machine.succeed("nft insert rule inet filter input tcp dport 8080 reject with tcp reset")

          unblock_api = (
              "handle=$(nft -a list chain inet filter input | grep 'dport 8080' | grep -oE '[0-9]+$')"
              " && nft delete rule inet filter input handle $handle"
          )

          machine.succeed(
              "sed 's#[^ (]*/bin/natpmpc#/tmp/natpmpc#g' /etc/protonvpn-portforward.sh > /tmp/portforward.sh",
              "grep -q /tmp/natpmpc /tmp/portforward.sh",
          )
          run = "bash /tmp/portforward.sh 2>&1"
          machine.wait_until_succeeds(f"curl -fsS {api}")
          assert live_port() == "50405", live_port()

          with subtest("an unanswered update is a failure, and the port is kept for a restart"):
              grant(47626)
              block_api()
              status, output = machine.execute(run)
              assert status != 0, output
              assert "Successfully updated" not in output, output
              assert saved_port() == "47626", saved_port()

          with subtest("the next run repairs the port once qBittorrent answers"):
              machine.succeed(unblock_api)
              assert live_port() == "50405", live_port()
              machine.succeed(run)
              assert live_port() == "47626", live_port()
              machine.wait_until_succeeds("ss -Hltn | grep -q ':47626 '", timeout=30)

          with subtest("a run with nothing to change leaves qBittorrent alone"):
              before = machine.succeed("systemctl show -P InvocationID qbittorrent")
              assert "already using" in machine.succeed(run)
              assert before == machine.succeed("systemctl show -P InvocationID qbittorrent")

          with subtest("a new port from the VPN is applied without a restart"):
              grant(51000)
              machine.succeed(run)
              assert live_port() == "51000", live_port()
              assert saved_port() == "51000", saved_port()
              assert before == machine.succeed("systemctl show -P InvocationID qbittorrent")
              rules = machine.succeed("nft list chain inet filter input")
              assert "dport 51000" in rules and "dport 47626" not in rules, rules

          with subtest("a run waits for a WebUI that is slow to answer"):
              grant(52000)
              block_api()
              machine.succeed(f"(sleep 4; {unblock_api}) >/dev/null 2>&1 &")
              machine.succeed(run)
              assert live_port() == "52000", live_port()

          with subtest("a restart picks up a port that could not be applied"):
              grant(53000)
              block_api()
              machine.fail(run)
              machine.succeed(unblock_api)
              assert live_port() == "52000", live_port()
              machine.succeed("systemctl restart qbittorrent")
              machine.wait_until_succeeds(f"curl -fsS {api}")
              assert live_port() == "53000", live_port()
        '';
      };
    };
}
