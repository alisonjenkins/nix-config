{ config, lib, pkgs, ... }:
# Long-lived VMs under cloud-hypervisor, one hardened systemd unit each.
#
# Why this exists: QEMU's large C device model is where most of the
# hypervisor's CVEs come from. cloud-hypervisor is a small Rust VMM (rust-vmm)
# that still has what these VMs need: UEFI or direct-kernel boot, multiqueue
# virtio-net on a tap, virtio-blk, VFIO passthrough, a balloon, a watchdog and
# a serial console on a socket. See docs/cloud-hypervisor-vms.md.
#
# Per VM this module renders:
#   - systemd-networkd tap netdevs (owned by the VMM user, multiqueue,
#     vnet_hdr) enslaved to the named bridge, so the VMM needs no
#     CAP_NET_ADMIN;
#   - cloud-hypervisor-<name>.service, running unprivileged with seccomp,
#     Landlock and systemd sandboxing. Stop sends an ACPI power button and
#     waits for the guest to power off before systemd kills anything;
#   - a serial console on a unix socket: `cloud-hypervisor-console <name>`.
#
# VFIO: list PCI addresses in `pciDevices`. Binding them to vfio-pci stays
# with modules.vfioIsolate (one vfio-pci.ids parameter per host). Before
# start, a root pre-start check fails with a clear message if a device is not
# bound to vfio-pci, then hands its /dev/vfio group to the VMM user.
let
  cfg = config.modules.cloudHypervisorVms;
  inherit (lib) mkOption mkEnableOption types;

  enabledVms = lib.filterAttrs (_: vm: vm.enable) cfg.vms;

  runDir = name: "/run/cloud-hypervisor/${name}";
  apiSocket = name: "${runDir name}/api.sock";
  serialSocket = name: "${runDir name}/serial.sock";

  onOff = b: if b then "on" else "off";
  # cloud-hypervisor's "key=value,key=value" device syntax.
  kv = attrs: lib.concatStringsSep ","
    (lib.mapAttrsToList (k: v: "${k}=${toString v}")
      (lib.filterAttrs (_: v: v != null) attrs));

  diskOpts = { config, ... }: {
    options = {
      path = mkOption {
        type = types.str;
        example = "/var/lib/cloud-hypervisor/download-server-1.raw";
        description = "Disk image or block device on the host.";
      };
      imageType = mkOption {
        type = types.enum [ "raw" "qcow2" ];
        default = "raw";
        description = ''
          Image format. Set explicitly so a raw image is never probed as
          another format (a guest could otherwise write a qcow2 header into
          its own raw disk and have the host follow its backing file).
        '';
      };
      readOnly = mkOption { type = types.bool; default = false; };
      direct = mkOption {
        type = types.bool;
        default = true;
        description = "O_DIRECT: bypass the host page cache (like libvirt cache=none).";
      };
      numQueues = mkOption {
        type = types.nullOr types.ints.positive;
        default = null;
        description = "virtio-blk queues. null leaves cloud-hypervisor's default (1).";
      };
      serial = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Serial number shown to the guest (/dev/disk/by-id).";
      };
    };
  };

  nicOpts = { config, ... }: {
    options = {
      tap = mkOption {
        type = types.strMatching "[a-zA-Z0-9_-]{1,15}";
        example = "vm-dl-lan";
        description = "Host tap name (at most 15 characters).";
      };
      mac = mkOption {
        type = types.strMatching "([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}";
        description = "Guest MAC. Keep it stable: DHCP reservations and guest NIC naming key on it.";
      };
      bridge = mkOption {
        type = types.str;
        example = "br0";
        description = "Host bridge to enslave the tap to.";
      };
      mtu = mkOption {
        type = types.nullOr types.ints.positive;
        default = null;
        description = "Tap MTU. Must match the bridge for jumbo frames. The guest sets its own MTU.";
      };
      numQueues = mkOption {
        type = types.nullOr types.ints.positive;
        default = null;
        description = ''
          virtio-net queues (RX+TX, so even). null means 2 per vCPU, as libvirt
          `queues=<vcpus>` did.
        '';
      };
    };
  };

  vmOpts = { name, config, ... }: {
    options = {
      enable = mkEnableOption "this VM" // { default = true; };

      autostart = mkOption {
        type = types.bool;
        default = true;
        description = "Start at boot. false leaves the unit defined but stopped.";
      };

      vcpus = mkOption { type = types.ints.positive; };

      memoryMiB = mkOption { type = types.ints.positive; };

      hugepages = mkOption {
        type = types.bool;
        default = false;
        description = "Back guest RAM with hugepages (they must be reserved on the host).";
      };

      balloon = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = ''
            virtio-balloon, starting deflated. free_page_reporting hands pages
            the guest frees back to the host, as libvirt's memballoon did.
            Must be off for VFIO guests (pinned memory cannot be returned).
          '';
        };
        deflateOnOom = mkOption { type = types.bool; default = true; };
        freePageReporting = mkOption { type = types.bool; default = true; };
      };

      firmware = mkOption {
        type = types.nullOr types.path;
        default = "${pkgs.OVMF-cloud-hypervisor.fd}/FV/CLOUDHV.fd";
        defaultText = lib.literalExpression ''"''${pkgs.OVMF-cloud-hypervisor.fd}/FV/CLOUDHV.fd"'';
        description = ''
          UEFI firmware. The guest boots its own disk (systemd-boot, GRUB), so
          the guest's NixOS config and deploy-rs work as on any machine. Set to
          null and set `kernel` for direct kernel boot instead.
        '';
      };

      kernel = mkOption {
        type = types.nullOr (types.submodule {
          options = {
            image = mkOption {
              type = types.path;
              description = "Uncompressed ELF kernel, e.g. \"\${kernel.dev}/vmlinux\".";
            };
            initrd = mkOption { type = types.nullOr types.path; default = null; };
            cmdline = mkOption { type = types.str; default = "console=ttyS0"; };
          };
        });
        default = null;
        description = "Direct kernel boot. Only when `firmware` is null.";
      };

      disks = mkOption { type = types.listOf (types.submodule diskOpts); default = [ ]; };

      nics = mkOption { type = types.listOf (types.submodule nicOpts); default = [ ]; };

      pciDevices = mkOption {
        type = types.listOf (types.strMatching "[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\\.[0-7]");
        default = [ ];
        example = [ "0000:c3:00.0" ];
        description = ''
          Host PCI addresses to pass through with VFIO. Each must already be
          bound to vfio-pci (modules.vfioIsolate). All functions in an IOMMU
          group must be listed or bound to vfio-pci.
        '';
      };

      watchdog = mkOption {
        type = types.bool;
        default = true;
        description = ''
          virtio-watchdog. The VMM resets the guest if the guest's watchdog
          daemon (systemd's RuntimeWatchdogSec) stops petting it.
        '';
      };

      landlock = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Confine the VMM with Landlock to the paths in its own config (disks,
          firmware, sockets, devices). Adds a second wall behind seccomp.
        '';
      };

      shutdownTimeoutSec = mkOption {
        type = types.ints.positive;
        default = 180;
        description = ''
          How long stop waits for the guest to power off after the ACPI power
          button before systemd kills the VMM. Long enough for databases and
          torrent clients to flush.
        '';
      };

      extraArgs = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Extra cloud-hypervisor arguments.";
      };
    };
  };

  vmArgs = name: vm:
    [
      "--api-socket" "path=${apiSocket name}"
      "--cpus" "boot=${toString vm.vcpus}"
      "--memory" (kv {
        size = "${toString vm.memoryMiB}M";
        hugepages = if vm.hugepages then "on" else null;
      })
      "--serial" "socket=${serialSocket name}"
      "--console" "off"
      "--seccomp" "true"
    ]
    ++ (if vm.firmware != null
        then [ "--firmware" "${vm.firmware}" ]
        else [ "--kernel" "${vm.kernel.image}" "--cmdline" vm.kernel.cmdline ]
          ++ lib.optionals (vm.kernel.initrd != null) [ "--initramfs" "${vm.kernel.initrd}" ])
    ++ lib.optionals vm.landlock [ "--landlock" ]
    ++ lib.optionals vm.watchdog [ "--watchdog" ]
    ++ lib.optionals vm.balloon.enable [
      "--balloon"
      (kv {
        size = "0";
        deflate_on_oom = onOff vm.balloon.deflateOnOom;
        free_page_reporting = onOff vm.balloon.freePageReporting;
      })
    ]
    ++ lib.optionals (vm.disks != [ ]) ([ "--disk" ] ++ map (d: kv {
      inherit (d) path serial;
      image_type = d.imageType;
      readonly = onOff d.readOnly;
      direct = onOff d.direct;
      num_queues = d.numQueues;
    }) vm.disks)
    ++ lib.optionals (vm.nics != [ ]) ([ "--net" ] ++ map (n: kv {
      inherit (n) tap mac;
      num_queues = if n.numQueues != null then n.numQueues else 2 * vm.vcpus;
    }) vm.nics)
    ++ lib.optionals (vm.pciDevices != [ ]) ([ "--device" ]
      ++ map (addr: "path=/sys/bus/pci/devices/${addr}/") vm.pciDevices)
    ++ vm.extraArgs;

  # Root pre-start: check each passthrough device is on vfio-pci and give its
  # IOMMU group to the VMM user. Fails with the fix in the message.
  vfioPrepare = name: vm: pkgs.writeShellScript "cloud-hypervisor-${name}-vfio" ''
    set -euo pipefail
    for addr in ${lib.escapeShellArgs vm.pciDevices}; do
      dev=/sys/bus/pci/devices/$addr
      if [ ! -e "$dev" ]; then
        echo "cloud-hypervisor-${name}: PCI device $addr is not present on this host. Check lspci and the VM's pciDevices." >&2
        exit 1
      fi
      driver=$(basename "$(readlink "$dev/driver" 2>/dev/null || echo none)")
      if [ "$driver" != vfio-pci ]; then
        echo "cloud-hypervisor-${name}: $addr is bound to '$driver', not vfio-pci. Add its vendor:device ID to modules.vfioIsolate.pciIds and reboot." >&2
        exit 1
      fi
      group=$(basename "$(readlink "$dev/iommu_group")")
      ${pkgs.coreutils}/bin/chown ${cfg.user}:${cfg.group} "/dev/vfio/$group"
    done
  '';

  # ExecStop: ACPI power button, then wait for the VMM to exit (it exits when
  # the guest powers off). systemd kills it only after TimeoutStopSec.
  stopScript = name: vm: pkgs.writeShellScript "cloud-hypervisor-${name}-stop" ''
    set -u
    pid=''${MAINPID:-}
    if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
      exit 0
    fi
    if ! ${cfg.package}/bin/ch-remote --api-socket ${apiSocket name} power-button; then
      echo "cloud-hypervisor-${name}: power-button request failed; systemd will SIGTERM the VMM" >&2
      exit 0
    fi
    echo "cloud-hypervisor-${name}: power button sent; waiting up to ${toString vm.shutdownTimeoutSec}s for the guest to power off"
    for _ in $(${pkgs.coreutils}/bin/seq ${toString vm.shutdownTimeoutSec}); do
      kill -0 "$pid" 2>/dev/null || { echo "cloud-hypervisor-${name}: guest powered off"; exit 0; }
      sleep 1
    done
    echo "cloud-hypervisor-${name}: guest did not power off within ${toString vm.shutdownTimeoutSec}s; killing the VMM" >&2
  '';

  consoleScript = pkgs.writeShellScriptBin "cloud-hypervisor-console" ''
    set -euo pipefail
    if [ $# -ne 1 ]; then
      echo "usage: cloud-hypervisor-console <vm>   (detach: Ctrl-])" >&2
      echo "VMs: ${lib.concatStringsSep " " (lib.attrNames enabledVms)}" >&2
      exit 2
    fi
    sock=/run/cloud-hypervisor/$1/serial.sock
    if [ ! -S "$sock" ]; then
      echo "No serial socket at $sock. Is cloud-hypervisor-$1.service running?" >&2
      exit 1
    fi
    if [ -t 0 ]; then
      # Interactive: raw terminal, Ctrl-] (0x1d) detaches.
      echo "Connected to $1's serial console. Detach with Ctrl-]." >&2
      exec ${pkgs.socat}/bin/socat -,raw,echo=0,escape=0x1d "UNIX-CONNECT:$sock"
    fi
    # Piped (scripts, tests): raw/echo need a tty, so plain stdio.
    exec ${pkgs.socat}/bin/socat - "UNIX-CONNECT:$sock"
  '';
in
{
  options.modules.cloudHypervisorVms = {
    enable = mkEnableOption "VMs run by cloud-hypervisor, one hardened systemd unit each";

    package = lib.mkPackageOption pkgs "cloud-hypervisor" { };

    user = mkOption {
      type = types.str;
      default = "cloud-hypervisor";
      description = "Unprivileged user every VMM runs as.";
    };

    group = mkOption { type = types.str; default = "cloud-hypervisor"; };

    stateDir = mkOption {
      type = types.str;
      default = "/var/lib/cloud-hypervisor";
      description = "Where disk images live. The only host path the VMMs may write.";
    };

    vms = mkOption {
      type = types.attrsOf (types.submodule vmOpts);
      default = { };
      description = "VMs keyed by name. The unit is cloud-hypervisor-<name>.service.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = lib.flatten (lib.mapAttrsToList (name: vm: [
      {
        assertion = (vm.firmware == null) != (vm.kernel == null);
        message = "modules.cloudHypervisorVms.vms.${name}: set exactly one of firmware and kernel.";
      }
      {
        assertion = vm.pciDevices == [ ] || !vm.balloon.enable;
        message = "modules.cloudHypervisorVms.vms.${name}: disable balloon with pciDevices; VFIO pins all guest memory.";
      }
      {
        assertion = lib.all (n: n.numQueues == null || lib.mod n.numQueues 2 == 0) vm.nics;
        message = "modules.cloudHypervisorVms.vms.${name}: nics.*.numQueues must be even (one RX and one TX per pair).";
      }
      {
        assertion = config.systemd.network.enable;
        message = "modules.cloudHypervisorVms: taps are created by systemd-networkd; set systemd.network.enable.";
      }
    ]) enabledVms)
    ++ [
      {
        assertion = let taps = lib.concatMap (vm: map (n: n.tap) vm.nics) (lib.attrValues enabledVms);
          in lib.length taps == lib.length (lib.unique taps);
        message = "modules.cloudHypervisorVms: tap names must be unique across VMs.";
      }
    ];

    users.users.${cfg.user} = {
      isSystemUser = true;
      group = cfg.group;
      extraGroups = [ "kvm" ];
    };
    users.groups.${cfg.group} = { };

    environment.systemPackages = [ cfg.package consoleScript ];

    systemd.tmpfiles.rules = [
      "d ${cfg.stateDir} 0750 ${cfg.user} ${cfg.group} -"
    ];

    # Persistent taps owned by the VMM user: it can attach without
    # CAP_NET_ADMIN, and networkd re-enslaves them to the bridge if recreated.
    systemd.network.netdevs = lib.listToAttrs (lib.concatLists (lib.mapAttrsToList (_: vm:
      map (n: lib.nameValuePair "50-${n.tap}" {
        netdevConfig = {
          Kind = "tap";
          Name = n.tap;
        } // lib.optionalAttrs (n.mtu != null) { MTUBytes = toString n.mtu; };
        tapConfig = {
          User = cfg.user;
          Group = cfg.group;
          MultiQueue = true;
          VNetHeader = true;
        };
      }) vm.nics) enabledVms));

    systemd.network.networks = lib.listToAttrs (lib.concatLists (lib.mapAttrsToList (_: vm:
      map (n: lib.nameValuePair "50-${n.tap}" {
        matchConfig.Name = n.tap;
        networkConfig = {
          Bridge = n.bridge;
          ConfigureWithoutCarrier = true;
          LinkLocalAddressing = "no";
        };
        # A stopped VM has no carrier; it must not hold up the host's boot.
        linkConfig = {
          RequiredForOnline = "no";
        } // lib.optionalAttrs (n.mtu != null) { MTUBytes = toString n.mtu; };
      }) vm.nics) enabledVms));

    systemd.services = lib.mapAttrs' (name: vm: lib.nameValuePair "cloud-hypervisor-${name}" {
      description = "cloud-hypervisor VM ${name}";
      wantedBy = lib.optional vm.autostart "multi-user.target";
      after = [ "network.target" "systemd-networkd.service" ];
      wants = [ "systemd-networkd.service" ];
      # Restarting the VMM reboots the guest. Config changes apply at the
      # next manual restart, never silently on a host switch.
      restartIfChanged = false;
      stopIfChanged = false;

      preStart = ''
        missing=""
        for tap in ${lib.escapeShellArgs (map (n: n.tap) vm.nics)}; do
          [ -e "/sys/class/net/$tap" ] || missing="$missing $tap"
        done
        if [ -n "$missing" ]; then
          echo "cloud-hypervisor-${name}: tap(s)$missing missing. Check systemd-networkd and 'networkctl status'." >&2
          exit 1
        fi
        for disk in ${lib.escapeShellArgs (map (d: d.path) vm.disks)}; do
          if [ ! -e "$disk" ]; then
            echo "cloud-hypervisor-${name}: disk $disk does not exist." >&2
            exit 1
          fi
        done
        rm -f ${apiSocket name} ${serialSocket name}
      '';

      serviceConfig = {
        Type = "simple";
        ExecStartPre = lib.optional (vm.pciDevices != [ ]) "+${vfioPrepare name vm}";
        ExecStart = lib.escapeShellArgs ([ "${cfg.package}/bin/cloud-hypervisor" ] ++ vmArgs name vm);
        ExecStop = "${stopScript name vm}";
        TimeoutStopSec = vm.shutdownTimeoutSec + 30;
        KillMode = "mixed";
        Restart = "on-failure";
        RestartSec = "10s";

        User = cfg.user;
        Group = cfg.group;
        SupplementaryGroups = [ "kvm" ];
        RuntimeDirectory = "cloud-hypervisor/${name}";
        RuntimeDirectoryMode = "0750";
        # VFIO maps all guest memory; harmless for the others.
        LimitMEMLOCK = "infinity";
        LimitNOFILE = 65536;

        # Sandboxing. The VMM needs /dev/kvm, /dev/net/tun, VFIO groups and
        # its disks; nothing else.
        DevicePolicy = "closed";
        DeviceAllow = [ "/dev/kvm rw" "/dev/net/tun rw" ]
          ++ lib.optionals (vm.pciDevices != [ ]) [ "/dev/vfio/vfio rw" "char-vfio rw" ];
        CapabilityBoundingSet = "";
        AmbientCapabilities = "";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ cfg.stateDir ]
          ++ lib.filter (p: !(lib.hasPrefix "${cfg.stateDir}/" p))
            (map (d: d.path) (lib.filter (d: !d.readOnly) vm.disks));
        ProtectHome = true;
        PrivateTmp = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        ProtectProc = "invisible";
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        SystemCallArchitectures = "native";
        # AF_INET/AF_INET6: tap ioctls go through an inet socket. AF_NETLINK:
        # interface lookups. AF_UNIX: API and serial sockets.
        RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" "AF_NETLINK" ];
        UMask = "0077";
      };
    }) enabledVms;
  };
}
