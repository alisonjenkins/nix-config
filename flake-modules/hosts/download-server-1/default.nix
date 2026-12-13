{ inputs, self, ... }:
let
  system = "x86_64-linux";
  lib = inputs.nixpkgs.lib;

  # IPs allowed to access the qBittorrent WebUI (used in both firewall
  # allowedServices and qBittorrent's AuthSubnetWhitelist)
  qbittorrentAllowedIPs = [
    "192.168.1.190"
  ]
  # ali-framework-laptop, at both addresses while it moves.
  ++ lib.unique (lib.filter (ip: ip != null)
    (with self.lib.homeLan.hosts.ali-framework-laptop-wifi; [ ip plannedIp ]))
  # ali-desktop, at both addresses while it moves.
  ++ lib.unique (lib.filter (ip: ip != null)
    (with self.lib.homeLan.hosts.ali-desktop; [ ip plannedIp ]))
  # home-kvm-hypervisor-1, at both addresses while it moves.
  ++ lib.unique (lib.filter (ip: ip != null)
    (with self.lib.homeLan.hosts.home-kvm-hypervisor-1; [ ip plannedIp ]));
  # The same admin devices over Tailscale, by their tailnet addresses (IPv4
  # and IPv6, lib/tailnet.nix). On ali-desktop the bare name
  # download-server-1 resolves (MagicDNS) to this host's tailnet address, so
  # without these the web UIs time out by name. Allowed on tailscale0 only:
  # there a source address is bound to the peer's WireGuard key.
  qbittorrentAllowedTailnetIPs = self.lib.tailnet.addressesOf [
    "ali-desktop"
    "ali-framework-laptop"
  ];
  # LAN IPs of the home-cluster-1 k8s nodes. Pod traffic leaving the cluster
  # is masqueraded to the IP of the node the pod runs on, so in-cluster
  # clients (Prometheus, the Jellyseerr WAF) arrive from one of these.
  # Both ip and plannedIp, so a node mid-move is allowed at either address.
  k8sNodeIPs = lib.unique (lib.filter (ip: ip != null) (lib.concatMap
    (name: with self.lib.homeLan.hosts.${name}; [ ip plannedIp ]) [
    "home-k8s-master-1"
    "home-k8s-server-1"
  ]));
  homeLan = self.lib.homeLan;
  # This host's LAN addresses. Both ip and plannedIp while it moves, so it
  # answers on the old and new address at once; the first stays the source.
  lanAddresses = lib.unique (lib.filter (ip: ip != null)
    (with homeLan.hosts.download-server-1; [ ip plannedIp ]));
  # The host's own resolver. Also a kill-switch DNS exception below.
  hostResolver = "9.9.9.9";
  # MAC of the second NIC, on the jumbo storage bridge (br-storage).
  # Set by the hypervisor's VM definition; must match it.
  storageMac = "52:54:00:0a:29:40";
  # Sources allowed to scrape the Prometheus exporters: the LAN admin hosts
  # plus the k8s nodes, which is where the in-cluster Prometheus scrapes from.
  monitoringSources = qbittorrentAllowedIPs ++ k8sNodeIPs;

  # Proton WireGuard server (CH#540). Must match the Endpoint in
  # secrets/vpn.yaml; the pinned route and the firewall allow-list below both
  # derive from it.
  vpnEndpointIP = "79.127.184.129";
  vpnEndpointPort = "51820";

  # qBittorrent WebUI auth-bypass whitelist. Must cover BOTH loopback families:
  # a client connecting to "localhost" resolves to IPv6 ::1 on this
  # (IPv6-enabled) host, so without ::1/128 qbt demands auth for it; only
  # 127.0.0.1 was whitelisted. Shared by serverConfig and the config-merger
  # enforcer below so they can't drift.
  qbtAuthWhitelist = lib.concatStringsSep ", "
    ([ "127.0.0.1/32" "::1/128" ]
      ++ map (ip: "${ip}/${if lib.hasInfix ":" ip then "128" else "32"}")
        (qbittorrentAllowedIPs ++ qbittorrentAllowedTailnetIPs));

  # Cap the .NET ThreadPool so a blocked download-client / indexer poll can't
  # trigger runaway worker injection. On 2026-06-20 Sonarr's ThreadPool ran
  # away to 1452 idle workers whose stacks paged out to 14 GB of disk swap;
  # the resulting thrash stalled nginx upstream reads past proxy_read_timeout
  # -> intermittent 504s. 100 is far above the *arr apps' real concurrency
  # (healthy Sonarr ~25-40 threads). This env knob is the load-bearing fix for
  # that incident; the CoreCLR runtime reads it at startup.
  #
  # NOTE: per-service MemoryHigh/MemoryMax/MemorySwapMax cgroup caps were tried
  # here and REMOVED. On a 3.8 GB box that already runs zram (zstd, see
  # modules/base) those caps backfired: MemorySwapMax counts zram swap, so it
  # blocked the *arr apps from using zram and the kernel throttled them into
  # API hangs ("Failed to load series from API"; Sonarr cgroup showed
  # high=471k throttle events pinned at the 512M swap ceiling). The 14 GB
  # disk-thrash they were meant to prevent can't recur anyway: the ThreadPool
  # cap kills the leak at source and zram is capacity-bounded. Lean on zram +
  # this cap, not on hard memory limits.
  dotnetThreadCap = { DOTNET_ThreadPool_ForceMaxWorkerThreads = "100"; };

  # Cap glibc malloc arenas. Worker threads come and go and each leaves an
  # arena heap behind, stranding freed memory that is never returned to the
  # OS; on 2026-10-15 half or more of bazarr/sonarr/radarr/qBittorrent anon
  # RSS sat in such heaps (upstream bazarr#3241). Fewer arenas trade some
  # malloc lock contention for that memory.
  mallocArenas = n: { MALLOC_ARENA_MAX = toString n; };
in {
  flake.nixosConfigurations.download-server-1 = lib.nixosSystem {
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
      self.nixosModules.nohang
      self.nixosModules.servers
      self.nixosModules.proxy-vpn-gateway
      self.nixosModules.btfs-streaming
      self.nixosModules.storage-server
      self.nixosModules.initrd-ssh
      self.nixosModules.download-server-1-hardware
      self.nixosModules.download-server-1-disko-config

      # External flake modules
      inputs.disko.nixosModules.disko
      inputs.sops-nix.nixosModules.sops

      # Overlays
      {
        nixpkgs.overlays = [
          self.overlays.additions
        ];
      }

      # Host-specific configuration
      ({ config, inputs, lib, outputs, pkgs, ... }: {
        modules.nohang.enable = true;
        modules.homeLanHosts.enable = true;
        modules.base = {
          enable = true;
          enableImpermanence = true;
          enableIPv6 = true;
        };
        # Server profile; see ADR 0057.
        modules.kernelTuning.profiles = [ "hardened-server" ];
        modules.locale.enable = true;
        # Remote LUKS unlock on port 2222, on the LAN address from homeLan
        # so it needs neither DHCP nor DNS. Only sshd runs in the initrd,
        # and the NIC is flushed before stage 2, so the VPN kill switch
        # still starts from an unconfigured interface.
        modules.initrd-ssh = {
          enable = true;
          authorizedKeys = [ outputs.lib.sshKeys.primary ];
          hostKeyComment = "download-server-1-initrd";
          hostKeyPath = "/persistence/etc/secrets/initrd/ssh_host_ed25519_key";
          network = {
            matchConfig.MACAddress = homeLan.hosts.download-server-1.mac;
            address = "${homeLan.hosts.download-server-1.ip}/${toString homeLan.prefixLength}";
            inherit (homeLan) gateway;
          };
        };
        modules.storage-server.enable = true;
        modules.servers = {
          enable = true;
          lokiPush.enable = true;
          prometheus = {
            nginxExporter.enable = true;
            wireguardExporter.enable = true;
            # url must include each app's UrlBase (the apps run behind a path
            # prefix); without it the API calls 307-redirect and exportarr 500s.
            exportarrRadarr = {
              enable = true;
              url = "http://localhost:7878/radarr";
              apiKeyFile = config.sops.secrets."exportarr/radarr-api-key".path;
            };
            exportarrSonarr = {
              enable = true;
              url = "http://localhost:8989/sonarr";
              apiKeyFile = config.sops.secrets."exportarr/sonarr-api-key".path;
            };
            exportarrBazarr = {
              enable = true;
              url = "http://localhost:6767/bazarr";
              apiKeyFile = config.sops.secrets."exportarr/bazarr-api-key".path;
            };
            exportarrProwlarr = {
              enable = true;
              url = "http://localhost:9696/prowlarr";
              apiKeyFile = config.sops.secrets."exportarr/prowlarr-api-key".path;
            };
          };
        };

        console.keyMap = "us";
        programs.zsh.enable = true;
        time.timeZone = "Europe/London";

        # 3.8 GB RAM is structurally tight for the full media stack (sonarr +
        # radarr + prowlarr + bazarr + qbittorrent + flaresolverr + i2pd +
        # btfs). The base module enables zram (zstd); override it larger here
        # because this box has 16 idle cores (cpu PSI ~0) but is memory-bound
        # (memory PSI was ~60% full-stall) — trade cheap CPU for effective RAM.
        # 200% + ~2.7:1 zstd ratio yields roughly 2-3x usable memory and keeps
        # cold pages off the slow disk swap partition. Kept over the base's
        # zswap-for-disk-swap default: zswap's 20% pool would spill to that disk.
        zramSwap.enable = true;
        zramSwap.memoryPercent = lib.mkForce 200;

        boot = {
          kernelPackages = pkgs.linuxPackages_latest;
          # Serial console as the LUKS unlock fallback. ttyS0 is last, so it
          # is /dev/console: systemd's LUKS passphrase prompt, the emergency
          # shell and a serial getty appear there. Use it when initrd SSH
          # (port 2222) fails: `virsh console download-server-1` under
          # libvirt, `sudo cloud-hypervisor-console download-server-1` on
          # home-kvm-hypervisor-1 under cloud-hypervisor.
          kernelParams = [
            "irqpoll"
            "console=tty0"
            "console=ttyS0,115200"
          ];
          # Enable NFS client and server support (server for BTFS streaming export)
          supportedFilesystems = [ "nfs" "nfs4" ];
        };

        environment = {
          pathsToLink = [ "/share/zsh" ];

          systemPackages = with pkgs; [
            cifs-utils
            dua
            fd
            htop
            iotop
            jq
            libnatpmp  # For ProtonVPN port forwarding
            privoxy
            qbittorrent
            qbittorrent-cli
            radarr
            sonarr
            wireguard-tools
            yazi
          ];

          variables = {
            PATH = [
              "\${HOME}/.local/bin"
              "\${HOME}/.config/rofi/scripts"
            ];
          };

          persistence = {
            "/persistence" = {
              directories = [
                {
                  directory = "/var/lib/qBittorrent";
                  user = "root";
                  group = "root";
                  mode = "0755";
                }
                {
                  directory = "/var/lib/radarr";
                  user = "root";
                  group = "root";
                  mode = "0755";
                }
                {
                  directory = "/var/lib/sonarr";
                  user = "root";
                  group = "root";
                  mode = "0755";
                }
                {
                  # Still the jellyseerr path, not seerr: nixpkgs 26.05 renamed
                  # the module (services.jellyseerr -> services.seerr) but keeps
                  # the legacy configDir while stateVersion < 26.05, which this
                  # host is (24.05). Rename this only if stateVersion is bumped.
                  directory = "/var/lib/private/jellyseerr";
                  user = "root";
                  group = "root";
                  mode = "0755";
                }
                {
                  directory = "/var/lib/private/prowlarr";
                  user = "root";
                  group = "root";
                  mode = "0755";
                }
                {
                  directory = "/var/lib/bazarr";
                  user = "root";
                  group = "root";
                  mode = "0755";
                }
                {
                  directory = "/var/lib/deluge";
                  user = "root";
                  group = "root";
                  mode = "0755";
                }
                {
                  directory = "/var/lib/nginx-certs";
                  user = "nginx";
                  group = "nginx";
                  mode = "0755";
                }
                {
                  directory = "/var/lib/btfs-streaming";
                  user = "root";
                  group = "root";
                  mode = "0755";
                }
                {
                  directory = "/var/lib/btfs-cache";
                  user = "root";
                  group = "root";
                  mode = "0755";
                }
                {
                  directory = "/var/lib/btfs-bridge";
                  user = "root";
                  group = "root";
                  mode = "0755";
                }
              ];
            };
          };
        };

        # BTFS torrent streaming via FUSE
        modules.btfsStreaming = {
          enable = true;
          mountRoot = "/media/btfs-streaming";
          cacheDir = "/var/lib/btfs-cache";
          cacheEvictionDays = 14;
        };

        # NFS server to export BTFS streaming mounts to storage server
        services.nfs.server = {
          enable = true;
          exports = ''
            /media/btfs-streaming 192.168.1.0/24(ro,sync,no_subtree_check,no_root_squash,fsid=10,crossmnt)
          '';
        };

        networking = {
          hostName = "download-server-1";
          networkmanager.enable = true;
          # No automatic "Wired connection N" DHCP profiles. With them, NM
          # started DHCP on stor0 before ensureProfiles had written
          # storage-jumbo, so stor0 had no address when network-online was
          # reached and the first /media/storage mount hung for 2 minutes
          # (2026-12-13). Every NIC here has a declarative profile.
          networkmanager.settings.main.no-auto-default = "*";

          firewall = {
            enable = true;
            allowPing = true;

            allowedTCPPorts = [
              22
              80
              111   # NFS portmapper
              443
              2049  # NFS server (for BTFS streaming export)
              8118
            ];
            allowedUDPPorts = [
              111   # NFS portmapper
              2049  # NFS server
            ];

            # VPN leak protection - only allow Wireguard and internal network traffic
            # extraCommands = ''
            #   # Allow loopback
            #   iptables -A OUTPUT -o lo -j ACCEPT
            #
            #   # Allow internal network traffic (adjust ranges as needed)
            #   iptables -A OUTPUT -d 192.168.0.0/16 -j ACCEPT
            #   iptables -A OUTPUT -d 192.168.1.0/16 -j ACCEPT
            #   # iptables -A OUTPUT -d 10.0.0.0/8 -j ACCEPT
            #   # iptables -A OUTPUT -d 172.16.0.0/12 -j ACCEPT
            #
            #   # Allow Wireguard traffic (port 51820 is default, adjust if different)
            #   iptables -A OUTPUT -p udp --dport 51820 -j ACCEPT
            #
            #   # Allow traffic through VPN tunnel interfaces (common VPN interface names)
            #   iptables -A OUTPUT -o wg+ -j ACCEPT
            #   iptables -A OUTPUT -o tun+ -j ACCEPT
            #   iptables -A OUTPUT -o tap+ -j ACCEPT
            #
            #   # Allow DNS through VPN interfaces only
            #   iptables -A OUTPUT -o wg+ -p udp --dport 53 -j ACCEPT
            #   iptables -A OUTPUT -o tun+ -p udp --dport 53 -j ACCEPT
            #   iptables -A OUTPUT -o wg+ -p tcp --dport 53 -j ACCEPT
            #   iptables -A OUTPUT -o tun+ -p tcp --dport 53 -j ACCEPT
            #
            #   # Allow established and related connections
            #   iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
            #
            #   # Block all other outbound traffic to internet
            #   iptables -A OUTPUT -j DROP
            # '';
            #
            # extraStopCommands = ''
            #   # Clean up custom rules when firewall stops
            #   iptables -D OUTPUT -o lo -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -d 192.168.0.0/16 -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -d 192.168.1.0/16 -j ACCEPT 2>/dev/null || true
            #   # iptables -D OUTPUT -d 10.0.0.0/8 -j ACCEPT 2>/dev/null || true
            #   # iptables -D OUTPUT -d 172.16.0.0/12 -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -p udp --dport 51820 -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -o wg+ -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -o tun+ -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -o tap+ -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -o wg+ -p udp --dport 53 -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -o tun+ -p udp --dport 53 -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -o wg+ -p tcp --dport 53 -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -o tun+ -p tcp --dport 53 -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
            #   iptables -D OUTPUT -j DROP 2>/dev/null || true
            # '';
          };

          # Static config for the second (jumbo) NIC on br-storage, bound by its
          # fixed MAC. Isolated point-to-point with home-storage-server-1
          # (10.10.10.2); no gateway/DNS, so the directly-connected /24 route
          # carries NFS straight to storage (off both the LAN br0 and the wg-quick
          # VPN default route). MTU 9000 must match every hop.
          networkmanager.ensureProfiles.profiles = {
            # LAN uplink, static from homeLan. Replaces the imperative
            # "Wired connection 1" profile (autoconnect-priority -999), which
            # this one outranks.
            lan = {
              connection = {
                id = "lan";
                type = "ethernet";
                autoconnect = true;
              };
              ethernet.mac-address = homeLan.hosts.download-server-1.mac;
              ipv4 = {
                method = "manual";
                gateway = homeLan.gateway;
                dns = "${hostResolver};";
                ignore-auto-dns = true;
              } // lib.listToAttrs (lib.imap1 (i: ip: {
                name = "address${toString i}";
                value = "${ip}/${toString homeLan.prefixLength}";
              }) lanAddresses);
              ipv6.method = "auto";
            };
            storage-jumbo = {
              connection = {
                id = "storage-jumbo";
                type = "ethernet";
                autoconnect = true;
              };
              ethernet = {
                mac-address = storageMac;
                mtu = 9000;
              };
              ipv4 = {
                method = "manual";
                address1 = "10.10.10.1/24";
              };
              ipv6.method = "disabled";
            };
          };

          wg-quick = {
            interfaces = {
              primary-vpn = {
                configFile = config.sops.secrets.primary-vpn.path;
              };
            };
          };

          # wireguard = {
          #   interfaces = {
          #     wg0 = {
          #       privateKeyFile = "/persistence/etc/wireguard/wg0-private-key.conf";
          #
          #       ips = [
          #         "10.102.192.77/32"
          #       ];
          #
          #       peers = [
          #         {
          #           endpoint = "62.210.188.244:255";
          #           persistentKeepalive = 25;
          #           publicKey = "J68iV1X8gaCz+0gkNFm1Bv6uy6VNYhuMA/V7OOD0IlI=";
          #           presharedKeyFile = "/persistence/etc/wireguard/wg0-pre-shared-key-file.conf";
          #
          #           allowedIPs = [
          #             "0.0.0.0/0"
          #           ];
          #         }
          #       ];
          #
          #       # Ensure VPN endpoint is reachable via physical interface before tunnel comes up
          #       postSetup = ''
          #         # Retry route addition to handle network timing issues
          #         for i in {1..5}; do
          #           if ${pkgs.iproute2}/bin/ip route add 62.210.188.244/32 via 192.168.1.1 dev enp1s0 2>/dev/null; then
          #             break
          #           fi
          #           sleep 1
          #         done
          #       '';
          #
          #       postShutdown = ''
          #         ${pkgs.iproute2}/bin/ip route del 62.210.188.244/32 via 192.168.1.1 dev enp1s0 || true
          #       '';
          #     };
          #   };
          # };
        };

        # Stable NIC names, matched by MAC. The kernel's names come from the
        # PCI slot, which the hypervisor picks (libvirt gave enp1s0/enp7s0;
        # cloud-hypervisor lays devices out differently). The kill switch
        # matches interfaces by name, so a rename would fail it closed.
        # udev applies .link files, so this works with NetworkManager.
        # Takes effect at the next boot.
        systemd.network.links = {
          "10-lan0" = {
            matchConfig.MACAddress = homeLan.hosts.download-server-1.mac;
            linkConfig.Name = "lan0";
          };
          "10-stor0" = {
            matchConfig.MACAddress = storageMac;
            linkConfig.Name = "stor0";
          };
        };

        # Add route for VPN endpoint via physical interface BEFORE wg-quick starts
        systemd.services.wg-quick-primary-vpn = {
          serviceConfig = {
            # Multi-step start: wg-quick refuses to (re)create an existing
            # interface (".wg-quick-wrapped: 'primary-vpn' already exists")
            # so any stale stub from a previous failed run permanently
            # wedges the service. Force-delete the iface first; "-" prefix
            # makes systemd ignore non-zero exit when the iface is absent.
            # The whole-home DNS chain depends on this tunnel — restart
            # hygiene matters.
            # No "dev": the kernel picks the interface that reaches the
            # gateway, so this does not depend on the NIC's name.
            ExecStartPre = [
              "-${pkgs.iproute2}/bin/ip link delete primary-vpn"
              "-${pkgs.iproute2}/bin/ip route add ${vpnEndpointIP}/32 via ${homeLan.gateway}"
            ];
            ExecStopPost = "-${pkgs.iproute2}/bin/ip route del ${vpnEndpointIP}/32 via ${homeLan.gateway}";
          };
        };

        # WireGuard VPN watchdog script - restarts VPN if handshake is stale
        environment.etc."wireguard-watchdog.sh" = {
          mode = "0755";
          text = ''
            #!/usr/bin/env bash
            set -euo pipefail

            INTERFACE="primary-vpn"
            # Maximum age in seconds before considering the tunnel stale (3 minutes)
            MAX_HANDSHAKE_AGE=180
            # Backoff: max 10 restarts within 60 minutes. Widened from
            # 3-in-10min so a longer transient (ProtonVPN endpoint blip,
            # rolling reboot) doesn't quietly give up — the home DNS
            # chain now depends on this tunnel.
            RESTART_STATE="/run/wireguard-watchdog-restarts"
            MAX_RESTARTS=10
            BACKOFF_WINDOW=3600

            do_restart() {
              # Clean up restart timestamps older than the backoff window
              CURRENT_TIME=$(date +%s)
              if [ -f "$RESTART_STATE" ]; then
                ${pkgs.gawk}/bin/awk -v cutoff="$((CURRENT_TIME - BACKOFF_WINDOW))" '$1 > cutoff' "$RESTART_STATE" > "$RESTART_STATE.tmp"
                mv "$RESTART_STATE.tmp" "$RESTART_STATE"
                RECENT_RESTARTS=$(wc -l < "$RESTART_STATE")
              else
                RECENT_RESTARTS=0
              fi

              if [ "$RECENT_RESTARTS" -ge "$MAX_RESTARTS" ]; then
                echo "[$(date)] Suppressing restart — $RECENT_RESTARTS restarts in last $((BACKOFF_WINDOW / 60))min (max: $MAX_RESTARTS)"
                return 1
              fi

              echo "$CURRENT_TIME" >> "$RESTART_STATE"
              systemctl restart "wg-quick-$INTERFACE"
            }

            # Check if the interface exists
            if ! ${pkgs.wireguard-tools}/bin/wg show "$INTERFACE" 2>/dev/null | grep -q "interface"; then
              echo "[$(date)] Interface $INTERFACE does not exist, restarting..."
              do_restart
              exit 0
            fi

            # Get the latest handshake timestamp (epoch seconds)
            HANDSHAKE_TIME=$(${pkgs.wireguard-tools}/bin/wg show "$INTERFACE" latest-handshakes | ${pkgs.gawk}/bin/awk '{print $2}')

            if [ -z "$HANDSHAKE_TIME" ] || [ "$HANDSHAKE_TIME" = "0" ]; then
              echo "[$(date)] No handshake recorded for $INTERFACE, restarting..."
              do_restart
              exit 0
            fi

            CURRENT_TIME=$(date +%s)
            HANDSHAKE_AGE=$((CURRENT_TIME - HANDSHAKE_TIME))

            if [ "$HANDSHAKE_AGE" -gt "$MAX_HANDSHAKE_AGE" ]; then
              echo "[$(date)] Handshake for $INTERFACE is $HANDSHAKE_AGE seconds old (max: $MAX_HANDSHAKE_AGE), restarting..."
              do_restart
            else
              echo "[$(date)] Handshake for $INTERFACE is $HANDSHAKE_AGE seconds old, tunnel is healthy"
              # Tunnel is healthy — clear restart history
              rm -f "$RESTART_STATE"
            fi
          '';
        };

        # WireGuard watchdog service
        systemd.services.wireguard-watchdog = {
          description = "WireGuard VPN Watchdog";
          after = [ "network-online.target" "wg-quick-primary-vpn.service" ];
          wants = [ "network-online.target" ];

          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.bash}/bin/bash /etc/wireguard-watchdog.sh";
          };
        };

        # Timer to run watchdog every 2 minutes
        systemd.timers.wireguard-watchdog = {
          description = "WireGuard VPN Watchdog Timer";
          wantedBy = [ "timers.target" ];

          timerConfig = {
            OnBootSec = "30s";
            OnUnitActiveSec = "1min";
            Unit = "wireguard-watchdog.service";
          };
        };

        # One Piece download prioritizer. While catching up, Sonarr grabs the
        # missing episodes over time and qBittorrent appends each new torrent at
        # the BOTTOM of the queue, so episodes download out of order. This keeps
        # One Piece (Sonarr seriesId 52) torrents ordered lowest-episode-first
        # via an idempotent check every 5 min (only reorders when actually out
        # of order, to avoid throttling active downloads). qbt's WebUI auth is
        # bypassed for 127.0.0.1 (AuthSubnetWhitelist) so no creds are needed.
        # TEMPORARY: remove this block (script + service + timer) once caught up.
        environment.etc."op-prioritize.sh" = {
          mode = "0755";
          text = ''
            #!/usr/bin/env bash
            set -uo pipefail
            Q=http://127.0.0.1:8080
            # Keep the LOWEST One Piece episodes (excl 2023 live-action) at the
            # front of the qBittorrent queue so a catch-up watcher gets earlier
            # episodes first -- WITHOUT stalling active downloads.
            #
            # qbt only downloads max_active_downloads torrents at once; any
            # topPrio re-evaluates that active set, pausing/resuming torrents and
            # killing their rate. Earlier versions reshuffled whenever the full
            # order differed, which was almost every run during a catch-up (the
            # set constantly changes) -> constant stalls.
            #
            # SMART rule: only act when the lowest-K episodes are not already the
            # top-K by queue position (K = max_active + 5 buffer), comparing them
            # as SETS (not order). Parallel-download reorderings and new HIGH-
            # numbered grabs (which belong at the bottom) never trigger a
            # reshuffle; only a newly-arrived LOW episode that should jump the
            # queue does -- a rare, justified event. Converges to stable = no
            # churn. qbt WebUI auth is bypassed for 127.0.0.1 (AuthSubnetWhitelist).
            CURL=${pkgs.curl}/bin/curl; JQ=${pkgs.jq}/bin/jq
            GREP=${pkgs.gnugrep}/bin/grep; CU=${pkgs.coreutils}/bin
            TAB=$(printf '\t')
            mad=$("$CURL" -s --max-time 20 "$Q/api/v2/app/preferences" | "$JQ" -r '.max_active_downloads // 10')
            K=$((mad + 5))
            parsed=$("$CURL" -s --max-time 30 "$Q/api/v2/torrents/info" \
              | "$JQ" -r '.[]|select(.name|test("one.?piece";"i"))|select(.name|test("2023")|not)|select(.progress<1)|"\(.priority)\t\(.hash)\t\(.name)"' \
              | while IFS="$TAB" read -r prio h name; do
                  ep=$(printf "%s" "$name" | "$GREP" -oiP 'one.?piece[ _.\-]+(?:ep)?0*\K[0-9]{1,4}' | "$CU"/head -1)
                  [ -n "$ep" ] && printf '%s\t%s\t%s\n' "$ep" "$prio" "$h"
                done)
            [ -z "$parsed" ] && exit 0
            # set of lowest-K episodes vs set of current top-K by queue position
            lowest=$(printf '%s\n' "$parsed" | "$CU"/sort -t"$TAB" -k1,1n | "$CU"/head -n "$K" | "$CU"/cut -f3 | "$CU"/sort)
            topcur=$(printf '%s\n' "$parsed" | "$CU"/sort -t"$TAB" -k2,2n | "$CU"/head -n "$K" | "$CU"/cut -f3 | "$CU"/sort)
            if [ "$lowest" = "$topcur" ]; then exit 0; fi
            # A low episode is waiting behind higher ones: promote the lowest K to
            # the top (reverse episode order so the lowest ends up first).
            printf '%s\n' "$parsed" | "$CU"/sort -t"$TAB" -k1,1n | "$CU"/head -n "$K" | "$CU"/cut -f3 | "$CU"/tac | while read -r h; do
              "$CURL" -s --max-time 8 -X POST "$Q/api/v2/torrents/topPrio" -d "hashes=$h" >/dev/null || true
            done
            echo "promoted lowest $K One Piece episodes to the front"
          '';
        };

        systemd.services.op-prioritize = {
          description = "Prioritize One Piece downloads lowest-episode-first in qBittorrent";
          after = [ "qbittorrent.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.bash}/bin/bash /etc/op-prioritize.sh";
          };
        };

        systemd.timers.op-prioritize = {
          description = "One Piece download prioritizer timer";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "2min";
            OnUnitActiveSec = "5min";
            Unit = "op-prioritize.service";
          };
        };

        # Dead-torrent reaper. Indexers report inflated seeder counts, so even
        # with minimumSeeders=5 the *arrs sometimes grab releases that are dead:
        # they get stuck in qBittorrent "metaDL" (can't fetch metadata) or
        # stalled at 0 seeds / 0 progress forever. This removes such torrents and
        # blocklists them via the Sonarr/Radarr queue API so the app re-grabs a
        # live release (autoRedownloadFailed). Spares anything with any seeds or
        # any progress. qbt + *arr APIs are localhost (no creds).
        # TEMPORARY: remove once caught up.
        environment.etc."torrent-reaper.sh" = {
          mode = "0755";
          text = ''
            #!/usr/bin/env bash
            set -uo pipefail
            Q=http://127.0.0.1:8080
            CURL=${pkgs.curl}/bin/curl; JQ=${pkgs.jq}/bin/jq; GREP=${pkgs.gnugrep}/bin/grep
            DEADSECS=14400   # 4h active: a partial torrent that has tried this long with 0 swarm seeds is dead
            info=$("$CURL" -s --max-time 30 "$Q/api/v2/torrents/info") || exit 0
            [ -z "$info" ] && exit 0
            # Staleness is keyed on .time_active (seconds the torrent has actually
            # been active), NOT (now - added_on): added_on is 0/garbage on the bulk
            # of the imported back-catalogue, which would make a wall-clock age test
            # fire on thousands of healthy queued torrents.
            #
            # Only ACTIVE states (metaDL / stalledDL / downloading) are judged on
            # seed count: a queuedDL torrent has not announced to the tracker yet, so
            # its num_complete reads 0 even when the swarm is healthy -- never reap
            # queued torrents.
            #
            # Mount-blip guard: if many torrents report missingFiles at once it is
            # almost certainly the media mount that vanished, not individual dead
            # torrents -- skip the missingFiles branch entirely in that case so a
            # transient mount drop can't blocklist the whole library.
            mfcount=$(printf '%s' "$info" | "$JQ" '[.[]|select(.state=="missingFiles")]|length')
            mfok=$([ "''${mfcount:-0}" -le 3 ] && echo true || echo false)
            # Stuck =
            #   metaDL active >15min (can't even fetch metadata), OR
            #   0 swarm seeds AND 0 progress AND stalled/downloading active >20min (dead from the start), OR
            #   0 swarm seeds AND partial AND stalled/downloading active >4h (seeders vanished
            #       mid-download -- progress-agnostic; this is what the old reaper missed), OR
            #   missingFiles (qbt lost the data) -- only when not a mass mount blip.
            stuck=$(printf '%s' "$info" \
              | "$JQ" -r --argjson dead "$DEADSECS" --argjson mfok "$mfok" '.[]
                  | select(
                      (.state=="metaDL" and .time_active > 900)
                      or (.num_complete==0 and .progress==0 and (.state=="stalledDL" or .state=="downloading") and .time_active > 1200)
                      or (.num_complete==0 and .progress<1 and (.state=="stalledDL" or .state=="downloading") and .time_active > $dead)
                      or ($mfok and .state=="missingFiles")
                    )
                  | .hash | ascii_downcase')
            [ -z "$stuck" ] && exit 0
            stuckarr=$(printf '%s\n' "$stuck" | "$JQ" -R . | "$JQ" -s .)
            reap() {
              base=$1; cfg=$2
              key=$("$GREP" -oP '(?<=<ApiKey>)[^<]+' "$cfg" 2>/dev/null) || return 0
              [ -z "$key" ] && return 0
              ids=$("$CURL" -s --max-time 40 -H "X-Api-Key:$key" "$base/queue?pageSize=5000" \
                | "$JQ" -c --argjson s "$stuckarr" '[.records[]|select(.downloadId!=null and ((.downloadId|ascii_downcase) as $h|$s|index($h)))|.id]')
              if [ -n "$ids" ] && [ "$ids" != "[]" ]; then
                "$CURL" -s -o /dev/null -X DELETE -H "X-Api-Key:$key" -H "Content-Type: application/json" "$base/queue/bulk?removeFromClient=true&blocklist=true" -d "{\"ids\":$ids}"
                echo "reaped $(printf '%s' "$ids" | "$JQ" length) stuck torrents via $base"
              fi
            }
            reap http://127.0.0.1:8989/sonarr/api/v3 /var/lib/sonarr/.config/NzbDrone/config.xml
            reap http://127.0.0.1:7878/radarr/api/v3 /var/lib/radarr/.config/Radarr/config.xml
          '';
        };

        systemd.services.torrent-reaper = {
          description = "Reap dead/stuck torrents (metaDL / 0-seed) and blocklist+re-grab via the arrs";
          after = [ "qbittorrent.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.bash}/bin/bash /etc/torrent-reaper.sh";
          };
        };

        systemd.timers.torrent-reaper = {
          description = "Dead-torrent reaper timer";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "5min";
            OnUnitActiveSec = "15min";
            Unit = "torrent-reaper.service";
          };
        };

        # Create script to merge qbittorrent config with sops secret
        environment.etc."qbittorrent/config-merger.sh" = {
          user = "qbittorrent";
          group = "qbittorrent";
          mode = "0500";
          text = ''
            #!/usr/bin/env bash
            set -euo pipefail

            CONFIG_DIR="${config.services.qbittorrent.profileDir}/qBittorrent/config"
            CONFIG_FILE="$CONFIG_DIR/qBittorrent.conf"
            CONFIG_BACKUP="$CONFIG_DIR/qBittorrent.conf.backup"
            SECRET_FILE="${config.sops.secrets."qbittorrent/webui/password".path}"
            PORT_FILE="/var/lib/qBittorrent/saved-port"

            # Ensure config directory exists
            mkdir -p "$CONFIG_DIR"

            # Remove a stale single-instance lockfile left by an unclean
            # shutdown. qBittorrent keeps its instance lock in the (persistent)
            # config dir; after a hard power-off the lockfile survives the
            # reboot and qBittorrent refuses to start ("another instance is
            # already running"), then crash-loops forever. The StartLimit in the
            # service block can't surface this on its own, so clear the lock here
            # when its recorded PID is not a live qbittorrent-nox process.
            LOCK_FILE="$CONFIG_DIR/lockfile"
            if [ -f "$LOCK_FILE" ]; then
              LOCK_PID=$(${pkgs.coreutils}/bin/head -n1 "$LOCK_FILE" 2>/dev/null | ${pkgs.coreutils}/bin/tr -dc '0-9')
              if [ -z "$LOCK_PID" ] || ! ${pkgs.gnugrep}/bin/grep -qs qbittorrent-nox "/proc/$LOCK_PID/comm" 2>/dev/null; then
                echo "Removing stale qBittorrent lockfile (pid $LOCK_PID not live)"
                ${pkgs.coreutils}/bin/rm -f "$LOCK_FILE"
              fi
            fi

            # Get the port to use - prefer the saved-port file (from port forwarding)
            # over the config file (which qBittorrent may have saved with a random port)
            SAVED_PORT=""
            if [ -f "$PORT_FILE" ]; then
              SAVED_PORT=$(${pkgs.coreutils}/bin/cat "$PORT_FILE")
              echo "Using port $SAVED_PORT from saved-port file"
            elif [ -f "$CONFIG_FILE" ] && [ ! -L "$CONFIG_FILE" ]; then
              SAVED_PORT=$(grep "Session\\\\Port=" "$CONFIG_FILE" | cut -d= -f2 || true)
              echo "Using port $SAVED_PORT from config file"
            fi

            # If config exists as a regular file (from previous run), use it as the base
            # Otherwise, use the Nix-generated config
            if [ -f "$CONFIG_FILE" ] && [ ! -L "$CONFIG_FILE" ]; then
              # Existing config from previous run - back it up
              ${pkgs.coreutils}/bin/cp "$CONFIG_FILE" "$CONFIG_BACKUP"
              BASE_CONFIG="$CONFIG_BACKUP"
            elif [ -L "$CONFIG_FILE" ]; then
              # Symlink to Nix store - read the target
              BASE_CONFIG=$(${pkgs.coreutils}/bin/readlink "$CONFIG_FILE")
              rm -f "$CONFIG_FILE"
            else
              # No config exists - will create new one
              BASE_CONFIG=""
            fi

            # Start with base config or create empty file
            if [ -n "$BASE_CONFIG" ] && [ -f "$BASE_CONFIG" ]; then
              ${pkgs.coreutils}/bin/cat "$BASE_CONFIG" > "$CONFIG_FILE"
            else
              # Create minimal config
              echo "[Meta]" > "$CONFIG_FILE"
              echo "MigrationVersion=8" >> "$CONFIG_FILE"
              echo "" >> "$CONFIG_FILE"
            fi

            # Inject the saved port if we have one and it's not already in the config
            if [ -n "$SAVED_PORT" ]; then
              if grep -q "Session\\\\Port=" "$CONFIG_FILE"; then
                # Update existing port line
                sed -i "s/^Session\\\\Port=.*/Session\\\\Port=$SAVED_PORT/" "$CONFIG_FILE"
              elif grep -q "^\[BitTorrent\]" "$CONFIG_FILE"; then
                # Add port after [BitTorrent] section
                sed -i "/^\[BitTorrent\]/a Session\\\\Port=$SAVED_PORT" "$CONFIG_FILE"
              fi
            fi

            # Inject/update the password in the [Preferences] section
            if [ -f "$SECRET_FILE" ]; then
              PASSWORD=$(${pkgs.coreutils}/bin/cat "$SECRET_FILE")

              # Remove any existing password line and inject new one
              ${pkgs.gawk}/bin/awk -v pwd="$PASSWORD" '
                BEGIN { prefs_found=0; username_found=0; password_injected=0 }

                # Track if we are in the [Preferences] section
                /^\[Preferences\]/ { prefs_found=1; in_prefs=1; print; next }
                /^\[/ { in_prefs=0 }

                # Skip existing password lines
                /^WebUI\\Password_PBKDF2=/ && in_prefs { next }

                # Insert password after username
                in_prefs && /^WebUI\\Username=/ {
                  print
                  print "WebUI\\Password_PBKDF2=" pwd
                  password_injected=1
                  next
                }

                # If we are leaving [Preferences] and password not yet injected, add it
                /^\[/ && in_prefs && !password_injected {
                  print "WebUI\\Password_PBKDF2=" pwd
                  password_injected=1
                }

                { print }

                END {
                  # If no [Preferences] section exists, create it
                  if (!prefs_found) {
                    print ""
                    print "[Preferences]"
                    print "WebUI\\Password_PBKDF2=" pwd
                  }
                }
              ' "$CONFIG_FILE" > "$CONFIG_FILE.tmp"

              ${pkgs.coreutils}/bin/mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
            fi

            # Enforce the WebUI auth-bypass whitelist (incl. IPv6 loopback
            # ::1/128) on every start, mirroring the Nix-declared value. The
            # merger preserves the persisted conf, so a stale whitelist would
            # otherwise never pick up new entries. Backslash escaping matches
            # the Session\Port sed above (\\\\ -> literal \ for qBittorrent's
            # WebUI\Key names).
            WHITELIST="${qbtAuthWhitelist}"
            if grep -q '^WebUI\\AuthSubnetWhitelist=' "$CONFIG_FILE"; then
              ${pkgs.gnused}/bin/sed -i "s|^WebUI\\\\AuthSubnetWhitelist=.*|WebUI\\\\AuthSubnetWhitelist=$WHITELIST|" "$CONFIG_FILE"
            else
              ${pkgs.gnused}/bin/sed -i "/^\[Preferences\]/a WebUI\\\\AuthSubnetWhitelist=$WHITELIST" "$CONFIG_FILE"
            fi
            ${pkgs.gnused}/bin/sed -i "s|^WebUI\\\\AuthSubnetWhitelistEnabled=.*|WebUI\\\\AuthSubnetWhitelistEnabled=true|" "$CONFIG_FILE"

            # Enforce the connection-churn limits and TCP-only, no-DHT mode on
            # every start. The merger keeps the persisted conf, so serverConfig
            # alone never changes a value qBittorrent already saved. Each entry is Key=Value under
            # [BitTorrent]; backslash escaping matches the sed calls above.
            for KV in \
              "MaxConnections=200" \
              "MaxConnectionsPerTorrent=40" \
              "ConnectionSpeed=5" \
              "MaxConcurrentHTTPAnnounces=10" \
              "AnnounceToAllTrackers=false" \
              "DHTEnabled=false" \
              "BTProtocol=TCP"; do
              KEY="''${KV%%=*}"
              if grep -q "^Session\\\\$KEY=" "$CONFIG_FILE"; then
                ${pkgs.gnused}/bin/sed -i "s|^Session\\\\$KEY=.*|Session\\\\$KV|" "$CONFIG_FILE"
              elif grep -q "^\[BitTorrent\]" "$CONFIG_FILE"; then
                ${pkgs.gnused}/bin/sed -i "/^\[BitTorrent\]/a Session\\\\$KV" "$CONFIG_FILE"
              else
                printf '\n[BitTorrent]\nSession\\%s\n' "$KV" >> "$CONFIG_FILE"
              fi
            done

            # Set proper permissions
            ${pkgs.coreutils}/bin/chmod 0640 "$CONFIG_FILE"
            ${pkgs.coreutils}/bin/chown qbittorrent:qbittorrent "$CONFIG_FILE"

            # Clean up backup
            rm -f "$CONFIG_BACKUP"
          '';
        };

        # ProtonVPN port forwarding script (auto-detects qBittorrent or Deluge)
        environment.etc."protonvpn-portforward.sh" = {
          mode = "0755";
          text = ''
            #!/usr/bin/env bash
            set -euo pipefail

            VPN_GATEWAY="10.2.0.1"
            PORT_FILE="/var/lib/protonvpn-port"
            QBITTORRENT_CONFIG="/var/lib/qBittorrent/qBittorrent/config/qBittorrent.conf"
            DELUGE_CONFIG="/var/lib/deluge/.config/deluge/core.conf"

            # Request port forwarding via NAT-PMP
            echo "[$(date)] Requesting port forward from ProtonVPN..."

            # Request TCP port
            OUTPUT_TCP=$(${pkgs.libnatpmp}/bin/natpmpc -g "$VPN_GATEWAY" -a 1 0 tcp 60 2>&1 || true)
            # Request UDP port (ProtonVPN typically assigns the same port for both)
            OUTPUT_UDP=$(${pkgs.libnatpmp}/bin/natpmpc -g "$VPN_GATEWAY" -a 1 0 udp 60 2>&1 || true)

            if echo "$OUTPUT_TCP" | grep -q "Mapped public port"; then
              FORWARDED_PORT=$(echo "$OUTPUT_TCP" | grep "Mapped public port" | grep -oP '\d+' | head -1)

              if [ -n "$FORWARDED_PORT" ] && [ "$FORWARDED_PORT" -gt 0 ] && [ "$FORWARDED_PORT" -lt 65536 ]; then
                echo "[$(date)] Successfully got forwarded port: $FORWARDED_PORT"

                # Update Firewall Rules
                # ---------------------
                OLD_PORT="0"
                if [ -f "$PORT_FILE" ]; then
                  OLD_PORT=$(cat "$PORT_FILE")
                fi

                if [ "$OLD_PORT" != "$FORWARDED_PORT" ]; then
                  echo "[$(date)] Port changed from $OLD_PORT to $FORWARDED_PORT. Updating firewall (nftables)..."

                  # Remove old rules (loop to handle duplicates)
                  if [ "$OLD_PORT" != "0" ] && [ "$OLD_PORT" != "" ]; then
                    while ${pkgs.nftables}/bin/nft delete rule inet filter input tcp dport "$OLD_PORT" accept 2>/dev/null; do :; done
                    while ${pkgs.nftables}/bin/nft delete rule inet filter input udp dport "$OLD_PORT" accept 2>/dev/null; do :; done
                  fi

                  # Remove existing rules for the NEW port (to avoid duplicates if script runs again)
                  while ${pkgs.nftables}/bin/nft delete rule inet filter input tcp dport "$FORWARDED_PORT" accept 2>/dev/null; do :; done
                  while ${pkgs.nftables}/bin/nft delete rule inet filter input udp dport "$FORWARDED_PORT" accept 2>/dev/null; do :; done

                  # Insert new rules at the TOP of the chain
                  ${pkgs.nftables}/bin/nft insert rule inet filter input tcp dport "$FORWARDED_PORT" accept
                  ${pkgs.nftables}/bin/nft insert rule inet filter input udp dport "$FORWARDED_PORT" accept
                else
                   # Ensure rules exist (check if ANY rule exists, if not insert)
                   if ! ${pkgs.nftables}/bin/nft list ruleset | grep -q "tcp dport $FORWARDED_PORT accept"; then
                       ${pkgs.nftables}/bin/nft insert rule inet filter input tcp dport "$FORWARDED_PORT" accept
                   fi
                   if ! ${pkgs.nftables}/bin/nft list ruleset | grep -q "udp dport $FORWARDED_PORT accept"; then
                       ${pkgs.nftables}/bin/nft insert rule inet filter input udp dport "$FORWARDED_PORT" accept
                   fi
                fi

                echo "$FORWARDED_PORT" > "$PORT_FILE"
                chmod 644 "$PORT_FILE"

                # Auto-detect which torrent client is running and update it
                SAVED_PORT_FILE="/var/lib/qBittorrent/saved-port"

                if systemctl is-active --quiet qbittorrent; then
                  echo "[$(date)] qBittorrent is active, updating port..."

                  # Read current port from config file (more reliable than API which requires auth)
                  if [ -f "$QBITTORRENT_CONFIG" ]; then
                    CURRENT_PORT=$(grep "Session\\\\Port=" "$QBITTORRENT_CONFIG" | cut -d= -f2 || echo "")
                  else
                    CURRENT_PORT=""
                  fi

                  if [ "$CURRENT_PORT" != "$FORWARDED_PORT" ]; then
                    echo "[$(date)] Updating qBittorrent port from '$CURRENT_PORT' to $FORWARDED_PORT"

                    # Save port to persistent file (survives restarts)
                    echo "$FORWARDED_PORT" > "$SAVED_PORT_FILE"

                    # Update config file
                    if [ -f "$QBITTORRENT_CONFIG" ]; then
                      if grep -q "Session\\\\Port=" "$QBITTORRENT_CONFIG"; then
                        sed -i "s/^Session\\\\Port=.*/Session\\\\Port=$FORWARDED_PORT/" "$QBITTORRENT_CONFIG"
                      else
                        sed -i "/^\[BitTorrent\]/a Session\\\\Port=$FORWARDED_PORT" "$QBITTORRENT_CONFIG"
                      fi
                    fi

                    # Try to update via WebUI API first (avoids restart if it works)
                    API_RESULT=$(${pkgs.curl}/bin/curl -s -X POST "http://localhost:8080/api/v2/app/setPreferences" \
                      -d "json={\"listen_port\": $FORWARDED_PORT}" 2>&1 || true)

                    if [ -z "$API_RESULT" ] || [ "$API_RESULT" = "Ok." ]; then
                      echo "[$(date)] Successfully updated qBittorrent port to $FORWARDED_PORT via API (no restart needed)"
                    else
                      echo "[$(date)] API requires auth, restarting qBittorrent to apply port change"
                      systemctl restart qbittorrent
                      echo "[$(date)] Restarted qBittorrent with new port"
                    fi
                  else
                    echo "[$(date)] qBittorrent already using correct port $FORWARDED_PORT"
                  fi
                elif systemctl is-active --quiet deluged; then
                  echo "[$(date)] Deluge is active, updating port..."
                  if [ -f "$DELUGE_CONFIG" ]; then
                    # Update Deluge's core.conf using jq to modify the JSON
                    ${pkgs.jq}/bin/jq ".listen_ports = [$FORWARDED_PORT, $FORWARDED_PORT]" "$DELUGE_CONFIG" > "$DELUGE_CONFIG.tmp"
                    mv "$DELUGE_CONFIG.tmp" "$DELUGE_CONFIG"
                    chown deluge:deluge "$DELUGE_CONFIG"
                    chmod 600 "$DELUGE_CONFIG"
                    systemctl restart deluged
                    echo "[$(date)] Updated Deluge port to $FORWARDED_PORT and restarted service"
                  fi
                else
                  echo "[$(date)] No active torrent client found (qBittorrent or Deluge)"
                fi
              else
                echo "[$(date)] ERROR: Failed to parse forwarded port from output"
                exit 1
              fi
            else
              echo "[$(date)] ERROR: Port forwarding request failed"
              echo "$OUTPUT_TCP"
              exit 1
            fi
          '';
        };

        # Shared boot gate for every service that reads /media/storage
        # (qbittorrent + the *arr apps). Blocks until the storage NFS is actually
        # mounted and readable, so a co-reboot where storage-server-1 boots slower
        # (LUKS unlock + 20-disk import) doesn't start them against an empty
        # /media/storage — which would flap the *arr root-folder health checks and
        # deny qbt its download dir. Touching the path triggers the automount; the
        # hard mount then blocks until storage serves. 5 min timeout + Wants (not
        # Requires) on the consumers: a genuinely dead storage lets the UIs come
        # up degraded rather than hang forever.
        systemd.services.media-storage-ready = {
          description = "Wait until /media/storage (NFS) is mounted and readable";
          after = [ "network-online.target" "media-storage.automount" ];
          wants = [ "network-online.target" "media-storage.automount" ];

          # Keep retrying after the 5 min timeout instead of staying failed
          # forever. On 2026-07-21 this unit timed out at boot (storage-server-1
          # was still 3 h from serving) and then sat in 'failed' for 11 days: the
          # consumers had long since started degraded and nothing ever re-ran the
          # gate. Wants (not Requires) on the consumers means a retrying gate does
          # not hold the UIs down; it just re-establishes the ordering fact once
          # storage really is up. No start-rate limit — a storage server that
          # takes hours should be waited out, and the probe costs nothing.
          startLimitIntervalSec = 0;

          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = "300";
            Restart = "on-failure";
            RestartSec = "30s";
            ExecStart = "+${pkgs.bash}/bin/bash -c 'until ${pkgs.coreutils}/bin/test -e /media/storage/downloads; do echo \"waiting for /media/storage (storage server booting?)\"; sleep 3; done'";
          };
        };

        # Stale-filehandle watchdog for /media/storage.
        #
        # The gate above only covers "storage is not serving yet". It cannot see
        # the other failure mode, which is what actually bit on 2026-07-21: the
        # client mounted the export at 16:30:59Z, storage-server-1's mergerfs
        # union only came up at 19:21:04Z, and the client was left holding a root
        # filehandle from the previous instance. The mount stays 'active' and
        # cached subpaths keep resolving, so every health check looks green —
        # but `ls /media/storage` and `df /media/storage` return ESTALE, every
        # fresh lookup from the root fails, and the kernel logs
        # "NFS: server 10.10.10.2 error: fileid changed" tens of times a day.
        # qBittorrent quietly lost its data handles and parked 2476 of ~2487
        # torrents in missingFiles (data intact on disk, just unreachable), so
        # the whole library stopped seeding for 11 days without anything failing.
        #
        # Nothing detected or repaired that. This does: probe the mount root, and
        # on ESTALE specifically, cycle the mount and bounce the consumers.
        environment.etc."media-storage-watchdog.sh" = {
          mode = "0755";
          text = ''
            #!/usr/bin/env bash
            set -uo pipefail

            MOUNT=/media/storage
            # Services that hold open filehandles on the mount and therefore both
            # (a) pin the old superblock and (b) need restarting once it is
            # replaced. btfs-bridge is partOf qbittorrent, so it follows along.
            CONSUMERS=(qbittorrent sonarr radarr bazarr seerr)

            # Repairing stops the entire media stack, so it must stay rare: at
            # most 3 repairs per 6 h. Same ledger pattern as wireguard-watchdog.
            REPAIR_STATE=/run/media-storage-watchdog-repairs
            MAX_REPAIRS=3
            BACKOFF_WINDOW=21600

            # Probe with a timeout. Distinguish the two failure modes:
            #   ESTALE          -> filehandle is dead, only a remount fixes it
            #   timeout/blocked -> storage is down or slow; the hard mount will
            #                      recover on its own, so do NOT touch it
            ERR=$(${pkgs.coreutils}/bin/timeout 20 ${pkgs.coreutils}/bin/ls "$MOUNT" 2>&1 >/dev/null)
            RC=$?

            if [ "$RC" -eq 0 ]; then
              # Healthy — clear the repair history.
              rm -f "$REPAIR_STATE"
              exit 0
            fi

            if ! printf '%s' "$ERR" | ${pkgs.gnugrep}/bin/grep -qi "stale file handle"; then
              echo "[$(date -Is)] $MOUNT not readable (rc=$RC) but not ESTALE: ''${ERR:-<timeout>} — leaving it to the hard mount"
              exit 0
            fi

            CURRENT_TIME=$(date +%s)
            if [ -f "$REPAIR_STATE" ]; then
              ${pkgs.gawk}/bin/awk -v cutoff="$((CURRENT_TIME - BACKOFF_WINDOW))" '$1 > cutoff' "$REPAIR_STATE" > "$REPAIR_STATE.tmp"
              mv "$REPAIR_STATE.tmp" "$REPAIR_STATE"
              RECENT_REPAIRS=$(wc -l < "$REPAIR_STATE")
            else
              RECENT_REPAIRS=0
            fi

            if [ "$RECENT_REPAIRS" -ge "$MAX_REPAIRS" ]; then
              echo "[$(date -Is)] $MOUNT still ESTALE but suppressing repair — $RECENT_REPAIRS repairs in last $((BACKOFF_WINDOW / 3600))h (max: $MAX_REPAIRS). Needs a human."
              exit 1
            fi
            echo "$CURRENT_TIME" >> "$REPAIR_STATE"

            echo "[$(date -Is)] $MOUNT is ESTALE — stopping consumers and cycling the mount"
            systemctl stop "''${CONSUMERS[@]}"

            systemctl stop media-storage.automount media-storage.mount || true
            # The stale superblock can outlive the unit stop if anything still
            # holds a reference; a lazy umount detaches it either way.
            ${pkgs.util-linux}/bin/umount -l "$MOUNT" 2>/dev/null || true

            systemctl start media-storage.automount
            # Touch the path to fire the automount and pick up a fresh filehandle.
            ${pkgs.coreutils}/bin/timeout 60 ${pkgs.coreutils}/bin/ls "$MOUNT" >/dev/null 2>&1

            if ! ${pkgs.coreutils}/bin/timeout 20 ${pkgs.coreutils}/bin/ls "$MOUNT" >/dev/null 2>&1; then
              echo "[$(date -Is)] remount did NOT clear the stale handle — starting consumers anyway so the UIs come back"
              systemctl start "''${CONSUMERS[@]}"
              exit 1
            fi

            systemctl reset-failed media-storage-ready.service || true
            systemctl start media-storage-ready.service || true
            systemctl start "''${CONSUMERS[@]}"

            echo "[$(date -Is)] $MOUNT remounted cleanly; consumers restarted."
            echo "[$(date -Is)] NOTE: qBittorrent may still hold torrents in missingFiles — force-recheck them (throttle MaxActiveCheckingTorrents first)."
          '';
        };

        systemd.services.media-storage-watchdog = {
          description = "Repair a stale /media/storage NFS filehandle";
          after = [ "network-online.target" "media-storage.automount" ];
          wants = [ "network-online.target" ];

          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.bash}/bin/bash /etc/media-storage-watchdog.sh";
          };
        };

        systemd.timers.media-storage-watchdog = {
          description = "Stale /media/storage watchdog timer";
          wantedBy = [ "timers.target" ];

          timerConfig = {
            # Late enough that the boot-time gate has had its say first.
            OnBootSec = "10min";
            OnUnitActiveSec = "5min";
            Unit = "media-storage-watchdog.service";
          };
        };

        # Gate qbittorrent on the shared media-storage-ready oneshot instead of
        # hard-binding the NFS .mount. bindsTo the .mount turned a boot-time mount
        # failure — storage-server-1 still on its LUKS prompt when download boots
        # first — into a terminal 'dependency' failure that Restart= never
        # retries, leaving the whole download stack dead until started by hand.
        # media-storage-ready blocks until storage is actually readable; Wants
        # (not Requires) means a genuinely dead storage still lets qbt come up
        # after the gate's timeout. Restart=always + the stable export fsid cover
        # stale-handle recovery if the NFS server later bounces.
        systemd.services.qbittorrent = {
          # wg-quick-primary-vpn brings up the primary-vpn interface that
          # qBittorrent binds its BitTorrent socket to (Session\Interface);
          # ordering after it (Wants, not Requires) means the interface exists
          # at start without turning a VPN hiccup into a terminal dep failure.
          wants = [ "media-storage-ready.service" "wg-quick-primary-vpn.service" ];
          after = [ "media-storage-ready.service" "wg-quick-primary-vpn.service" ];

          # Four arenas, not two: libtorrent runs concurrent disk and network
          # threads, so contention matters more here.
          environment = mallocArenas 4;

          # A finite start limit: an unlimited burst (the old StartLimitBurst=0)
          # let qBittorrent crash-loop silently forever without ever entering
          # 'failed', so `systemctl --failed` and monitoring stayed blind to a
          # dead download stack. With the stale-lock auto-clear in the
          # config-merger removing the one known infinite-loop trigger, a unit
          # that still exhausts 5 starts in 5min is genuinely broken and should
          # surface as failed.
          startLimitIntervalSec = 300;
          startLimitBurst = 5;

          # Re-run the config-merger (and thus re-apply the auth whitelist /
          # port / password) whenever the merger script changes, so a deploy
          # picks up whitelist edits without a manual restart.
          restartTriggers = [ config.environment.etc."qbittorrent/config-merger.sh".source ];

          serviceConfig = {
            ExecStart = lib.mkForce "${config.services.qbittorrent.package}/bin/qbittorrent-nox --profile=/var/lib/qBittorrent/ --webui-port=8080";
            # mkForce so the config-merger remains the sole ExecStartPre: newer
            # nixpkgs qbittorrent modules add their own ExecStartPre that installs
            # the declarative serverConfig and would clobber the runtime-managed
            # qBittorrent.conf (VPN port + hashed WebUI password) on every start.
            # (Storage-readiness is handled by the media-storage-ready gate above.)
            ExecStartPre = lib.mkForce "+${pkgs.bash}/bin/bash /etc/qbittorrent/config-merger.sh";
            Restart = "always";
            RestartSec = "5s";

            # Set umask to 002 so files are created with group write permissions (664)
            # and directories with 775. This allows radarr/sonarr to modify files.
            UMask = lib.mkForce "0002";

            # Ensure qbittorrent runs with supplementary groups (including media group)
            SupplementaryGroups = [ "media" ];
          };
        };

        # ProtonVPN port forwarding service
        systemd.services.protonvpn-portforward = {
          description = "ProtonVPN Port Forwarding";
          after = [ "network-online.target" "wg-quick-primary-vpn.service" ];
          wants = [ "network-online.target" ];
          wantedBy = [ "multi-user.target" ];

          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.bash}/bin/bash /etc/protonvpn-portforward.sh";
            RemainAfterExit = false;
          };
        };

        # Timer to refresh port forwarding every 45 seconds (expires after 60s)
        systemd.timers.protonvpn-portforward = {
          description = "ProtonVPN Port Forwarding Refresh Timer";
          wantedBy = [ "timers.target" ];

          timerConfig = {
            OnBootSec = "10s";       # Start 10 seconds after boot
            OnUnitActiveSec = "45s"; # Refresh every 45 seconds
            Unit = "protonvpn-portforward.service";
          };
        };

        # Configure umask for all media services to create files with group write permissions
        systemd.services.radarr = {
          # Wait for storage before scanning root folders (see media-storage-ready).
          wants = [ "media-storage-ready.service" ];
          after = [ "media-storage-ready.service" ];
          environment = dotnetThreadCap // mallocArenas 2;
          serviceConfig = {
            UMask = lib.mkForce "0002";
            SupplementaryGroups = [ "media" "qbittorrent" ];
          };
          preStart = ''
            CONFIG_FILE="/var/lib/radarr/config.xml"
            if [ -f "$CONFIG_FILE" ]; then
              if ! grep -q "<UrlBase>/radarr</UrlBase>" "$CONFIG_FILE"; then
                ${pkgs.gnused}/bin/sed -i 's|<UrlBase></UrlBase>|<UrlBase>/radarr</UrlBase>|g' "$CONFIG_FILE"
                ${pkgs.gnused}/bin/sed -i '/<Config>/a\  <UrlBase>/radarr</UrlBase>' "$CONFIG_FILE" 2>/dev/null || true
              fi
            fi
          '';
        };

        systemd.services.sonarr = {
          # Wait for storage before scanning root folders (see media-storage-ready).
          wants = [ "media-storage-ready.service" ];
          after = [ "media-storage-ready.service" ];
          environment = dotnetThreadCap // mallocArenas 2;
          serviceConfig = {
            UMask = lib.mkForce "0002";
            SupplementaryGroups = [ "media" "qbittorrent" ];
          };
          preStart = ''
            CONFIG_FILE="/var/lib/sonarr/config.xml"
            if [ -f "$CONFIG_FILE" ]; then
              if ! grep -q "<UrlBase>/sonarr</UrlBase>" "$CONFIG_FILE"; then
                ${pkgs.gnused}/bin/sed -i 's|<UrlBase></UrlBase>|<UrlBase>/sonarr</UrlBase>|g' "$CONFIG_FILE"
                ${pkgs.gnused}/bin/sed -i '/<Config>/a\  <UrlBase>/sonarr</UrlBase>' "$CONFIG_FILE" 2>/dev/null || true
              fi
            fi
          '';
        };

        systemd.services.bazarr = {
          # Wait for storage before scanning (see media-storage-ready).
          wants = [ "media-storage-ready.service" ];
          after = [ "media-storage-ready.service" ];
          environment = mallocArenas 2;
          serviceConfig = {
            UMask = lib.mkForce "0002";
            SupplementaryGroups = [ "media" "tv" "movies" "qbittorrent" ];
          };
          preStart = ''
            CONFIG_FILE="/var/lib/bazarr/config/config.ini"
            if [ -f "$CONFIG_FILE" ]; then
              if ! grep -q "^base_url = /bazarr" "$CONFIG_FILE"; then
                ${pkgs.gnused}/bin/sed -i 's|^base_url =.*|base_url = /bazarr|g' "$CONFIG_FILE"
              fi
            fi
          '';
        };

        # Bazarr leaks memory steadily: on 2026-08-02 it had reached 3.6 GB RSS +
        # 4.4 GB swap (peak 5.25 GB, 112 threads) after 11 days of uptime, on a
        # box with 7.7 GB of RAM. That alone drove memory PSI to full avg10=16%,
        # i.e. every other service on the host stalling ~16% of wall-clock — which
        # is what makes the *arr UIs and imports feel slow.
        #
        # A periodic restart is the blunt-but-correct lever here. Deliberately NOT
        # a MemoryMax/MemorySwapMax cgroup cap: on this zram box those count the
        # compressed swap too, and capping the media services that way previously
        # throttled the *arrs into outright API hangs (see the zramSwap comment).
        # Subtitle search is idempotent and stateless across restarts, so losing an
        # in-flight scan costs nothing — the next scheduled scan re-runs it.
        systemd.services.bazarr-restart = {
          description = "Restart bazarr to bound its memory leak";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.systemd}/bin/systemctl restart bazarr.service";
          };
        };

        systemd.timers.bazarr-restart = {
          description = "Weekly bazarr restart timer";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "weekly";
            # Survive a host that was off at the scheduled time.
            Persistent = true;
            # Don't collide with the other weekly maintenance jobs.
            RandomizedDelaySec = "30min";
            Unit = "bazarr-restart.service";
          };
        };

        systemd.services.prowlarr = {
          environment = dotnetThreadCap;
          serviceConfig = {
            UMask = lib.mkForce "0002";
            SupplementaryGroups = [ "media" ];
          };
          preStart = ''
            CONFIG_FILE="/var/lib/private/prowlarr/config.xml"
            if [ -f "$CONFIG_FILE" ]; then
              if ! grep -q "<UrlBase>/prowlarr</UrlBase>" "$CONFIG_FILE"; then
                ${pkgs.gnused}/bin/sed -i 's|<UrlBase></UrlBase>|<UrlBase>/prowlarr</UrlBase>|g' "$CONFIG_FILE"
                ${pkgs.gnused}/bin/sed -i '/<Config>/a\  <UrlBase>/prowlarr</UrlBase>' "$CONFIG_FILE" 2>/dev/null || true
              fi
            fi
          '';
        };

        # nixpkgs 26.05 renamed jellyseerr -> seerr. The rename alias keeps
        # services.jellyseerr working, but the *unit* is now seerr.service:
        # overriding systemd.services.jellyseerr materialised an orphan unit with
        # no ExecStart ("Service has no ExecStart=. Refusing.") while these
        # settings silently stopped applying to the service that actually runs.
        systemd.services.seerr = {
          serviceConfig = {
            UMask = lib.mkForce "0002";
            SupplementaryGroups = [ "media" "tv" "movies" ];
          };
        };

        # BTFS Bridge: watches qBittorrent for "stream" category and mounts via BTFS
        systemd.services.btfs-bridge = {
          description = "BTFS Bridge - qBittorrent to BTFS streaming";
          after = [ "network-online.target" "btfs-restore.service" "qbittorrent.service" ];
          wants = [ "network-online.target" ];
          requires = [ "qbittorrent.service" ];
          # partOf so a qbittorrent *restart* propagates a restart here instead
          # of just stopping us: protonvpn-portforward restarts qbittorrent when
          # the forwarded port changes, and with requires= alone that left
          # btfs-bridge dead (requires propagates stop, never re-start).
          # wantedBy qbittorrent.service also pull-starts us whenever qbittorrent
          # comes up, not only at boot.
          partOf = [ "qbittorrent.service" ];
          wantedBy = [ "multi-user.target" "qbittorrent.service" ];

          serviceConfig = {
            ExecStart = "${pkgs.btfs-bridge}/bin/btfs-bridge --qbt-host 127.0.0.1 --qbt-port 8080 --qbt-username admin --qbt-password-file ${config.sops.secrets."qbittorrent/webui/password".path} --category stream --poll-interval 15";
            Restart = "always";
            RestartSec = "10s";
            StateDirectory = "btfs-bridge";
          };
        };

        # Deluge configuration initialization script
        environment.etc."deluge/init-config.sh" = {
          mode = "0755";
          text = ''
            #!/usr/bin/env bash
            set -euo pipefail

            CONFIG_DIR="/var/lib/deluge/.config/deluge"
            CORE_CONF="$CONFIG_DIR/core.conf"
            WEB_CONF="$CONFIG_DIR/web.conf"
            AUTH_FILE="$CONFIG_DIR/auth"

            # Ensure config directory exists
            mkdir -p "$CONFIG_DIR"
            chown -R deluge:deluge "$CONFIG_DIR"

            # Initialize core.conf if it doesn't exist
            if [ ! -f "$CORE_CONF" ]; then
              cat > "$CORE_CONF" <<'EOF'
{
  "file": 1,
  "format": 1,
  "download_location": "/media/downloads/complete",
  "move_completed": true,
  "move_completed_path": "/media/downloads/complete",
  "torrentfiles_location": "/media/downloads/downloading",
  "copy_torrent_file": true,
  "listen_interface": "primary-vpn",
  "outgoing_interface": "primary-vpn",
  "listen_ports": [15234, 15234],
  "random_port": false,
  "max_connections_global": 500,
  "max_connections_per_torrent": 100,
  "max_upload_slots_global": 50,
  "max_upload_slots_per_torrent": 4,
  "max_active_downloading": 10,
  "max_active_seeding": 20,
  "max_active_limit": 20,
  "dont_count_slow_torrents": true,
  "queue_new_to_top": true,
  "stop_seed_at_ratio": true,
  "stop_seed_ratio": 2.0,
  "remove_seed_at_ratio": false,
  "cache_size": 512,
  "cache_expiry": 300,
  "dht": true,
  "upnp": false,
  "natpmp": false,
  "utpex": true,
  "lsd": false,
  "enc_prefer_rc4": true,
  "enc_level": 1,
  "enc_in_policy": 1,
  "enc_out_policy": 1,
  "max_download_speed": -1.0,
  "max_upload_speed": -1.0,
  "max_half_open_connections": 50,
  "max_connections_per_second": 20,
  "prioritize_first_last_pieces": true,
  "sequential_download": false,
  "pre_allocate_storage": false,
  "add_paused": false,
  "auto_managed": true,
  "compact_allocation": false,
  "enabled_plugins": [],
  "allow_remote": true,
  "daemon_port": 58846
}
EOF
              chown deluge:deluge "$CORE_CONF"
              chmod 600 "$CORE_CONF"
              echo "Created initial core.conf"
            fi

            # Initialize web.conf if it doesn't exist
            if [ ! -f "$WEB_CONF" ]; then
              cat > "$WEB_CONF" <<'EOF'
{
  "file": 1,
  "format": 1,
  "port": 8112,
  "enabled_plugins": [],
  "pwd_salt": "deluge",
  "pwd_sha1": "67b183a3025b68ac0f8edf8f3157f67b7814721e",
  "session_timeout": 3600,
  "sessions": {},
  "sidebar_show_zero": false,
  "sidebar_multiple_filters": true,
  "show_session_speed": true,
  "show_sidebar": true,
  "theme": "gray",
  "default_daemon": "127.0.0.1:58846",
  "https": false,
  "interface": "0.0.0.0",
  "base": "/",
  "first_login": true
}
EOF
              chown deluge:deluge "$WEB_CONF"
              chmod 600 "$WEB_CONF"
              echo "Created initial web.conf"
            fi

            # Initialize auth file if it doesn't exist (username: admin, password: deluge)
            if [ ! -f "$AUTH_FILE" ]; then
              echo "admin:deluge:10" > "$AUTH_FILE"
              chown deluge:deluge "$AUTH_FILE"
              chmod 600 "$AUTH_FILE"
              echo "Created initial auth file"
            fi

            # Initialize hostlist.conf if it doesn't exist
            HOSTLIST_CONF="$CONFIG_DIR/hostlist.conf"
            if [ ! -f "$HOSTLIST_CONF" ]; then
              cat > "$HOSTLIST_CONF" <<'EOF'
{
  "file": 1,
  "format": 1,
  "hosts": [
    [
      "localclient",
      "127.0.0.1",
      58846,
      "admin",
      "deluge"
    ]
  ]
}
EOF
              chown deluge:deluge "$HOSTLIST_CONF"
              chmod 600 "$HOSTLIST_CONF"
              echo "Created initial hostlist.conf"
            fi
          '';
        };

        # Configure Deluge services. Gated on the module: with deluge disabled,
        # bare serviceConfig overrides still emit a deluged.service that has no
        # ExecStart, which systemd refuses to load on every boot.
        systemd.services.deluged = lib.mkIf config.services.deluge.enable {
          serviceConfig = {
            ExecStartPre = "+${pkgs.bash}/bin/bash /etc/deluge/init-config.sh";
            UMask = lib.mkForce "0002";
            SupplementaryGroups = [ "media" ];
          };
        };

        systemd.services.delugeweb = lib.mkIf config.services.deluge.enable {
          serviceConfig.UMask = lib.mkForce "0002";
        };

        # Single mount point for the whole storage pool, plus compatibility
        # symlinks so the apps keep their existing paths. Because /media/downloads,
        # /media/movies and /media/tv now resolve into ONE NFS mount
        # (/media/storage), Sonarr/Radarr see the download dir and the library on
        # the same st_dev and HARDLINK imports instead of copying the file back
        # over NFS. L+ force-replaces the old (now stale) empty mountpoint dirs
        # with symlinks on activation.
        systemd.tmpfiles.rules = [
          "d /media/storage 0755 root root -"
          "L+ /media/downloads - - - - /media/storage/downloads"
          "L+ /media/movies - - - - /media/storage/media/Movies"
          "L+ /media/tv - - - - /media/storage/media/TV"
        ];

        # NFS mounts of the storage server, which exports a
        # mergerfs (FUSE) union from /media/storage/*.
        #
        # ─────────────────────────────────────────────────────────────────────
        #  DO NOT set lookupcache=pos or lookupcache=all on these mounts.
        # ─────────────────────────────────────────────────────────────────────
        #
        # The Linux NFS client caches directory entries (dentries) per the
        # `lookupcache` option (see nfs(5)):
        #   all  (kernel default): cache positive AND negative dir entries until
        #                          the parent dir's attribute cache expires
        #   pos                  : cache positive entries (same expiry)
        #   none                 : revalidate dir entries before every use
        #
        # knfsd serves a large mergerfs directory via READDIR in cookie-paged
        # chunks. FUSE's readdir-offset/cookie handling is fragile, so the client
        # can latch onto a PARTIAL or EMPTY listing for a directory. With
        # lookupcache=pos/all it then keeps serving that truncated listing until
        # the dir attribute cache expires, so files intermittently "vanish".
        # Sonarr/Radarr read the library through this mount, see whole series as
        # missing, and re-download hundreds of files that already exist on disk.
        # Observed 2026-06: a /media/tv listing dropped 150 -> 132 dirs
        # (entire series gone: The Flash, The Vampire Diaries, Westworld, ...),
        # which triggered ~460 redundant grabs.
        #
        # lookupcache=none forces revalidation, so a partial listing is never
        # served stale. It is the ONLY value proven reliable on this
        # mergerfs + NFS + kernel combination. It was previously set, then
        # "optimised" to pos in commit d790c5f3 on the theory that server-side
        # inodecalc=path-hash + noforget made client caching safe. They do NOT:
        # the fault is the CLIENT dentry cache, not server inodes. Reverted.
        # Refs: mergerfs mkdocs/docs/remote_filesystems.md (server-side
        # noforget + inodecalc=path-hash + fsid, which we already do) and nfs(5)
        # (lookupcache). mergerfs's own docs give no client recommendation and
        # warn that "NFS and FUSE do not always work perfectly together".
        #
        # PERFORMANCE IS LARGELY PRESERVED. lookupcache only governs
        # name->handle (LOOKUP) caching; it does NOT control attribute caching.
        # We keep every throughput option and sacrifice the modest LOOKUP cache
        # plus READDIRPLUS batching (see nordirplus below):
        #   - nconnect=8             parallel TCP connections (throughput)
        #   - rsize/wsize=1MiB       large transfers
        #   - acreg*/acdir* caching  cached stat() -> fast *arr/Jellyfin scans
        #   - nordirplus (NEW)       READDIRPLUS OFF: names-only READDIR pages
        #                            can't silently truncate under mergerfs load
        #                            (the ~460 re-download incident's mechanism);
        #                            per-entry LOOKUPs fail loudly instead. Small
        #                            cold-scan cost, pipelined over nconnect=8.
        #   - async (downloads only) faster writes; safe, qBittorrent verifies
        #   - hard                   retry on server hiccups (no data loss)
        # ONE mount of the mergerfs pool root, exported just for this host (see
        # home-storage-server-1 exports). Replaces the previous three subdir
        # mounts so that the download dir and the *arr library share a single
        # st_dev -> imports HARDLINK (server-side metadata op) instead of copying
        # the file back over NFS. /media/{downloads,movies,tv} are symlinks into
        # this mount (tmpfiles above) so app paths are unchanged.
        #
        # Target 10.10.10.2 = storage's jumbo (MTU 9000, br-storage) IP, keeping
        # the bulk NFS traffic on the isolated fast path off the LAN br0. To fall
        # back to the LAN, use the storage server's homeLan ip (the root export also
        # allows download-server-1.lan).
        #
        # async dropped (the old downloads-only knob): one mount can't be both
        # async and sync, and with hardlinks the import writes ~nothing anyway.
        # nconnect raised 4 -> 8. lookupcache=none retained (mandatory — see the
        # block comment above). softreval + hard + TimeoutSec=120 as before.
        systemd.mounts = [
          {
            what = "10.10.10.2:/media/storage";
            where = "/media/storage";
            type = "nfs";
            options = "rw,hard,softreval,tcp,nfsvers=4.2,rsize=1048576,wsize=1048576,timeo=600,retrans=2,noatime,nodiratime,nconnect=8,lookupcache=none,nordirplus,acregmin=3,acregmax=30,acdirmin=5,acdirmax=30";
            mountConfig.TimeoutSec = "120";  # ride out a scrub stall; not infinity (hard already blocks established I/O)
            wantedBy = [ ];
            requires = [ "network-online.target" ];
            after = [ "network-online.target" ];
          }
        ];

        systemd.automounts = [
          {
            where = "/media/storage";
            wantedBy = [ "multi-user.target" ];
          }
        ];

        # Turn on virtio-net multiqueue (the device offers 4 queues but Linux
        # uses 1 until told). Spreads NIC softirq across the 4 vCPUs under the
        # many parallel torrent + NFS streams. Matches by driver -> both NICs.
        systemd.services.virtio-nic-multiqueue = {
          description = "Enable virtio-net multiqueue on all virtio NICs";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          path = [ pkgs.ethtool pkgs.coreutils pkgs.gawk ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            for dev in /sys/class/net/*; do
              name=$(basename "$dev")
              [ -e "$dev/device/driver" ] || continue
              case "$(readlink "$dev/device/driver")" in *virtio*) ;; *) continue ;; esac
              max=$(ethtool -l "$name" 2>/dev/null | awk '/^Combined:/{print $2; exit}')
              [ -n "$max" ] && [ "$max" -gt 1 ] && ethtool -L "$name" combined "$max" || true
            done
          '';
        };

        # Generate self-signed certificate for nginx
        systemd.services.nginx-self-signed-cert = {
          description = "Generate self-signed certificate for nginx";
          wantedBy = [ "multi-user.target" ];
          before = [ "nginx.service" ];
          script = ''
            CERT_DIR="/var/lib/nginx-certs"
            mkdir -p "$CERT_DIR"

            # SANs cover the LAN name plus the per-app *.alison-jenkins.com
            # subdomains served by the reverse proxy below.
            SANS="DNS:download-server-1.lan,DNS:sonarr.alison-jenkins.com,DNS:radarr.alison-jenkins.com,DNS:prowlarr.alison-jenkins.com,DNS:bazarr.alison-jenkins.com,DNS:qbittorrent.alison-jenkins.com"

            # Regenerate when the cert is missing or does not yet carry every
            # required SAN (e.g. after adding a new subdomain to the list).
            NEED_REGEN=0
            if [ ! -f "$CERT_DIR/cert.pem" ] || [ ! -f "$CERT_DIR/key.pem" ]; then
              NEED_REGEN=1
            else
              for d in download-server-1.lan sonarr.alison-jenkins.com radarr.alison-jenkins.com prowlarr.alison-jenkins.com bazarr.alison-jenkins.com qbittorrent.alison-jenkins.com; do
                if ! ${pkgs.openssl}/bin/openssl x509 -in "$CERT_DIR/cert.pem" -noout -text | grep -q "DNS:$d"; then
                  NEED_REGEN=1
                fi
              done
            fi

            if [ "$NEED_REGEN" -eq 1 ]; then
              ${pkgs.openssl}/bin/openssl req -x509 -newkey rsa:4096 \
                -keyout "$CERT_DIR/key.pem" \
                -out "$CERT_DIR/cert.pem" \
                -days 3650 -nodes \
                -subj "/CN=download-server-1.lan" \
                -addext "subjectAltName=$SANS"
              chown nginx:nginx "$CERT_DIR/key.pem"
              chown nginx:nginx "$CERT_DIR/cert.pem"
              chmod 600 "$CERT_DIR/key.pem"
              chmod 644 "$CERT_DIR/cert.pem"
            fi
          '';
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
        };

        services = {
          logrotate.checkConfig = false;

          # NFS client support - required for NFS mounts to work
          rpcbind.enable = true;  # Required for NFS

          prometheus.exporters.nginx.scrapeUri = "http://127.0.0.1:8081/nginx_status";

          nginx = {
            enable = true;
            # nginx 1.30.7 fixes the HTTP/2 flaws CVE-2026-123007 and
            # CVE-2026-123633; the pinned nixpkgs still has 1.30.6. The
            # override switches itself off once nixpkgs catches up; drop it
            # then (see pins/registry.json).
            package =
              if lib.versionAtLeast pkgs.nginxStable.version "1.30.7" then
                pkgs.nginxStable
              else
                pkgs.nginxStable.overrideAttrs (_: rec {
                  version = "1.30.7";
                  src = pkgs.fetchurl {
                    url = "https://nginx.org/download/nginx-${version}.tar.gz";
                    hash = "sha256-JWW1yDcFDpWPcPsPc8SOK8pFQq00n9NW9G+wxyYQvG4=";
                  };
                });
            recommendedProxySettings = true;
            recommendedTlsSettings = true;
            recommendedOptimisation = true;
            recommendedGzipSettings = true;

            virtualHosts."download-server-1.lan" = {
              forceSSL = true;
              sslCertificate = "/var/lib/nginx-certs/cert.pem";
              sslCertificateKey = "/var/lib/nginx-certs/key.pem";

              locations = {
                "/qbittorrent/" = {
                  proxyPass = "http://127.0.0.1:8080/";
                  extraConfig = ''
                    proxy_set_header Host 127.0.0.1:8080;
                    proxy_set_header X-Forwarded-Host $http_host;
                    proxy_set_header X-Forwarded-For $remote_addr;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header Referer "";
                    proxy_cookie_path / /qbittorrent;
                    proxy_redirect / /qbittorrent/;
                    proxy_set_header X-Frame-Options SAMEORIGIN;
                  '';
                };

                "/radarr/" = {
                  proxyPass = "http://127.0.0.1:7878/radarr/";
                  extraConfig = ''
                    proxy_set_header X-Forwarded-Host $host;
                    proxy_set_header X-Forwarded-Server $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  '';
                };

                "/sonarr/" = {
                  proxyPass = "http://127.0.0.1:8989/sonarr/";
                  extraConfig = ''
                    proxy_set_header X-Forwarded-Host $host;
                    proxy_set_header X-Forwarded-Server $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  '';
                };

                "/bazarr/" = {
                  proxyPass = "http://127.0.0.1:6767/bazarr/";
                  extraConfig = ''
                    proxy_set_header X-Forwarded-Host $host;
                    proxy_set_header X-Forwarded-Server $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  '';
                };

                "/prowlarr/" = {
                  proxyPass = "http://127.0.0.1:9696/prowlarr/";
                  extraConfig = ''
                    proxy_set_header X-Forwarded-Host $host;
                    proxy_set_header X-Forwarded-Server $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  '';
                };

                "/jellyseerr" = {
                  proxyPass = "http://127.0.0.1:5055";
                  extraConfig = ''
                    proxy_set_header X-Forwarded-Host $host;
                    proxy_set_header X-Forwarded-Server $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                    proxy_redirect ~^/(.*)$ /jellyseerr/$1;
                    rewrite ^/jellyseerr(/.*)$ $1 break;
                    rewrite ^/jellyseerr$ / break;
                  '';
                };

                # Jellyseerr static assets and API (Next.js at root paths)
                "~ ^/(api/v1/|_next/|apple-touch-icon|favicon|logo)" = {
                  proxyPass = "http://127.0.0.1:5055";
                  extraConfig = ''
                    proxy_set_header X-Forwarded-Host $host;
                    proxy_set_header X-Forwarded-Server $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  '';
                };

                "/flaresolverr/" = {
                  proxyPass = "http://127.0.0.1:8191/";
                  extraConfig = ''
                    proxy_set_header X-Forwarded-Host $host;
                    proxy_set_header X-Forwarded-Server $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  '';
                };

              };
            };

            # stub_status for prometheus-nginx-exporter on a loopback-only plain
            # HTTP listener. It used to sit inside the forceSSL vhost, so the
            # exporter's http://localhost/nginx_status got a 301 to https and
            # nginx_up stayed 0.
            virtualHosts."nginx-status" = {
              listen = [
                { addr = "127.0.0.1"; port = 8081; }
                { addr = "[::1]"; port = 8081; }
              ];
              locations."/nginx_status".extraConfig = ''
                stub_status on;
                access_log off;
                allow 127.0.0.1;
                allow ::1;
                deny all;
              '';
            };

            # Per-app subdomains (DNS records in the home-cluster CoreDNS point
            # these names at this host). The *arr apps keep their UrlBase, so the
            # bare subdomain just redirects to the app's base path; that preserves
            # existing inter-app integrations (e.g. Prowlarr -> Sonarr/Radarr).
            virtualHosts."sonarr.alison-jenkins.com" = {
              forceSSL = true;
              sslCertificate = "/var/lib/nginx-certs/cert.pem";
              sslCertificateKey = "/var/lib/nginx-certs/key.pem";
              locations = {
                "/" = {
                  return = "302 /sonarr/";
                };
                "/sonarr/" = {
                  proxyPass = "http://127.0.0.1:8989/sonarr/";
                  extraConfig = ''
                    proxy_set_header X-Forwarded-Host $host;
                    proxy_set_header X-Forwarded-Server $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  '';
                };
              };
            };

            virtualHosts."radarr.alison-jenkins.com" = {
              forceSSL = true;
              sslCertificate = "/var/lib/nginx-certs/cert.pem";
              sslCertificateKey = "/var/lib/nginx-certs/key.pem";
              locations = {
                "/" = {
                  return = "302 /radarr/";
                };
                "/radarr/" = {
                  proxyPass = "http://127.0.0.1:7878/radarr/";
                  extraConfig = ''
                    proxy_set_header X-Forwarded-Host $host;
                    proxy_set_header X-Forwarded-Server $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  '';
                };
              };
            };

            virtualHosts."prowlarr.alison-jenkins.com" = {
              forceSSL = true;
              sslCertificate = "/var/lib/nginx-certs/cert.pem";
              sslCertificateKey = "/var/lib/nginx-certs/key.pem";
              locations = {
                "/" = {
                  return = "302 /prowlarr/";
                };
                "/prowlarr/" = {
                  proxyPass = "http://127.0.0.1:9696/prowlarr/";
                  extraConfig = ''
                    proxy_set_header X-Forwarded-Host $host;
                    proxy_set_header X-Forwarded-Server $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  '';
                };
              };
            };

            virtualHosts."bazarr.alison-jenkins.com" = {
              forceSSL = true;
              sslCertificate = "/var/lib/nginx-certs/cert.pem";
              sslCertificateKey = "/var/lib/nginx-certs/key.pem";
              locations = {
                "/" = {
                  return = "302 /bazarr/";
                };
                "/bazarr/" = {
                  proxyPass = "http://127.0.0.1:6767/bazarr/";
                  extraConfig = ''
                    proxy_set_header X-Forwarded-Host $host;
                    proxy_set_header X-Forwarded-Server $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  '';
                };
              };
            };

            # qBittorrent has no UrlBase, so it is served directly at the
            # subdomain root.
            virtualHosts."qbittorrent.alison-jenkins.com" = {
              forceSSL = true;
              sslCertificate = "/var/lib/nginx-certs/cert.pem";
              sslCertificateKey = "/var/lib/nginx-certs/key.pem";
              locations."/" = {
                proxyPass = "http://127.0.0.1:8080/";
                extraConfig = ''
                  proxy_set_header Host 127.0.0.1:8080;
                  proxy_set_header X-Forwarded-Host $http_host;
                  proxy_set_header X-Forwarded-For $remote_addr;
                  proxy_set_header X-Forwarded-Proto $scheme;
                  proxy_set_header X-Frame-Options SAMEORIGIN;
                '';
              };
            };
          };

          bazarr = {
            enable = true;
            openFirewall = true;
          };

          flaresolverr = {
            enable = true;
            package = pkgs.unstable.flaresolverr;
            openFirewall = true;
          };

          i2pd = {
            enable = true;
            settings.sam.enabled = true;
          };

          # Renamed from services.jellyseerr in nixpkgs 26.05; the rename alias
          # still accepts the old name, but the unit is seerr.service (see the
          # systemd.services.seerr override below).
          seerr = {
            enable = true;
            openFirewall = true;
          };

          radarr = {
            enable = true;
            openFirewall = true;
          };

          sonarr = {
            enable = true;
            openFirewall = true;
          };

          prowlarr = {
            enable = true;
            openFirewall = true;
            settings.log.level = "info";
          };

          qbittorrent = {
            enable = true;
            openFirewall = true;
            package = pkgs.qbittorrent-nox;  # stock nixpkgs 26.05 (5.2.1, libtorrent 2.0.x)
            # NOTE: Don't set torrentingPort - it overrides config file via command line
            # The port is dynamically set by protonvpn-portforward.service

            serverConfig = {
              Application = {
                "FileLogger\\Age" = 1;
                "FileLogger\\AgeType" = 1;
                "FileLogger\\Backup" = true;
                "FileLogger\\DeleteOld" = true;
                "FileLogger\\Enabled" = true;
                "FileLogger\\MaxSizeBytes" = 10485760;  # 10MB
                "FileLogger\\Path" = "/var/lib/qBittorrent/qBittorrent/data/logs";
              };

              BitTorrent = {
                MergeTrackersEnabled = true;
                "Session\\AddExtensionToIncompleteFiles" = true;
                "Session\\AddTorrentToTopOfQueue" = true;
                "Session\\AnonymousModeEnabled" = true;  # Hide client fingerprint from peers/trackers
                "Session\\DefaultSavePath" = "/media/downloads/complete";
                "Session\\DisableAutoTMMByDefault" = false;
                "Session\\DisableAutoTMMTriggers\\CategorySavePathChanged" = false;
                "Session\\DisableAutoTMMTriggers\\DefaultSavePathChanged" = false;
                "Session\\ExcludedFileNames" = "";
                "Session\\GlobalMaxRatio" = 2;
                "Session\\MaxRatioAction" = 0;  # Pause torrent after hitting ratio (Sonarr/Radarr handle cleanup)
                "Session\\I2P\\Enabled" = false;  # Temporarily disabled to debug crashes
                "Session\\I2P\\MixedMode" = true;
                "Session\\IgnoreSlowTorrentsForQueueing" = true;
                "Session\\IncludeOverheadInLimits" = true;
                "Session\\Interface" = "primary-vpn";
                "Session\\InterfaceName" = "primary-vpn";
                "Session\\MaxActiveCheckingTorrents" = 2;
                "Session\\MaxActiveDownloads" = 10;  # Increased from 5
                "Session\\MaxActiveTorrents" = 20;   # Increased from 10
                "Session\\MaxActiveUploads" = 20;    # Increased from 15
                # NOTE: Session\Port is NOT set here - it's dynamically configured by
                # protonvpn-portforward.service based on the NAT-PMP assigned port
                "Session\\Preallocation" = false;
                "Session\\QueueingSystemEnabled" = true;
                "Session\\SSL\\Port" = 51603;
                "Session\\SlowTorrentsDownloadRate" = 10;   # Lowered from 100 (KB/s) - less aggressive
                "Session\\SlowTorrentsUploadRate" = 1;    # Lowered from 5 (KB/s) - less aggressive
                "Session\\SlowTorrentsInactivityTimer" = 30;  # Mark stalled torrents as slow after 30s (default 60)
                "Session\\SubcategoriesEnabled" = true;
                "Session\\Tags" = "arch, linux, nixos";
                "Session\\TempPath" = "/media/downloads/downloading";
                "Session\\TempPathEnabled" = true;
                "Session\\UseCategoryPathsInManualMode" = true;
                "Session\\UseUnwantedFolder" = true;

                # Disk cache settings (optimized for NFS performance)
                "Session\\DiskCacheSize" = 512;                    # 512 MB cache (can increase with NFS)
                "Session\\DiskCacheTTL" = 300;                     # Keep in cache for 5 minutes
                "Session\\UseOSCache" = true;                      # Use OS cache with NFS (better performance)

                # File handling optimizations
                "Session\\FilePoolSize" = 500;                     # Keep more files open for better performance

                # Connection limits. Kept low on purpose: a startup burst of
                # thousands of new peer flows (conntrack 200 -> 16k in 30s)
                # made the Proton WireGuard server stop answering handshakes
                # for 30+ minutes. Enforced on every start by config-merger.sh.
                "Session\\MaxConnections" = 200;                   # Global connection limit
                "Session\\MaxConnectionsPerTorrent" = 40;          # Per-torrent connection limit
                "Session\\ConnectionSpeed" = 5;                    # New outgoing connections per second (default 30)
                "Session\\MaxConcurrentHTTPAnnounces" = 10;        # Parallel tracker announces (default 50)
                "Session\\MaxUploads" = 50;                        # Global upload slots
                "Session\\MaxUploadsPerTorrent" = 4;               # Per-torrent upload slots

                # Performance settings
                "Session\\AnnounceToAllTiers" = true;              # Better peer discovery
                "Session\\AnnounceToAllTrackers" = false;          # One tracker per tier; all-trackers multiplied the startup announce burst
                "Session\\AsyncIOThreadsCount" = 8;                # More async I/O threads for network storage
                "Session\\SendBufferWatermark" = 5120;             # 5 MB send buffer
                "Session\\SendBufferLowWatermark" = 512;           # 512 KB low watermark
                "Session\\SocketBacklogSize" = 30;                 # Connection queue size

                # Protocol settings
                "Session\\uTPRateLimited" = true;                  # Rate limit uTP protocol
                "Session\\uTP_mix_mode" = 0;                       # Prefer TCP over uTP (better for VPN)
                # DHT and uTP are UDP: they pushed conntrack to 12k-16k and got
                # the Proton server to drop us even with the caps above. TCP
                # only + no DHT held ~600 flows. Enforced by config-merger.sh.
                "Session\\BTProtocol" = "TCP";                     # TCP only, no uTP
                "Session\\DHTEnabled" = false;                     # No DHT; trackers + PeX find peers
                "Session\\PeXEnabled" = true;                      # Enable Peer Exchange
                "Session\\LSDEnabled" = false;                     # Disable LSD (doesn't work over VPN)

                # Reliability settings
                "Session\\SaveResumeDataInterval" = 5;             # Save resume data every 5 minutes
                "Session\\StopTrackerTimeout" = 2;                 # Don't wait long when stopping torrents

                # Encryption settings (for privacy)
                "Session\\Encryption" = 1;                         # Prefer encrypted connections

                # Additional connectivity settings to prevent stalls
                "Session\\OutgoingPortsMin" = 0;                   # Use random ports for outgoing connections
                "Session\\OutgoingPortsMax" = 0;                   # Use random ports for outgoing connections
                "Session\\RefreshInterval" = 1500;                 # Refresh interval in ms (default)
                "Session\\ResumeDataStorageType" = "SQLite";       # Use SQLite for better reliability
              };

              Core = {
                AutoDeleteAddedTorrentFile = "Never";
              };

              LegalNotice = {
                Accepted = true;
              };

              Meta = {
                MigrationVersion = 8;
              };

              Preferences = {
                "Advanced\\RecheckOnCompletion" = false;           # Disabled to reduce I/O load on network shares
                "Advanced\\SaveResumeDataInterval" = 5;            # Save resume data every 5 minutes
                "Advanced\\RecheckAfterFileMove" = false;          # Don't recheck after moving files
                "General\\Locale" = "en";
                "MailNotification\\req_auth" = true;
                # Whitelist localhost (IPv4 + IPv6 loopback, nginx reverse
                # proxy) and the specific IPs allowed through the firewall for
                # port 8080. See qbtAuthWhitelist in the let block.
                "WebUI\\AuthSubnetWhitelist" = qbtAuthWhitelist;
                "WebUI\\AuthSubnetWhitelistEnabled" = true;
                "WebUI\\Port" = 8080;
                "WebUI\\Username" = "admin";
                # Disabled because qBittorrent sits behind nginx reverse proxy which
                # rewrites the Host header and origin, breaking both validations
                "WebUI\\HostHeaderValidation" = false;
                "WebUI\\CSRFProtection" = false;
              };

              RSS = {
                "AutoDownloader\\DownloadRepacks" = true;
                "AutoDownloader\\SmartEpisodeFilter" = "s(\\d+)e(\\d+), (\\d+)x(\\d+), \"(\\d{4}[.\\-]\\d{1,2}[.\\-]\\d{1,2})\", \"(\\d{1,2}[.\\-]\\d{1,2}[.\\-]\\d{4})\"";
              };
            };
          };

          deluge = {
            enable = false;
            openFirewall = true;
            web.enable = true;
            web.port = 8112;
            dataDir = "/var/lib/deluge";
          };

          privoxy = {
            enable = false;
            enableTor = true;

            settings = {
              listen-address = "0.0.0.0:8118";
              forward-socks5 = ".onion localhost:9050 .";
            };
          };

          proxyVpnGateway = {
            enable = true;
            vpnInterface = "primary-vpn";
            proxy.authFile = config.sops.secrets."microsocks/auth".path;

            lanSubnets = [
              "192.168.1.0/24"
              # Isolated jumbo storage network (br-storage) to
              # home-storage-server-1. Without this the VPN killswitch's
              # output chain (policy drop) blocks NFS to 10.10.10.2.
              "10.10.10.0/24"
            ];

            # lan0/stor0 are pinned by MAC (systemd.network.links below), so
            # they survive a change of hypervisor or PCI layout. The first
            # entry must be the LAN NIC: microsocks binds to its address.
            # enp1s0/enp7s0 are the pre-rename names. They keep SSH, NFS and
            # DNS working if this is switched to before the reboot that
            # applies the rename. Remove them after the cloud-hypervisor
            # cutover.
            lanInterfaces = [
              "lan0"
              "stor0"
              "tailscale0"
              "enp1s0"
              "enp7s0"
            ];

            vpnEndpoints = [ "${vpnEndpointIP}:${vpnEndpointPort}" ];

            allowedServices = [
              {
                port = 443;
                sources = qbittorrentAllowedIPs;
              }
              {
                port = 6767;
                sources = qbittorrentAllowedIPs;
              }
              {
                port = 8080;
                sources = qbittorrentAllowedIPs;
              }
              {
                port = 8112;
                sources = qbittorrentAllowedIPs;
              }
              {
                port = 5055;
                sources = k8sNodeIPs ++ qbittorrentAllowedIPs;
              }
              {
                port = 7878;
                sources = qbittorrentAllowedIPs;
              }
              {
                port = 8989;
                sources = qbittorrentAllowedIPs;
              }
              {
                port = 9696;
                sources = qbittorrentAllowedIPs;
              }
              # Prometheus exporters (scraped by the k8s cluster + LAN admins)
              { port = 9100; sources = monitoringSources; }  # node exporter
              { port = 9558; sources = monitoringSources; }  # systemd exporter
              { port = 9113; sources = monitoringSources; }  # nginx exporter
              { port = 9586; sources = monitoringSources; }  # wireguard exporter
              { port = 9707; sources = monitoringSources; }  # exportarr radarr
              { port = 9708; sources = monitoringSources; }  # exportarr sonarr
              { port = 9709; sources = monitoringSources; }  # exportarr bazarr
              { port = 9710; sources = monitoringSources; }  # exportarr prowlarr
            ]
            # The web UIs above, from the admin devices over Tailscale.
            ++ map (port: {
              inherit port;
              sources = qbittorrentAllowedTailnetIPs;
              interfaces = [ "tailscale0" ];
            }) [ 443 6767 8080 8112 5055 7878 8989 9696 ];

            vpnIncomingPorts = {
              tcp = [ "10000-65535" ];
              udp = [ "10000-65535" ];
            };

            # LAN-facing recursive resolver. Upstream queries egress via
            # the primary-vpn WireGuard tunnel (wg-quick installs a
            # default route via that interface when AllowedIPs=0.0.0.0/0).
            # CoreDNS in home-cluster-1 forwards `.` here.
            lanDns = {
              enable = true;
              listenAddresses = lanAddresses;
              allowSubnets = [
                "192.168.1.0/24"   # LAN clients
                "10.42.0.0/16"     # home-cluster-1 pod CIDR (CoreDNS)
              ];
              # Defaults to Quad9 + Cloudflare DoT — leave as-is.
            };

            exceptions = {
              dnsServers = [
                "149.112.112.112"
                "192.168.1.1"
                hostResolver
              ];

              domains = {
                nix = [
                  "cache.nixcache.org"
                  "cache.nixos.org"
                  "channels.nixos.org"
                  "jovian.cachix.org"
                  "nix-community.cachix.org"
                  "nix-gaming.cachix.org"
                  "nixpkgs-wayland.cachix.org"
                  "fenix.cachix.org"
                ];
              };
            };
          };
        };

        sops = {
          defaultSopsFile = self + "/secrets/main.enc.yaml";
          defaultSopsFormat = "yaml";
          age.sshKeyPaths = [ "/persistence/etc/ssh/keys/ssh_host_ed25519_key" ];
          secrets = {
            # "myservice/my_subdir/my_secret" = {
            #   mode = "0400";
            #   owner = config.users.users.nobody.name;
            #   group = config.users.users.nobody.group;
            #   restartUnits = ["example.service"];
            #   path = "/a/secret/path.yaml";
            #   format = "yaml"; # can be yaml, json, ini, dotenv, binary
            # };

            "primary-vpn" = {
              # restartUnits = ["example.service"];
              format = "yaml";
              group = config.users.users.root.group;
              mode = "0400";
              owner = config.users.users.root.name;
              path = "/etc/wireguard/primary-vpn.conf";
              sopsFile = ./secrets/vpn.yaml;
            };

            "microsocks/auth" = {
              format = "yaml";
              group = config.users.users.root.group;
              mode = "0400";
              owner = config.users.users.root.name;
              restartUnits = ["microsocks-proxy.service"];
              sopsFile = ./secrets/microsocks.yaml;
            };

            "qbittorrent/webui/password" = {
              format = "yaml";
              group = config.users.users.qbittorrent.group;
              mode = "0400";
              owner = config.users.users.qbittorrent.name;
              restartUnits = ["qbittorrent.service"];
              sopsFile = ./secrets/qbittorrent.yaml;
            };

            "samba/downloads-credentials" = {
              format = "yaml";
              group = config.users.users.root.group;
              mode = "0400";
              owner = config.users.users.root.name;
              sopsFile = ./secrets/samba.yaml;
            };

            "samba/tv-credentials" = {
              format = "yaml";
              group = config.users.users.root.group;
              mode = "0400";
              owner = config.users.users.root.name;
              sopsFile = ./secrets/samba.yaml;
            };

            "samba/movies-credentials" = {
              format = "yaml";
              group = config.users.users.root.group;
              mode = "0400";
              owner = config.users.users.root.name;
              sopsFile = ./secrets/samba.yaml;
            };

            # Exportarr API keys for Prometheus exporters
            "exportarr/radarr-api-key" = {
              format = "yaml";
              mode = "0400";
              sopsFile = ./secrets/exportarr.enc.yaml;
            };
            "exportarr/sonarr-api-key" = {
              format = "yaml";
              mode = "0400";
              sopsFile = ./secrets/exportarr.enc.yaml;
            };
            "exportarr/bazarr-api-key" = {
              format = "yaml";
              mode = "0400";
              sopsFile = ./secrets/exportarr.enc.yaml;
            };
            "exportarr/prowlarr-api-key" = {
              format = "yaml";
              mode = "0400";
              sopsFile = ./secrets/exportarr.enc.yaml;
            };
          };
        };

        system = {
          stateVersion = "24.05";
        };

        security = {
          sudo = {
            wheelNeedsPassword = lib.mkForce false;
          };
        };

        users = {
          # Fixed GIDs to match home-storage-server-1
          groups = {
            media = { gid = 5000; };  # Shared group for all media services
            qbittorrent = { gid = lib.mkForce 5001; };
            radarr = { gid = lib.mkForce 5002; };
            sonarr = { gid = lib.mkForce 5003; };
            bazarr = { gid = lib.mkForce 5007; };
            prowlarr = { gid = lib.mkForce 5008; };
            jellyseerr = { gid = lib.mkForce 5009; };
            deluge = { gid = lib.mkForce 5010; };
            movies = { gid = 5011; };
            tv = { gid = 5013; };
          };

          users = {
            ali = {
              description = "Alison Jenkins";
              extraGroups = [ "docker" "networkmanager" "wheel" ];
              # hashedPasswordFile = config.sops.secrets.ali.path;
              # hashedPasswordFile = "/persistence/passwords/ali";
              initialPassword = "initPw!";
              isNormalUser = true;
              openssh.authorizedKeys.keys = [ outputs.lib.sshKeys.primary ];
            };
            root = {
              hashedPasswordFile = "/persistence/passwords/root";
            };

            # Override service users with fixed UIDs/GIDs to match storage server
            qbittorrent = {
              uid = lib.mkForce 5001;
              group = lib.mkForce "qbittorrent";
              extraGroups = [ "media" ];  # Add to shared media group
              isSystemUser = lib.mkForce true;
            };
            radarr = {
              uid = lib.mkForce 5002;
              group = lib.mkForce "radarr";
              extraGroups = [ "media" "movies" ];  # Add to shared media group
              isSystemUser = lib.mkForce true;
            };
            sonarr = {
              uid = lib.mkForce 5003;
              group = lib.mkForce "sonarr";
              extraGroups = [ "media" "tv" ];  # Add to shared media group
              isSystemUser = lib.mkForce true;
            };
            bazarr = {
              uid = lib.mkForce 5007;
              group = lib.mkForce "bazarr";
              extraGroups = [ "media" "movies" "tv" ];  # Add to shared media group
              isSystemUser = lib.mkForce true;
            };
            prowlarr = {
              uid = lib.mkForce 5008;
              group = lib.mkForce "prowlarr";
              extraGroups = [ "media" ];  # Add to shared media group
              isSystemUser = lib.mkForce true;
            };
            jellyseerr = {
              uid = lib.mkForce 5009;
              group = lib.mkForce "jellyseerr";
              extraGroups = [ "media" ];  # Add to shared media group
              isSystemUser = lib.mkForce true;
            };
            deluge = {
              uid = lib.mkForce 5010;
              group = lib.mkForce "deluge";
              extraGroups = [ "media" ];
              isSystemUser = lib.mkForce true;
            };
          };
        };
      })
    ];
  };
}
