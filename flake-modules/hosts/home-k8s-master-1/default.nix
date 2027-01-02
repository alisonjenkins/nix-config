{ inputs, self, ... }:
let
  system = "x86_64-linux";
  lib = inputs.nixpkgs.lib;
in {
  flake.nixosConfigurations.home-k8s-master-1 = lib.nixosSystem {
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
      self.nixosModules.home-lan-hosts
      self.nixosModules.k8s-dns-vip
      self.nixosModules.netboot-server
      self.nixosModules.nohang
      self.nixosModules.nightly-update-trigger
      self.nixosModules.home-k8s-master-1-hardware
      self.nixosModules.home-k8s-master-1-disko-config

      # External flake modules
      inputs.disko.nixosModules.disko
      inputs.sops-nix.nixosModules.sops

      # Host-specific configuration
      ({ modulesPath, lib, outputs, pkgs, ... }: {
        imports = [
          (modulesPath + "/installer/scan/not-detected.nix")
          (modulesPath + "/profiles/qemu-guest.nix")
        ];

        modules.nohang = {
          enable = true;
          extraProtectedProcesses = [ "k3s" "containerd" ];
        };
        modules.homeLanHosts.enable = true;

        # PXE server for the RAM-only garage nodes (proxyDHCP beside the UDM).
        # Stays stopped until /var/lib/garage-netboot/k3s-token exists; see
        # modules/netboot-server.
        modules.netbootServer = {
          enable = true;
          nodeSystem = self.nixosConfigurations.garage-node-x86_64;
        };
        # Starts the nightly flake update at 02:00 UK time, in the cheap-power
        # window for the home runners this host serves (GitHub's cron ran it
        # hours late). It logs in as the dispatch-only GitHub App; its private
        # key is nightly-dispatch-app-key in
        # secrets/home-k8s-master-1/secrets.yaml.
        modules.nightlyUpdateTrigger = {
          enable = true;
          # Set to the App's ID; evaluation fails until it is.
          appId = null;
        };
        modules.k8sDnsVip = {
          enable = true;
          interface = "enp1s0";
          priority = 100;
        };
        modules.base = {
          enable = true;
        };
        # Server profile; see ADR 0057.
        modules.kernelTuning.profiles = [ "hardened-server" ];
        modules.locale.enable = true;

        # AMD GPU passed through from home-kvm-hypervisor-1 for VAAPI transcode.
        # Pods need /dev/dri (cluster-layer concern, not node config).
        boot.initrd.kernelModules = [ "amdgpu" ];

        # NFS client (mount.nfs) so kubelet can mount NFS PersistentVolumes —
        # the Jellyfin media volume moved from SMB to NFS over the jumbo
        # br-storage path (10.10.10.2:/media/storage/media). Without this the
        # kernel supports nfs but the userspace mount helper is absent and
        # mounts fail with "mount program didn't pass remote address".
        boot.supportedFilesystems = [ "nfs" ];

        hardware.enableRedistributableFirmware = true;
        hardware.graphics.enable = true;

        environment.systemPackages = map lib.lowPrio [
          pkgs.curl
          pkgs.gitMinimal
          pkgs.libva-utils
        ];

        networking = {
          hostName = "home-k8s-master-1";

          firewall = {
            enable = false;

            allowedTCPPorts = [
              6443
            ];

            extraCommands = ''
              iptables -I INPUT -d 192.168.1.240/28 -p tcp -m multiport --dports 80,443 -j ACCEPT
            '';
          };

          # Second (jumbo) NIC on br-storage, bound by its fixed MAC. Isolated
          # point-to-point with home-storage-server-1 (10.10.10.2), no gateway/DNS
          # — the directly-connected /24 carries the Jellyfin media NFS mount off
          # the LAN br0. MTU 9000 must match every hop. Same pattern as
          # download-server-1's storage-jumbo profile.
          networkmanager.ensureProfiles.profiles = {
            storage-jumbo = {
              connection = {
                id = "storage-jumbo";
                type = "ethernet";
                autoconnect = true;
              };
              ethernet = {
                mac-address = "52:54:00:0A:29:41";
                mtu = 9000;
              };
              ipv4 = {
                method = "manual";
                address1 = "10.10.10.3/24";
              };
              ipv6.method = "disabled";
            };
          };
        };

        security = {
          sudo = {
            wheelNeedsPassword = lib.mkForce false;
          };
        };

        services = {
          openssh = {
            enable = true;
          };

          k3s = {
            enable = true;
            role = "server";
            # Pinned to one minor, never pkgs.k3s: Kubernetes upgrades one
            # minor at a time, and the agents (home-k8s-server-1 and the
            # garage netboot nodes) must not run a newer one than this server.
            # Move this host first, then the agents.
            package = pkgs.k3s_1_35;
            tokenFile = "/run/secrets/k8s-token";

            extraFlags = toString ([
              "--cluster-cidr=10.42.0.0/16"
              "--cluster-init"
              "--disable-network-policy"
              "--disable=servicelb"
              # Disable the bundled traefik addon: it's unused (no ingresses
              # or issuers reference it) and its traefik-crd job crash-loops
              # trying to adopt the raw-installed Gateway API CRDs. Ingress is
              # Cilium; Gateway API CRDs are provided by the Flux traefik HR.
              "--disable=traefik"
              "--flannel-backend=none"
              "--service-cidr=10.43.0.0/16"
              "--tls-san=home-k8s-master-1.tail476348.ts.net"
              "--tls-san=100.87.232.102"
              # Agents join by this name (resolved from /etc/hosts). k3s
              # already adds the bare hostname and the node IP.
              "--tls-san=${outputs.lib.homeLan.hosts.home-k8s-master-1.fqdn}"
            ] ++ map (ip: "--tls-san=${ip}") (lib.unique [
              # Both the current and the planned address, so the cert is
              # valid at either one while master-1 moves between them.
              outputs.lib.homeLan.hosts.home-k8s-master-1.ip
              outputs.lib.homeLan.hosts.home-k8s-master-1.plannedIp
            ]) ++ [
              "--write-kubeconfig-mode \"0400\""
              # etcd fdatasync stalls (~1s+) make lease renewals miss the
              # default 10s deadline; k3s exits on a lost embedded-controller
              # lease and restarts every pod, cilium-operator included.
              "--kube-cloud-controller-manager-arg=leader-elect-lease-duration=60s"
              "--kube-cloud-controller-manager-arg=leader-elect-renew-deadline=45s"
              "--kube-controller-manager-arg=leader-elect-lease-duration=60s"
              "--kube-controller-manager-arg=leader-elect-renew-deadline=45s"
              "--kube-scheduler-arg=leader-elect-lease-duration=60s"
              "--kube-scheduler-arg=leader-elect-renew-deadline=45s"
              # CloudNativePG mounts extensions (pgvector for kagent's memory)
              # as OCI image volumes. Needed on the apiserver (validation) and
              # the kubelet (the mount). On by default since 1.35, so these
              # two flags are now redundant.
              "--kube-apiserver-arg=feature-gates=ImageVolume=true"
              "--kubelet-arg=feature-gates=ImageVolume=true"
              # "--disable-kube-proxy"
            ]);

            manifests =
              {
                # cilium = {
                #   source = self + "/k8s-setup/cilium-hr.yaml";
                # };
              };
          };
        };

        # Cilium L7LB (Gateway API / Ingress) requires accept_local=1 +
        # route_localnet=1 on the external interface so the kernel
        # delivers TPROXY-redirected packets (originated from non-local
        # src) to envoy's 127.0.0.1 listening sockets. Without these,
        # external SYNs hit the iptables CILIUM_PRE_mangle TPROXY rule
        # (counter rises) but socket lookup silently drops the packet —
        # every Gateway/Ingress VIP TIMEOUTs externally while
        # host-originated curl works because OUTPUT bypasses PREROUTING.
        boot.kernel.sysctl = {
          "net.ipv4.conf.enp1s0.accept_local" = 1;
          "net.ipv4.conf.enp1s0.route_localnet" = 1;
          "net.ipv4.conf.all.accept_local" = 1;
        };

        # GC-root drop box for the GHA runner pods. They build via the host
        # daemon but `nix build --no-link` leaves no root, so min-free pruning
        # below could delete a freshly built path before the workflow pushed it
        # to niks3 ("error: path '...' is not valid"). The workflow points
        # --out-link here, and a root only counts if it lives under
        # /nix/var/nix/gcroots where the HOST daemon can see it.
        #
        # 1777 rather than 0755: the runner container runs as the image's
        # non-root uid, and hostPath mounts do not honour fsGroup, so the
        # directory has to be writable by an unprivileged user. Sticky, so one
        # runner cannot remove another's roots. Blast radius is pinning store
        # paths (disk), by a runner that already executes arbitrary build code.
        #
        # Roots expire after a day. The longest job here (build-desktops) has
        # a 1440-minute timeout and its roots are made after it starts, so a
        # root older than a day belongs to a job that has ended. The CI-side
        # sweep (niks3_gcroot_cleanup) only runs when a job ends cleanly and
        # keeps roots for 48h; evicted pods leak theirs. Age by mtime only
        # ("mM:"): the daemon readlinks every root on each GC, which keeps
        # atime fresh and would block cleanup forever.
        systemd.tmpfiles.rules = [
          "d /nix/var/nix/gcroots/gha 1777 root root mM:1d"
        ];

        # Run the tmpfiles clean hourly rather than daily, so an expired root
        # is gone within an hour rather than lingering up to another day.
        systemd.timers.systemd-tmpfiles-clean.timerConfig.OnUnitActiveSec = [
          ""
          "1h"
        ];

        # Nix build scratch on its own disk (vdb, LV nix-builds on the
        # hypervisor's 2 TB NVMe; see
        # docs/home-k8s-master-1-build-disk.md). CI builds run in this
        # host's nix-daemon, so their
        # sandbox trees used to land in /nix/var/nix/builds on / and
        # push kubelet into DiskPressure: free space dropped by up to
        # ~70 GB per burst and evicted Pharos and the CNPG databases 9
        # times between 2026-11-29 and 2026-12-03. A burst can now
        # fill only this disk.
        #
        # autoFormat: makes the ext4 on first boot if the LV has none.
        # nofail + short timeout: a missing disk must not block boot or
        # deploys. Nix then falls back to the directory on /, and
        # nix-builds-mount-check fails loudly so `systemctl --failed` shows it.
        fileSystems."/var/lib/nix-builds" = {
          device = "/dev/disk/by-id/virtio-nix-builds";
          fsType = "ext4";
          autoFormat = true;
          options = [ "noatime" "discard" "nofail" "x-systemd.device-timeout=30s" ];
        };

        # /nix on its own disk (vdc, label nix; a sparse qcow2 on the
        # hypervisor). Build outputs from the CI runners land in /nix/store,
        # and the daily build-desktops job adds 60-75 GB in 15-30 min; with
        # /nix on root that tainted the node and evicted pods every day from
        # 2026-12-07 to 2026-12-12. Now a build can fill only /nix.
        #
        # Mounted in the initrd because the system itself lives in the store,
        # and deliberately not nofail. Deploy only after /nix has been copied
        # to the disk: docs/home-k8s-master-1-nix-disk.md.
        fileSystems."/nix" = {
          device = "/dev/disk/by-label/nix";
          fsType = "ext4";
          neededForBoot = true;
          options = [ "noatime" "discard" ];
        };

        systemd.services.nix-builds-mount-check = {
          description = "Check nix build-dir is on its own disk";
          wantedBy = [ "multi-user.target" ];
          # Order after the mount too: on a live switch local-fs.target is
          # already active, so it alone does not wait for a new mount.
          wants = [ "var-lib-nix\\x2dbuilds.mount" ];
          after = [ "local-fs.target" "var-lib-nix\\x2dbuilds.mount" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            if ! ${pkgs.util-linux}/bin/mountpoint -q /var/lib/nix-builds; then
              echo "/var/lib/nix-builds is not mounted: nix builds are using the root disk again." >&2
              echo "Check vdb (virtio-nix-builds) and the host LV k8s_master_1_data/nix-builds." >&2
              exit 1
            fi
          '';
        };

        # Start the daemon after the mount (when the disk is there), and create
        # build-dir on whichever filesystem ends up at the path. tmpfiles is
        # not enough: with nofail the mount can land after tmpfiles has run
        # and hide the directory it made.
        systemd.services.nix-daemon.after = [ "var-lib-nix\\x2dbuilds.mount" ];
        systemd.services.nix-daemon.preStart = "mkdir -p -m 0755 /var/lib/nix-builds/build";

        # Keep the desktop hosts' LLM weights (about 77 GB) rooted: unrooted,
        # the daily GC drops them and build-desktops copies them from the
        # cache again every night. The paths carry no string context, so the
        # system closure does not include them; the service fetches them.
        # Keep the list in step with the models the desktop hosts use.
        systemd.services.ci-model-roots =
          let
            models = with pkgs.llama-models; [
              embeddinggemma-2-q8-0
              qwen3-5-9b-mtp-q6-k
              qwen3-6-27b-ud-q5-k-xl
              qwen3-6-35b-a3b-ud-iq3-s
              qwen3-6-35b-a3b-ud-q4-k-xl
              qwen3-8-27b-ud-q3-k-xl
            ];
            weights = map (f: builtins.unsafeDiscardStringContext f.outPath)
              (lib.concatMap (m: m.weightFiles) models);
            keepRoots = pkgs.writeShellApplication {
              name = "ci-model-roots";
              runtimeInputs = [ pkgs.coreutils pkgs.nix ];
              text = ''
                dir=$1
                shift
                mkdir -p "$dir"
                # Drop roots of models no longer listed.
                for link in "$dir"/*; do
                  [[ -L $link ]] || continue
                  wanted=0
                  for path in "$@"; do
                    [[ $link == "$dir/$(basename "$path")" ]] && wanted=1
                  done
                  [[ $wanted == 1 ]] || rm "$link"
                done
                failed=0
                for path in "$@"; do
                  nix-store --realise "$path" --add-root "$dir/$(basename "$path")" || failed=1
                done
                exit "$failed"
              '';
            };
          in
          {
            description = "Keep LLM model weights in the store for CI";
            wantedBy = [ "multi-user.target" ];
            wants = [ "network-online.target" ];
            after = [ "network-online.target" "nix-daemon.socket" ];
            serviceConfig = {
              # exec, not oneshot: a first fetch of tens of GB must not hold
              # up activation and trip deploy-rs's rollback.
              Type = "exec";
              ExecStart = "${lib.getExe keepRoots} /nix/var/nix/gcroots/ci-models ${toString weights}";
              # A newly listed model is not in the cache until CI has built it.
              Restart = "on-failure";
              RestartSec = "1h";
            };
          };

        # Hosts the home-nix-builder-amd64 GHA runner scale-set; pods
        # hostPath-mount /nix/store + /nix/var and build via the host
        # daemon, so every desktop closure lands here. Outputs are pushed
        # to api.nixcache.org by the workflow before the pod exits, so
        # local copies are disposable — keep retention short and let the
        # daemon prune mid-build under disk pressure.
        nix = {
          gc = {
            dates = lib.mkForce "daily";
            options = lib.mkForce "--delete-older-than 3d";
          };

          settings = {
            min-free = 50 * 1024 * 1024 * 1024;
            max-free = 100 * 1024 * 1024 * 1024;
            auto-optimise-store = lib.mkForce true;

            # This node also runs the k3s control plane (apiserver + etcd),
            # jellyfin, and pharos itself, on 44 vCPU / ~149 GiB.
            #
            # NOTE: CI builds do not use these two values. The runner's nix
            # client always sends its own max-jobs/cores to this daemon, so
            # CI parallelism is set in .github/actions/setup-host-nix. These
            # apply to local and deploy-rs builds; kept equal to the CI
            # values so there is one number to reason about.
            max-jobs = 6;
            cores = 16;

            # Sandbox build trees go to the dedicated disk mounted above.
            build-dir = "/var/lib/nix-builds/build";
          };
        };

        # Memory guard for builds. GHA runner pods build through this host
        # daemon, outside their own cgroup, so the pod memory limit does not
        # bound them. Every build process is a child of nix-daemon.service,
        # so capping that unit keeps a burst of parallel Rust links from
        # starving k3s/etcd: above MemoryHigh the kernel
        # reclaims and throttles builds, at MemoryMax the OOM killer picks a
        # build, not the control plane. Non-build workloads use ~45 GiB, so
        # 96 GiB leaves headroom. The low CPUWeight lets k3s win when the node
        # is saturated without capping builds when it is idle.
        systemd.services.nix-daemon.serviceConfig = {
          MemoryHigh = "80G";
          MemoryMax = "96G";
          CPUWeight = 20;
        };

        sops = {
          defaultSopsFile = self + "/secrets/home-k8s-master-1/secrets.yaml";
          defaultSopsFormat = "yaml";

          age = {
            # generateKey = true;
            # keyFile = "/var/lib/sops-nix/key.txt";
            sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
          };

          secrets = {
            k8s-token = {
              group = "root";
              mode = "0400";
              owner = "root";
              path = "/run/secrets/k8s-token";
              restartUnits = [ "k3s.service" ];
              sopsFile = self + "/secrets/home-k8s-master-1/secrets.yaml";
            };
          };
        };

        system.stateVersion = "24.05";

        users.users.ali =
          {
            isNormalUser = true;
            description = "Alison Jenkins";
            initialPassword = "initPw!";
            extraGroups = [ "networkmanager" "wheel" ];
            openssh.authorizedKeys.keys = [
              outputs.lib.sshKeys.primary
            ] ++ outputs.lib.sshKeys.remoteBuilders;
          };
      })
    ];
  };
}
