{ inputs, self, ... }:
let
  system = "x86_64-linux";
  lib = inputs.nixpkgs.lib;
in {
  flake.nixosConfigurations.home-kvm-hypervisor-1 = lib.nixosSystem {
    specialArgs = {
      username = "ali";
      inherit inputs;
      inherit (self) outputs;
    };
    modules = [
      { nixpkgs.hostPlatform = system; }

      # Custom modules via flake outputs
      self.nixosModules.locale
      self.nixosModules.base
      self.nixosModules.nohang
      self.nixosModules.servers
      self.nixosModules.libvirtd
      self.nixosModules.cloud-hypervisor-vms
      self.nixosModules.initrd-ssh
      self.nixosModules.vfio-isolate
      self.nixosModules.home-kvm-hypervisor-1-hardware
      self.nixosModules.home-kvm-hypervisor-1-disko-config

      # External flake modules
      inputs.disko.nixosModules.disko
      inputs.nixvirt.nixosModules.default
      inputs.sops-nix.nixosModules.sops

      # Host-specific configuration
      ({ config, inputs, lib, outputs, pkgs, ... }: {
        modules.nohang = {
          enable = true;
          extraProtectedProcesses = [ "libvirtd" "qemu-system-x86_64" "cloud-hypervisor" ];
        };
        modules.base = {
          enable = true;
          bootLoader = "grub";
        };
        modules.libvirtd.enable = true;
        # Remote LUKS unlock on port 2222, on br0 at the homeLan address so
        # it needs neither DHCP nor DNS. Unlock this host first: the VMs
        # only start once it is up.
        modules.initrd-ssh = {
          enable = true;
          authorizedKeys = [ outputs.lib.sshKeys.primary ];
          hostKeyComment = "home-kvm-hypervisor-1-initrd";
          hostKeyPath = "/etc/secrets/initrd/ssh_host_ed25519_key";
          network = {
            matchConfig.Name = "br0";
            address = "${outputs.lib.homeLan.hosts.home-kvm-hypervisor-1.ip}/${toString outputs.lib.homeLan.prefixLength}";
            inherit (outputs.lib.homeLan) gateway;
          };
        };
        # Server profile; see ADR 0057.
        modules.kernelTuning.profiles = [ "hardened-server" ];
        modules.locale.enable = true;

        # VFIO passthrough device isolation. Single source of truth for every
        # `vfio-pci.ids` binding on this host (the kernel honours only the last
        # such cmdline param, so they MUST live in one place):
        #   1000:0097            — SAS3008 HBA → home-storage-server-1
        #   1002:7550 / 1002:ab40 — RX 9070 (Navi 48 VGA + HDMI-audio) →
        #                           home-k8s-master-1 for VAAPI transcode.
        # The 9070 IDs were verified with `lspci -nn` on 2026-10-11 (vfio-pci
        # owns both functions). Binding an absent device is a no-op.
        modules.vfioIsolate = {
          enable = true;
          pciIds = [ "1000:0097" "1002:7550" "1002:ab40" ];
          blacklistDrivers = [ "amdgpu" ];
        };

        # Cap nix build parallelism well below the 64 hardware threads: base
        # sets max-jobs=auto / cores=0, which lets a rebuild schedule up to
        # 64 concurrent builds each with unbounded make -j, starving the
        # running VMs' vCPU threads. 4 jobs x 8 cores ~= half the machine.
        nix.settings = {
          max-jobs = lib.mkForce 4;
          cores = lib.mkForce 8;
        };
        modules.servers = {
          enable = true;
          prometheus.smartctlExporter.enable = true;
          prometheus.libvirtExporter.enable = true;
          lokiPush.enable = true;
        };

        # The exporter's transient user fails polkit on the read-write socket
        # (org.libvirt.unix.manage), so every scrape failed and libvirt_up read 0.
        # The read-only socket needs no polkit and is all the metrics need.
        services.prometheus.exporters.libvirt.libvirtUri = "qemu:///system?socket=/run/libvirt/libvirt-sock-ro";

        # Silence mdadm warning: mdmon needs MAILADDR or PROGRAM set or it
         # crashes. Local root mail is enough — we don't have an MTA configured.
        boot.swraid.mdadmConf = ''
          MAILADDR root
        '';

        # Upstream prometheus-libvirt-exporter (2.3.3) lacks meta.mainProgram
        # in our pinned nixpkgs (already added in nixos-unstable HEAD). Local
        # override silences the getExe warning until the next nixpkgs bump.
        nixpkgs.overlays = [
          (_final: prev: {
            prometheus-libvirt-exporter = prev.prometheus-libvirt-exporter.overrideAttrs (old: {
              # 2.3.3 (latest Tinkoff tag) calls pool.Refresh per scrape; the
              # read-only socket forbids it, the error aborts the scrape and
              # libvirt_up reads 0. GetInfo works read-only without it.
              postPatch = (old.postPatch or "") + ''
                substituteInPlace libvirt_exporter.go \
                  --replace-fail 'err := pool.Refresh(0)' 'var err error'
              '';
              meta = (old.meta or { }) // { mainProgram = "libvirt-exporter"; };
            });
          })
        ];

        boot = {
          kernelPackages = pkgs.linuxPackages_latest;

          # This board boots GRUB purely via the EFI removable/fallback path
          # (\EFI\BOOT\BOOTX64.EFI on each RAID1 ESP member); there is no
          # persistent "nixos" NVRAM boot entry. The firmware rejects
          # efibootmgr NVRAM writes ("Operation not permitted"), so the base
          # module's canTouchEfiVariables=true made every deploy's grub-install
          # exit non-zero even though grub.cfg updated fine. Install as
          # removable and stop touching EFI variables to match reality.
          loader = {
            efi.canTouchEfiVariables = lib.mkForce false;
            grub.efiInstallAsRemovable = lib.mkForce true;
          };

          kernelParams = [
            # vfio-pci.ids (SAS3008 1000:0097 + RX 9070 1002:7550/ab40) and
            # amd_iommu=on are emitted by modules.vfioIsolate above — prevents
            # mpt3sas/amdgpu from claiming the passthrough devices.
            # Console/LUKS prompt renders via the ROMED8-2T's ASPEED BMC
            # (ast/simpledrm); no host-owned discrete GPU.
            # Identity-map DMA for host-owned devices (X550 ixgbe, OS NVMe):
            # with the IOMMU enabled for VFIO, host devices otherwise pay full
            # DMA remapping on every transfer. Passthrough domains keep their
            # own translation — does not affect the HBA passthrough.
            "iommu=pt"
            "systemd.gpt_auto=no"
          ];

          kernel = {
            sysctl = {
              "net.ipv4.conf.all.forwarding" = true;
              "net.ipv6.conf.all.forwarding" = true;

              # Bound dirty page-cache in bytes, not the default ratios: dirty_ratio=20
              # on a 251 GiB host lets tens of GiB pile up before a writer blocks,
              # and only ~22 GiB is unpinned. Bytes and ratio are mutually exclusive,
              # so the base ratios MUST be forced to 0.
              "vm.dirty_bytes" = 1073741824;            # 1 GiB
              "vm.dirty_background_bytes" = 268435456;  # 256 MiB
              "vm.dirty_ratio" = lib.mkForce 0;
              "vm.dirty_background_ratio" = lib.mkForce 0;

              # Push cold anonymous pages into zram. Only download-server-1 (8 GiB)
              # and host daemons can swap; k8s-master and storage are mlock'd pinned.
              "vm.swappiness" = 100;
            };
          };

          initrd = {
            availableKernelModules = [
              "ixgbe"
              "bridge"
            ];
            # The initrd builds the same br0 as stage 2, with the same pinned
            # MAC, so .10 keeps one MAC from unlock prompt to running host and
            # only the cabled ixgbe port carries it.
            systemd.network = {
              netdevs."20-br0".netdevConfig = config.systemd.network.netdevs."20-br0".netdevConfig;
              networks."30-lan-uplink" = {
                inherit (config.systemd.network.networks."30-lan-uplink") matchConfig networkConfig linkConfig;
              };
            };
            # Bypass kernel workqueues for dm-crypt — significant
            # NVMe I/O improvement on a CPU with hardware AES (the
            # actual crypto is near-free; the workqueue latency
            # was dominating). Runtime-only, applies on next boot.
            luks.devices.os_raid1_crypt.crypttabExtraOpts = [
              "no-read-workqueue"
              "no-write-workqueue"
            ];
          };
        };

        # This host is on 24/7 hosting passthrough VMs, so idle draw dominates
        # its power bill. schedutil ramps with load instead of pinning a fixed
        # frequency, so burst workloads (transcode, storage IOPS) still get
        # full clock — unlike "powersave", which would cap every core at its
        # minimum P-state regardless of load.
        powerManagement.cpuFreqGovernor = "schedutil";

        # Deliberately NOT running `powertop --auto-tune`: it is a blanket
        # tool and PCIe ASPM lives in the link's config space, not the bound
        # driver, so it would still land on VFIO-unbound passthrough links —
        # the SAS3008 HBA has documented ASPM-triggered SCSI resets, and
        # Intel's own tuning guide says disable ASPM on latency-sensitive
        # NICs (this host's ixgbe carries the storage-VM's NFS traffic). It
        # would also re-tune the boot NVMe's power states, fighting the
        # `no-read/write-workqueue` latency tuning already applied above via
        # crypttabExtraOpts. USB autosuspend, the one tunable auto-tune
        # would apply without touching PCIe/storage link power, is already
        # this kernel's default (verified: /sys/module/usbcore/parameters/
        # autosuspend reads 2 with no cmdline override) — nothing to add.

        console.keyMap = "us";

        environment = {
          pathsToLink = [ "/share/zsh" ];

          # 2 TB NVMe for home-k8s-master-1's build scratch (and, later, CSI
          # cache volumes). LUKS on a GPT partition named k8s-master-1-data, so
          # this needs no drive serial. The keyfile lives on this host's own
          # encrypted root, so it opens after the usual remote unlock with no
          # second prompt. nofail: a missing or broken drive must not drop the
          # host into emergency mode; only the master-1 domain fails to start.
          # The VG on top (k8s_master_1_data) holds one LV per guest disk.
          # Setup steps: docs/home-k8s-master-1-build-disk.md.
          etc."crypttab".text = ''
            # <name>                  <device>                                    <key>                            <options>
            k8s_master_1_data_crypt   /dev/disk/by-partlabel/k8s-master-1-data    /etc/luks/k8s-master-1-data.key  luks,discard,no-read-workqueue,no-write-workqueue,nofail
          '';

          variables = {
            PATH = [
              "\${HOME}/.local/bin"
              "\${HOME}/.config/rofi/scripts"
            ];
          };
        };

        networking = {
          hostName = "home-kvm-hypervisor-1";
          networkmanager.enable = lib.mkForce false;
          useDHCP = false;

          firewall = {
            allowedTCPPorts = [
              22 # SSH over LAN and tailnet
            ];
          };
        };

        programs = {
          zsh.enable = true;
        };

        time = {
          timeZone = "Europe/London";
        };

        users.users.ali = {
          isNormalUser = true;
          description = "Alison Jenkins";
          initialPassword = "initPw!";
          extraGroups = [ "docker" "libvirtd" "wheel" ];
          openssh.authorizedKeys.keys = [ outputs.lib.sshKeys.primary ];
        };

        security = {
          sudo = {
            wheelNeedsPassword = lib.mkForce false;
          };
        };

        system.stateVersion = "24.05";

        systemd = {
          # The drive opens late (nofail). wants, not requires: without the
          # drive this gives up at the device timeout and the other VMs start.
          services.nixvirt = let
            lvUnits = [ "dev-k8s_master_1_data-nix\\x2dbuilds.device" ];
          in {
            wants = lvUnits;
            after = lvUnits;
          };

          # Sparse qcow2 for home-k8s-master-1's /nix (vdc, serial nix-store).
          # The nix-builds disk above only took build scratch; finished build
          # outputs still landed in /nix/store on master-1's root, and the
          # daily build-desktops job adds 60-75 GB there in 15-30 min, which
          # tainted the node and evicted pods every day from 2026-12-07 to
          # 2026-12-12. 300G covers one such run plus nix's 50/100 GiB
          # min-free/max-free headroom. Sparse: only grows as /nix uses it.
          # Created once, before NixVirt starts the domain; never resized or
          # replaced here. Migration: docs/home-k8s-master-1-nix-disk.md.
          services.home-k8s-master-1-nix-store-image = {
            description = "Create home-k8s-master-1 /nix image";
            wantedBy = [ "multi-user.target" ];
            before = [ "nixvirt.service" ];
            requiredBy = [ "nixvirt.service" ];
            unitConfig.ConditionPathExists = "!/var/lib/libvirt/images/home-k8s-master-1-nix-store.qcow2";
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
            };
            script = ''
              ${pkgs.qemu-utils}/bin/qemu-img create -f qcow2 \
                /var/lib/libvirt/images/home-k8s-master-1-nix-store.qcow2 300G
            '';
          };

          network = {
            enable = true;

            netdevs = {
              "20-br0" = {
                netdevConfig = {
                  Kind = "bridge";
                  Name = "br0";
                  # The UniFi DHCP reservation keys on this MAC.
                  MACAddress = outputs.lib.homeLan.hosts.home-kvm-hypervisor-1.mac;
                };
              };

              # Isolated, host-only L2 bridge carrying the jumbo (MTU 9000)
              # storage network between download-server-1 and home-storage-server-1.
              # No physical uplink and no host IP — pure guest<->guest fast path so
              # the NFS data traffic stays off br0 (which must remain MTU 1500 for
              # the LAN). Guests attach a second virtio NIC to this bridge.
              "21-br-storage" = {
                netdevConfig = {
                  Kind = "bridge";
                  Name = "br-storage";
                  # Born jumbo: without this the bridge MTU tracks the lowest
                  # member and briefly flaps 1500 while guests attach.
                  MTUBytes = "9000";
                };
              };
            };

            networks = {
              # Match the LAN uplink by driver, not interface name, so this
              # survived the EPYC/ROMED8-2T board swap. ixgbe now matches FOUR
              # ports (2x onboard X550 + 2x discrete X520 destined for the
              # firewall VM); only the cabled LAN port gets carrier and
              # actually joins br0. RequiredForOnline must be "no": a
              # carrier-less matched port never reaches "enslaved", so
              # "enslaved" here makes wait-online block on the three uncabled
              # ports. Host readiness is gated by "40-br0" routable instead.
              # TODO(firewall VM): replace the driver match with
              # matchConfig.PermanentMACAddress of the LAN port so the
              # WAN/passthrough ports never enslave to br0 (L2-loop guard —
              # br0 runs no STP).
              "30-lan-uplink" = {
                matchConfig.Driver = "ixgbe";
                networkConfig = {
                  Bridge = "br0";
                };
                linkConfig = {
                  RequiredForOnline = "no";
                };
              };

              "40-br0" = {
                DHCP = "yes";
                matchConfig.Name = "br0";
                bridgeConfig = {};
                dhcpV4Config = { UseDNS = true; UseRoutes = true; };
                linkConfig = {
                  RequiredForOnline = "routable";
                };
              };

              # br-storage carries no host IP; force MTU 9000 and let it come up
              # without a carrier (members appear only when guests boot). Not
              # required for boot-online so a guest-down state never blocks the host.
              "41-br-storage" = {
                matchConfig.Name = "br-storage";
                networkConfig = {
                  ConfigureWithoutCarrier = true;
                  LinkLocalAddressing = "no";
                };
                linkConfig = {
                  MTUBytes = "9000";
                  RequiredForOnline = "no";
                };
              };
            };
          };
        };

        # VMs under cloud-hypervisor (ADR 0071, docs/cloud-hypervisor-vms.md).
        # Same MACs, vCPUs, memory and queue counts as the libvirt domain they
        # replace. The disk is the libvirt qcow2 converted to raw.
        modules.cloudHypervisorVms = {
          enable = true;
          vms.download-server-1 = {
            vcpus = 6;
            memoryMiB = 8192;
            disks = [ {
              path = "/var/lib/cloud-hypervisor/download-server-1.raw";
              numQueues = 4;
            } ];
            nics = [
              {
                tap = "vm-dl-lan";
                inherit (outputs.lib.homeLan.hosts.download-server-1) mac;
                bridge = "br0";
              }
              {
                # Jumbo storage network to home-storage-server-1 (NFS).
                # Must match storageMac in download-server-1's config, which
                # names this NIC stor0 by MAC.
                tap = "vm-dl-stor";
                mac = "52:54:00:0a:29:40";
                bridge = "br-storage";
                mtu = 9000;
              }
            ];
          };
        };

        virtualisation = {
          # libvirt, QEMU and friends come from modules/libvirtd, which takes
          # them all from pkgs.virtStack (overlays/default.nix).
          libvirt = {
            enable = true;

            connections = {
              "qemu:///system" = {
                domains = [
                  {
                    # Moved to cloud-hypervisor (modules.cloudHypervisorVms
                    # below, ADR 0071). Kept defined but stopped for rollback:
                    # stop cloud-hypervisor-download-server-1, set this true,
                    # deploy. Remove once the new VM has run for a week.
                    active = false;
                    definition = pkgs.writeText "download-server-1.xml" (import (self + "/libvirtd/home-kvm-hypervisor-1/domains/download-server-1.xml.nix") {inherit pkgs;});
                  }
                  {
                    # Re-enabled after the board swap. Passes through the SAS3008 HBA
                    # (1000:0097); on the new board the one dual-controller card sits at
                    # host 84:00.0 + 86:00.0 (both are in the domain XML). vfio-pci binds
                    # them via vfio-pci.ids so the address is fixed at boot.
                    active = true;
                    definition = pkgs.writeText "home-storage-server-1.xml" (import (self + "/libvirtd/home-kvm-hypervisor-1/domains/home-storage-server-1.xml.nix") {inherit pkgs;});
                  }
                  {
                    # Disabled: not needed. active=false keeps the domain defined
                    # but stopped and prevents libvirt autostart, reclaiming its
                    # 4 GiB reservation for the other VMs (notably jellyfin on
                    # home-k8s-master-1). Re-enable by flipping back to true.
                    active = false;
                    definition = pkgs.writeText "home-vpn-gateway-1.xml" (import (self + "/libvirtd/home-kvm-hypervisor-1/domains/home-vpn-gateway-1.xml.nix") {inherit pkgs;});
                  }
                  {
                    # Keep last: NixVirt starts domains in list order and stops at the
                    # first failure, so a dead master-1 drive must not hold back storage.
                    # Re-enabled after the EPYC/ROMED8-2T board swap. The GPU
                    # (1002:164e) was the previous CPU's iGPU and no longer exists on
                    # EPYC, so the GPU <hostdev> is commented out in the domain XML and
                    # this runs headless (Jellyfin software transcode) until a discrete
                    # GPU is fitted.
                    active = true;
                    definition = pkgs.writeText "home-k8s-master-1.xml" (import (self + "/libvirtd/home-kvm-hypervisor-1/domains/home-k8s-master-1.xml.nix") {inherit pkgs;});
                  }
                ];

                networks = [
                  {
                    active = true;
                    definition = pkgs.writeText "kvm-networks.xml" (import (self + "/libvirtd/home-kvm-hypervisor-1/networks/default.xml.nix"));
                  }
                ];

                pools = [
                  {
                    definition = self + "/libvirtd/home-kvm-hypervisor-1/pools/default.xml";

                    # volumes = [
                    # ];
                  }
                ];
              };
            };
          };
        };
      })
    ];
  };
}
