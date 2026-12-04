# PXE boot server for the garage netboot nodes (modules/netboot-node).
#
# Runs Pixiecore in proxyDHCP mode: the UDM stays the only DHCP server and
# hands out addresses as usual, and Pixiecore answers only the PXE part of a
# booting machine's DHCP request. Nothing on the router changes. Machines
# chain from their firmware PXE ROM into iPXE, then fetch the kernel and
# initrd over HTTP from this host.
#
# The k3s join token is read from `tokenFile` each time the service starts,
# so it never enters the Nix store. Write a short-lived bootstrap token there
# (on the k3s server: `k3s token create --ttl 2h`) and restart the service.
# If the file is missing the service does not start.
#
# Later the Rust machine controller replaces this with Pixiecore's API mode,
# minting a fresh token for each machine it wakes.
{ config, lib, pkgs, ... }:
let
  cfg = config.modules.netbootServer;
  build = cfg.nodeSystem.config.system.build;
  kernelFile = cfg.nodeSystem.config.system.boot.loader.kernelFile;
  baseCmdline = toString (
    [ "init=${build.toplevel}/init" ]
    ++ cfg.nodeSystem.config.boot.kernelParams
    # iPXE expands ${mac} to the MAC of the NIC it booted from.
    ++ [ "garage.bootmac=\${mac}" ]
  );

  start = pkgs.writeShellApplication {
    name = "garage-netboot-server";
    runtimeInputs = [ pkgs.pixiecore pkgs.coreutils ];
    # The cmdline is single-quoted on purpose: iPXE expands ${mac} itself.
    excludeShellChecks = [ "SC2016" ];
    text = ''
      token="$(tr -d '[:space:]' < "$CREDENTIALS_DIRECTORY/k3s-token")"
      exec pixiecore boot \
        "${build.kernel}/${kernelFile}" \
        "${build.netbootRamdisk}/initrd" \
        --cmdline '${baseCmdline} garage.k3s-token='"$token" \
        --dhcp-no-bind \
        --port ${toString cfg.httpPort} \
        --status-port ${toString cfg.httpPort} \
        ${lib.optionalString (cfg.listenAddress != null) "--listen-addr ${cfg.listenAddress}"}
    '';
  };
in
{
  options.modules.netbootServer = {
    enable = lib.mkEnableOption "Pixiecore PXE server for garage netboot nodes";

    nodeSystem = lib.mkOption {
      type = lib.types.unspecified;
      description = "The nixosSystem to serve (one that imports netboot.nix).";
    };

    tokenFile = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/garage-netboot/k3s-token";
      description = "File holding the k3s bootstrap token, read at service start.";
    };

    httpPort = lib.mkOption {
      type = lib.types.port;
      default = 8079;
      description = "Port Pixiecore serves the kernel and initrd on.";
    };

    listenAddress = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Address to listen on. null listens on all.";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open DHCP/PXE (UDP 67, 69, 4011) and the HTTP port.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.tmpfiles.rules = [ "d /var/lib/garage-netboot 0700 root root -" ];

    systemd.services.garage-netboot-server = {
      description = "Pixiecore PXE server for garage netboot nodes";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      unitConfig.ConditionPathExists = cfg.tokenFile;
      serviceConfig = {
        ExecStart = lib.getExe start;
        LoadCredential = [ "k3s-token:${cfg.tokenFile}" ];
        DynamicUser = true;
        AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" "CAP_NET_RAW" ];
        CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" "CAP_NET_RAW" ];
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    networking.firewall = lib.mkIf cfg.openFirewall {
      allowedUDPPorts = [ 67 69 4011 ];
      allowedTCPPorts = [ cfg.httpPort ];
    };
  };
}
