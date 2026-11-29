# Disk-free k3s agent that boots over the network and runs entirely from RAM.
#
# The host that uses this module also imports nixpkgs'
# installer/netboot/netboot.nix, which puts the whole closure in a squashfs
# inside the initrd, with a tmpfs root. Nothing is read from or written to a
# local disk, so a machine can be wiped, swapped or switched off at any time
# and comes back identical.
#
# Per-machine data arrives on the kernel command line, filled in by the boot
# server (modules/netboot-server) and by iPXE at boot time:
#
#   garage.bootmac=<mac>     MAC of the NIC that PXE booted (iPXE's ${mac}).
#                            The node names itself garage-<mac> and renames
#                            that NIC to `garage0`, the name Cilium attaches to.
#   garage.k3s-token=<tok>   k3s join token. /proc/cmdline is readable by any
#                            process on the node, pods included, so this must
#                            be a short-lived bootstrap token
#                            (`k3s token create --ttl 2h`), never the server
#                            token. Once joined, the agent no longer needs it.
{ config, lib, pkgs, ... }:
let
  cfg = config.modules.netbootNode;

  identity = pkgs.writeShellApplication {
    name = "garage-identity";
    runtimeInputs = [ pkgs.coreutils pkgs.gnused pkgs.systemd ];
    text = ''
      arg() { sed -n "s/.*\(^\| \)$1=\([^ ]*\).*/\2/p" /proc/cmdline; }

      mac="$(arg garage.bootmac | tr 'A-F' 'a-f')"
      if [ -n "$mac" ]; then
        name="garage-$(echo "$mac" | tr -d ':-')"
        echo "$name" > /proc/sys/kernel/hostname
        mkdir -p /run/systemd/network
        cat > /run/systemd/network/10-garage0.link <<EOF
      [Match]
      MACAddress=$mac

      [Link]
      Name=garage0
      EOF
        udevadm control --reload || true
      else
        echo "garage.bootmac missing from the kernel command line; keeping default NIC names" >&2
      fi

      install -d -m 0700 /run/garage
      token="$(arg garage.k3s-token)"
      if [ -n "$token" ]; then
        (umask 077; printf '%s' "$token" > /run/garage/k3s-token)
      else
        echo "garage.k3s-token missing from the kernel command line; k3s cannot join" >&2
      fi
    '';
  };
in
{
  options.modules.netbootNode = {
    enable = lib.mkEnableOption "RAM-only netbooted k3s agent";

    serverAddr = lib.mkOption {
      type = lib.types.str;
      description = "k3s server URL the agent joins.";
    };

    k3sPackage = lib.mkOption {
      type = lib.types.package;
      description = "k3s package. Must match the server's version.";
    };

    nodeLabels = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Labels the node registers with.";
    };

    nodeTaints = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "workload=garage:NoSchedule" ];
      description = "Taints the node registers with (key=value:Effect).";
    };

    firmwareDirs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "rtl_nic" "bnx2" "bnx2x" "tigon" "intel/ibt-*" ];
      description = ''
        linux-firmware paths (globs allowed) to ship. The full set is about
        900 MB, all of it held in RAM on a netboot node, and compute nodes
        only need what their NICs load. Intel e1000e/igb need none.
      '';
    };

    authorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "SSH keys for root, for debugging a node.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Identity has to exist before udev names the NICs and before k3s starts.
    # On a netboot the initrd never touches the network, so the NICs are
    # still down and unnamed by policy when coldplug runs here.
    systemd.services.garage-identity = {
      description = "Set node identity from the kernel command line";
      wantedBy = [ "sysinit.target" ];
      before = [ "systemd-udev-trigger.service" "sysinit.target" ];
      unitConfig.DefaultDependencies = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = lib.getExe identity;
      };
    };

    # A fixed hostname would make every node register as the same k8s node.
    networking.hostName = "";
    networking.useNetworkd = true;
    networking.useDHCP = false;
    systemd.network.networks."10-garage0" = {
      matchConfig.Name = "garage0";
      networkConfig.DHCP = "ipv4";
      # Don't take a hostname from DHCP: garage-identity already set it.
      dhcpV4Config.UseHostname = false;
    };
    # Fallback for a boot without garage.bootmac: DHCP on any wired NIC so
    # the node is still reachable over SSH.
    systemd.network.networks."99-wired" = {
      matchConfig.Type = "ether";
      networkConfig.DHCP = "ipv4";
    };

    # Cilium (kube-proxy replacement) owns packet filtering on cluster nodes.
    networking.firewall.enable = false;

    services.k3s = {
      enable = true;
      role = "agent";
      package = cfg.k3sPackage;
      inherit (cfg) serverAddr;
      tokenFile = "/run/garage/k3s-token";
      extraFlags = toString (
        [
          # CloudNativePG image volumes; matches the server's gate.
          "--kubelet-arg=feature-gates=ImageVolume=true"
        ]
        ++ lib.mapAttrsToList (k: v: "--node-label=${k}=${v}") cfg.nodeLabels
        ++ map (t: "--node-taint=${t}") cfg.nodeTaints
      );
    };
    systemd.services.k3s = {
      after = [ "garage-identity.service" "network-online.target" ];
      wants = [ "network-online.target" ];
      requires = [ "garage-identity.service" ];
      unitConfig.ConditionPathExists = "/run/garage/k3s-token";
    };

    # Cilium L7LB (Gateway API / Ingress) needs these to deliver
    # TPROXY-redirected packets to envoy (as on home-k8s-server-1).
    boot.kernel.sysctl = {
      "net.ipv4.conf.all.accept_local" = 1;
      "net.ipv4.conf.all.route_localnet" = 1;
    };
    # No NFS client: nfs-utils brings a 130 MB Python into RAM, and the NFS
    # volumes (Jellyfin media) are pinned to master-1's storage NIC anyway.

    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        PermitRootLogin = "prohibit-password";
      };
    };
    users.users.root.openssh.authorizedKeys.keys = cfg.authorizedKeys;

    # Only the NIC firmware listed in firmwareDirs, plus CPU microcode.
    hardware.enableRedistributableFirmware = lib.mkForce false;
    hardware.firmware = [
      (pkgs.runCommand "netboot-node-firmware" { } ''
        mkdir -p $out/lib/firmware
        cd ${pkgs.linux-firmware}/lib/firmware
        for p in ${lib.escapeShellArgs cfg.firmwareDirs}; do
          for f in $p; do
            [ -e "$f" ] || continue
            mkdir -p "$out/lib/firmware/$(dirname "$f")"
            cp -a "$f" "$out/lib/firmware/$(dirname "$f")/"
          done
        done
      '')
    ];
    hardware.cpu.intel.updateMicrocode = true;
    hardware.cpu.amd.updateMicrocode = true;

    # The image is never switched in place (a new image means a reboot),
    # so drop switch-to-configuration and the Perl user scripts.
    system.switch.enable = false;
    services.userborn.enable = true;

    # Everything lives in RAM, so keep the image small and logs bounded.
    documentation.enable = false;
    services.journald.settings.Journal.SystemMaxUse = "64M";
    nix.enable = false;
  };
}
