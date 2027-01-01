{ inputs, self, ... }:
let
  system = "x86_64-linux";
  lib = inputs.nixpkgs.lib;
in {
  flake.nixosConfigurations.home-storage-server-1 = lib.nixosSystem {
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
      self.nixosModules.storage-server
      self.nixosModules.disk-evacuation
      self.nixosModules.initrd-ssh
      self.nixosModules.home-storage-server-1-hardware
      self.nixosModules.home-storage-server-1-disko-config

      # External flake modules
      inputs.disko.nixosModules.disko
      inputs.sops-nix.nixosModules.sops

      # Host-specific configuration
      ({ config, inputs, lib, outputs, pkgs, utils, ... }:
      let
        sambaSettings = config.services.samba.settings;
        shareNames = builtins.filter (name: name != "global") (builtins.attrNames sambaSettings);
        sambaUsers = lib.unique (lib.flatten (map (share:
          builtins.filter (u: u != "") (lib.splitString " " (lib.attrByPath [ "valid users" ] "" sambaSettings.${share}))
        ) shareNames));

        # systemd .mount unit names for every disk that backs the mergerfs pool
        # (the "/media/disks/*" branch glob; parity is excluded — it is not a
        # pool branch). Derived from fileSystems so it auto-tracks disk add/
        # remove with no second list to keep in sync. Consumed by the
        # media-disks-ready barrier below to order the pool mount after them.
        mergerfsBranchMounts = map (mp: "${utils.escapeSystemdPath mp}.mount")
          (builtins.filter (lib.hasPrefix "/media/disks/")
            (builtins.attrNames config.fileSystems));

        # Read-only map of front drive slots to disks (vault: hss1 Drive Bay
        # Map). The shebang is dropped because writeShellApplication adds its own.
        driveBaysScript = pkgs.writeShellApplication {
          name = "drive-bays";
          runtimeInputs = [ pkgs.coreutils pkgs.findutils pkgs.util-linux pkgs.attr ];
          text = lib.removePrefix "#!/usr/bin/env bash\n" (builtins.readFile ./drive-bays.sh);
        };

        # Self-healing watchdog for ghost dentries / stale mergerfs views (see
        # the media-storage-watchdog systemd unit below for the incident this
        # guards against). shellcheck-clean via writeShellApplication; every
        # runtime dep is declared, nothing assumed off PATH.
        mediaStorageWatchdogScript = pkgs.writeShellApplication {
          name = "media-storage-watchdog";
          runtimeInputs = [ pkgs.coreutils pkgs.findutils pkgs.util-linux pkgs.systemd pkgs.nfs-utils ];
          text = ''
            # Probe directory for the ghost-dentry check: a real, populated
            # subtree behind the union that every branch can contribute to.
            probe_dir="/media/storage/media/Movies"
            mount_unit="media-storage.mount"
            nfs_unit="nfs-server.service"
            # A hung FUSE/NFS call must never hang the watchdog itself.
            probe_timeout=15
            # At most one restart per flap window: home-storage-server-1 runs
            # this every 2 minutes, and a flapping fault (e.g. a disk mid-
            # rescan) restarting the export every cycle would itself cause
            # client-visible churn. Persisted under systemd's StateDirectory
            # so it survives across timer-triggered runs.
            flap_window_secs=1800
            state_dir="''${STATE_DIRECTORY:-/var/lib/media-storage-watchdog}"
            last_restart_file="$state_dir/last-restart"

            fault=""

            log() {
              # Single-line, greppable: `journalctl -u media-storage-watchdog | grep FAULT`.
              echo "media-storage-watchdog: $*"
            }

            check_mounts() {
              if ! timeout "$probe_timeout" mountpoint -q /media/storage; then
                fault="union-not-mounted /media/storage"
                return 1
              fi
              # Every branch dir that currently exists under /media/disks/ is
              # expected to have its own filesystem mounted onto it (NixOS
              # only creates the mountpoint directory for a configured
              # fileSystems entry) -- derived from what's on disk, not from a
              # hardcoded disk-serial list, so it tracks disk add/remove for
              # free.
              for branch in /media/disks/*/; do
                [ -d "$branch" ] || continue
                if ! timeout "$probe_timeout" mountpoint -q "$branch"; then
                  fault="branch-not-mounted ''${branch%/}"
                  return 1
                fi
              done
              return 0
            }

            check_ghosts_and_read() {
              local entries entry sample_file=""
              # This is exactly the observed failure signature: readdir lists
              # the entry, lookup (stat) then fails on it.
              entries=$(timeout "$probe_timeout" find "$probe_dir" -mindepth 1 -maxdepth 1 2>/dev/null | head -n 25) || true
              if [ -z "$entries" ]; then
                fault="probe-dir-empty-or-unreadable $probe_dir"
                return 1
              fi
              while IFS= read -r entry; do
                [ -n "$entry" ] || continue
                if ! timeout "$probe_timeout" stat "$entry" >/dev/null 2>&1; then
                  fault="ghost-dentry $entry"
                  return 1
                fi
                if [ -z "$sample_file" ] && [ -f "$entry" ]; then
                  sample_file="$entry"
                fi
              done <<< "$entries"

              # Read probe: catches a union that lists and stats fine but is
              # wedged on actual I/O. The depth-1 entries under Movies are all
              # DIRECTORIES (one per film), so the loop above never sets
              # sample_file — reach one level deeper for a real media file.
              if [ -z "$sample_file" ]; then
                sample_file=$(timeout "$probe_timeout" find "$probe_dir" -mindepth 2 -maxdepth 2 -type f 2>/dev/null | head -n 1) || true
              fi
              if [ -n "$sample_file" ]; then
                if ! timeout "$probe_timeout" dd if="$sample_file" of=/dev/null bs=4096 count=1 status=none; then
                  fault="read-probe-failed $sample_file"
                  return 1
                fi
              fi
              return 0
            }

            run_probes() {
              fault=""
              check_mounts && check_ghosts_and_read
            }

            mkdir -p "$state_dir"

            if run_probes; then
              exit 0
            fi

            log "FAULT $fault"

            now=$(date +%s)
            last_restart=0
            if [ -f "$last_restart_file" ]; then
              last_restart=$(cat "$last_restart_file")
            fi
            elapsed=$((now - last_restart))

            if [ "$elapsed" -lt "$flap_window_secs" ]; then
              log "FAULT-SUPPRESSED $fault (last restart ''${elapsed}s ago, window ''${flap_window_secs}s)"
              exit 1
            fi

            echo "$now" > "$last_restart_file"
            log "restarting $mount_unit + $nfs_unit for: $fault"
            # nfsd (and smbd) hold the FUSE mount open, so restarting
            # media-storage.mount while nfs-server is still up fails "target
            # is busy" (see the scsi-rescan-and-mount comment above) -- stop
            # the NFS export first to release the hold, remount the union,
            # then bring the export back (which re-reads exportfs config).
            systemctl stop "$nfs_unit" || true
            systemctl restart "$mount_unit" || true
            systemctl start "$nfs_unit" || true
            exportfs -ra 2>/dev/null || true

            if run_probes; then
              log "RECOVERED $fault"
              exit 0
            else
              log "PERSISTENT-FAULT $fault (still failing after restart)"
              exit 1
            fi
          '';
        };

        # SnapRAID parity cap for data branches. SnapRAID sizes the parity file
        # from each data disk's APPARENT usage (sum of file sizes, rounded up
        # to 256 KiB blocks per file), not from what the filesystem reports
        # as used. btrfs zstd compression and reflinked copies (downloads ->
        # media imports) make the apparent size larger than df's "used", so a
        # data disk the same size as the parity disk can outgrow parity while
        # df still shows terabytes free. 2026-11-19: sync failed with "You
        # miss 619715231744 bytes" on a 16 TB btrfs data disk with a 16 TB
        # parity disk.
        #
        # The cap is derived from the parity filesystems at run time, so a
        # bigger parity disk raises it with no edit here. Headroom covers the
        # per-file block rounding, the content files and growth between gate
        # runs. Tune it here.
        snapraidParityHeadroomBytes = 1000 * 1000 * 1000 * 1000; # 1 TB
        # du over a 16 TB branch is ~1 min of metadata reads; reuse the
        # result for this long instead of walking every branch each run.
        snapraidApparentCacheSeconds = 3600;

        # Marks pool branches no-create (NC) so mergerfs sends new files
        # elsewhere: branches on failing disks, and branches whose apparent
        # usage has reached the SnapRAID parity cap above. NC leaves the
        # branch readable and writable for files already on it; nothing moves.
        # Reads the SMART data the smartctl exporter already caches instead of
        # polling the disks again: they sit behind an HBA that logs a "sata
        # affiliation conflict" storm under extra load.
        mediaBranchHealthGateScript = pkgs.writeShellApplication {
          name = "media-branch-health-gate";
          runtimeInputs = [ pkgs.coreutils pkgs.curl pkgs.gawk pkgs.gnugrep pkgs.attr pkgs.util-linux ];
          text = ''
            exporter_url="http://127.0.0.1:${toString config.modules.servers.prometheus.smartctlExporter.port}/metrics"
            control=/media/storage/.mergerfs
            # One entry per parity level; a split level is comma-joined.
            parity_levels=(${lib.escapeShellArgs config.services.snapraid.parityFiles})
            parity_headroom=${toString snapraidParityHeadroomBytes}
            apparent_cache_max_age=${toString snapraidApparentCacheSeconds}
            apparent_cache_dir=/run/media-branch-health-gate
            # Disk-rooted SnapRAID excludes ("/dir/"); other patterns are not
            # subtracted, which only over-counts.
            snapraid_excluded_dirs=(${lib.escapeShellArgs (lib.filter (e: lib.hasPrefix "/" e && lib.hasSuffix "/" e) config.services.snapraid.exclude)})

            log() { printf 'event=health_gate %s\n' "$*" >&2; }

            # Space SnapRAID can give the parity file: per level, the summed
            # size of the filesystems holding its (split) files; the smallest
            # level wins. Prints nothing when a parity filesystem is missing,
            # which disables the cap rather than guessing.
            parity_capacity() {
              local level part dir size total min="" parts=()
              for level in "''${parity_levels[@]}"; do
                total=0
                IFS=, read -r -a parts <<< "$level"
                for part in "''${parts[@]}"; do
                  dir=$(dirname "$part")
                  mountpoint -q "$dir" || return 0
                  size=$(df -B1 --output=size "$dir" | tail -n 1 | tr -d ' ')
                  total=$((total + size))
                done
                if [ -z "$min" ] || [ "$total" -lt "$min" ]; then
                  min=$total
                fi
              done
              [ -n "$min" ] && echo "$min"
              return 0
            }

            # Apparent bytes on a branch, as SnapRAID counts them: du -b sums
            # file sizes (so compressed and reflinked data count in full) and
            # counts a hardlinked file once. Cached; see apparent_cache_max_age.
            apparent_bytes() {
              local mp=$1 cache age bytes dir excluded
              cache="$apparent_cache_dir/$(basename "$mp")"
              if [ -f "$cache" ]; then
                age=$(( $(date +%s) - $(stat -c %Y "$cache") ))
                if [ "$age" -lt "$apparent_cache_max_age" ]; then
                  cat "$cache"
                  return 0
                fi
              fi
              # Files vanishing mid-walk make du exit non-zero; its total is
              # still usable.
              bytes=$(du -sbx -- "$mp" 2>/dev/null | cut -f 1) || true
              [ -n "$bytes" ] || return 0
              # SnapRAID skips its excluded dirs; so does the cap.
              for dir in "''${snapraid_excluded_dirs[@]}"; do
                [ -d "$mp$dir" ] || continue
                excluded=$(du -sbx -- "$mp$dir" 2>/dev/null | cut -f 1) || true
                bytes=$((bytes - ''${excluded:-0}))
              done
              mkdir -p "$apparent_cache_dir"
              printf '%s\n' "$bytes" > "$cache"
              echo "$bytes"
            }

            if ! mountpoint -q /media/storage || [ ! -e "$control" ]; then
              log "status=skip reason=pool_not_mounted"
              exit 0
            fi

            # Exporter down: leave the branch modes as they are. HostExporterDown
            # already alerts on that.
            if ! metrics=$(curl -fsS --max-time 10 "$exporter_url"); then
              log "status=skip reason=exporter_unreachable"
              exit 0
            fi
            # An exporter with no SMART data would read as "every disk healthy".
            if ! grep -q '^smartctl_device_smart_status{' <<< "$metrics"; then
              log "status=skip reason=no_smart_data"
              exit 0
            fi

            # Unrecoverable sectors, a failed SMART verdict, or a high reallocated
            # count. A few reallocated sectors are normal on these old disks, so
            # only a count at or above the limit gates. UDMA CRC errors are left
            # out: here they point at cabling, not the platters.
            realloc_limit=50
            bad=$(awk -v limit="$realloc_limit" '
              function device() {
                match($0, /device="[^"]+"/)
                return substr($0, RSTART + 8, RLENGTH - 9)
              }
              /^smartctl_device_attribute\{/ && /attribute_value_type="raw"/ \
                && /attribute_name="(Current_Pending_Sector|Offline_Uncorrectable)"/ \
                && $NF + 0 > 0 { print device() }
              /^smartctl_device_attribute\{/ && /attribute_value_type="raw"/ \
                && /attribute_name="Reallocated_Sector_Ct"/ \
                && $NF + 0 >= limit { print device() }
              /^smartctl_device_smart_status\{/ && $NF + 0 == 0 { print device() }
            ' <<< "$metrics" | sort -u)

            parity_bytes=$(parity_capacity)
            if [ -n "$parity_bytes" ]; then
              parity_cap=$((parity_bytes - parity_headroom))
              log "parity_bytes=$parity_bytes parity_cap=$parity_cap"
            else
              parity_cap=""
              log "status=parity_cap_off reason=parity_fs_not_mounted"
            fi

            entries=()
            suspects=()
            capped=()
            healthy=0
            for mp in /media/disks/*; do
              # An unmounted disk leaves an empty stub dir on the root fs; writing
              # there would fill the root disk.
              mountpoint -q "$mp" || continue
              src=$(findmnt -n -o SOURCE "$mp")
              src=''${src%%\[*}
              disk=$(lsblk -n -o PKNAME "$src" 2>/dev/null | head -n 1) || true
              [ -n "$disk" ] || disk=$(basename "$src")
              # A disk smartctl can no longer read drops out of the exporter's
              # output, so no SMART data counts as failing.
              if grep -qx "$disk" <<< "$bad" \
                || ! grep -q "^smartctl_device_smart_status{.*device=\"$disk\"" <<< "$metrics"; then
                mode=NC
                suspects+=("$mp")
              else
                mode=RW
              fi
              # Branch's apparent usage at the parity cap: no new files, or the
              # next sync cannot fit it into parity.
              # Skip the walk on disks under half the cap: compression and
              # reflinks would have to double their contents to reach it.
              fs_bytes=$(df -B1 --output=size "$mp" | tail -n 1 | tr -d ' ')
              if [ "$mode" = RW ] && [ -n "$parity_cap" ] \
                && [ $((fs_bytes * 2)) -ge "$parity_cap" ]; then
                apparent=$(apparent_bytes "$mp")
                if [ -n "$apparent" ] && [ "$apparent" -ge "$parity_cap" ]; then
                  mode=NC
                  capped+=("$mp")
                  log "status=parity_cap branch=$(printf '%q' "$mp") apparent_bytes=$apparent parity_cap=$parity_cap"
                fi
              fi
              [ "$mode" = RW ] && healthy=$((healthy + 1))
              entries+=("$mp=$mode")
            done

            if [ "$healthy" -eq 0 ]; then
              log "status=skip reason=no_writable_branch"
              exit 0
            fi

            desired=$(IFS=:; echo "''${entries[*]}")
            current=$(getfattr --only-values -n user.mergerfs.branches "$control" 2>/dev/null || true)
            if [ "$current" = "$desired" ]; then
              log "status=unchanged healthy=$healthy suspects=''${#suspects[@]} capped=''${#capped[@]}"
              exit 0
            fi

            setfattr -n user.mergerfs.branches -v "$desired" "$control"
            log "status=applied healthy=$healthy suspects=''${#suspects[@]} capped=''${#capped[@]} no_create=\"''${suspects[*]:-none}\" parity_capped=\"''${capped[*]:-none}\""
          '';
        };
      in
      {
        modules.nohang = {
          enable = true;
          extraProtectedProcesses = [ "smbd" "nmbd" "nfsd" ];
        };
        modules.base = {
          enable = true;
          enableImpermanence = true;
        };
        # Server profile; see ADR 0057.
        modules.kernelTuning.profiles = [ "hardened-server" ];
        modules.locale.enable = true;
        # Remote LUKS unlock on port 2222, on the LAN address from homeLan
        # so it needs neither DHCP nor DNS. Unlock this VM before the
        # others: download-server-1 and the k8s nodes mount its NFS.
        modules.initrd-ssh =
          let
            homeLan = outputs.lib.homeLan;
            lan = homeLan.hosts.home-storage-server-1;
          in
          {
            enable = true;
            authorizedKeys = [ outputs.lib.sshKeys.primary ];
            hostKeyComment = "home-storage-server-1-initrd";
            hostKeyPath = "/persistence/etc/secrets/initrd/ssh_host_ed25519_key";
            network = {
              matchConfig.MACAddress = lan.mac;
              address = "${lan.ip}/${toString homeLan.prefixLength}";
              inherit (homeLan) gateway;
            };
          };
        modules.storage-server.enable = true;
        # sdg (ST5000LM000, ~5.9k pending sectors) and sdk (ST4000DM004) sit
        # outside the pool at /mnt/rescue, mounted read-only. sdr and sdh are
        # still pool branches with pending sectors, so they are never a
        # destination. Start with `systemctl start disk-evacuation`.
        modules.diskEvacuation = {
          enable = true;
          sources = [ "/mnt/rescue/sdg" "/mnt/rescue/sdk" ];
          # n8n (home-cluster) drives the evacuation through this API.
          api = {
            enable = true;
            tokenFile = config.sops.secrets."disk-evacuation-api/token".path;
          };
          # Never fill a branch past the pool's own minfreespace floor, or
          # mergerfs stops writing to it. Read from the mount so they cannot drift.
          reserveGiB =
            let
              floors = builtins.filter (lib.hasPrefix "minfreespace=")
                config.fileSystems."/media/storage".options;
            in
            assert lib.assertMsg (builtins.length floors == 1 && lib.hasSuffix "G" (builtins.head floors))
              "/media/storage needs exactly one minfreespace=<n>G option";
            lib.toInt (lib.removeSuffix "G" (lib.removePrefix "minfreespace=" (builtins.head floors)));
          skipBranches = [
            "/media/disks/ata-WDC_WD20EARX-00PASB0_WD-WCAZAC311606-part1"
          ];
        };
        modules.servers = {
          enable = true;
          prometheus.smartctlExporter.enable = true;
          lokiPush.enable = true;
        };

        console.keyMap = "us";
        programs.zsh.enable = true;
        time.timeZone = "Europe/London";

        boot = {
          kernelPackages = pkgs.linuxPackages_latest;
          kernelParams = [
            "irqpoll"
            # Enumerate all SCSI/mpt3sas LUNs synchronously at boot instead of
            # the async default. The LSI HBA presents ~16 disks across 8 SCSI
            # hosts; async scanning let local-fs proceed before every host had
            # finished, so on a cold boot (power loss) the mergerfs pool globbed
            # an EMPTY branch set and came up as a broken pool ("no valid
            # mergerfs branch found") -> NFS answered ENOENT for every subtree
            # (jellyfin/pharos mount failures, 2026-07-20). sync scan makes the
            # disks present before any mount runs. The post-boot
            # scsi-rescan-and-mount service below stays as a fallback for a disk
            # that only spins up later than the kernel scan.
            "scsi_mod.scan=sync"
          ];
          # BFQ is the only in-tree I/O scheduler that honours IOPRIO_CLASS_IDLE
          # and prioritises latency-sensitive readers over a bulk sequential
          # writer -- it is what makes the idle-class snapraid + best-effort smbd
          # priorities (in default.nix) actually take effect. Loaded
          # unconditionally (a udev write to a non-existent scheduler silently
          # no-ops). VALIDATE post-deploy: confirm CPU headroom under scrub+stream
          # on this qemu guest; if CPU-bound, revert the udev rule to mq-deadline.
          kernelModules = [ "bfq" ];

          # Bound dirty memory by BYTES, not ratio. The VM now has 64 GiB
          # (EPYC host), so modules/base's dirty_ratio=20 / background=5 would
          # allow ~12.8 GiB / ~3.2 GiB of dirty pages -- far too much for slow
          # spindles; a writeback storm can monopolise a disk long enough to
          # time out a FUSE readdir. The cap is drain-rate-bound (spindle
          # speed), NOT RAM-bound, so it stays small despite the big page
          # cache. Cap by bytes and FORCE the ratio knobs to 0: ratio and bytes are mutually
          # exclusive and whichever sysctl is applied LAST wins, so a later
          # `sysctl --system` re-asserting ratio=20 would silently zero
          # dirty_bytes; pinning the ratios to 0 makes kernel state deterministic
          # regardless of apply order. These caps REDUCE memory pressure (RAM
          # safe). VALIDATE: vm.dirty_bytes==268435456 && vm.dirty_ratio==0 after
          # boot; watch large-copy / *arr-import write latency.
          kernel.sysctl = {
            "vm.dirty_background_bytes" = 67108864;   # 64 MiB
            "vm.dirty_bytes" = 268435456;             # 256 MiB
            "vm.dirty_ratio" = lib.mkForce 0;
            "vm.dirty_background_ratio" = lib.mkForce 0;
            # Hold dentries/inodes hard now the VM has 64 GiB: *arr scans and
            # cold readdir over 16 spindles are metadata-bound. base sets 25;
            # 10 makes the kernel strongly prefer evicting data pages over
            # metadata.
            "vm.vfs_cache_pressure" = lib.mkForce 10;
          };
        };

        # Put the rotational pool disks on BFQ (the 16+ HBA-passthrough SATA
        # disks are sd*; the virtio system disk vda is excluded by the sd[a-z]
        # match; rotational==1 excludes any SSD). See boot.kernelModules above.
        #
        # Second rule: force every disk's Advanced Power Management to level
        # 254 (max performance, standby still permitted) and disable the ATA
        # standby timer outright (-S 0). This is NOT a power-saving spindown —
        # it's the opposite: several drives in this pool ship with a vendor
        # default APM level of 128, which lets the drive aggressively
        # load/unload (park) its heads on every few seconds of idle. Read
        # live off the fleet (2026-09-04): the Seagate laptop/desktop drives
        # (ST5000LM000, ST3000DM008 x2) were already at 221k-336k head-load
        # cycles from this alone — well past what a drive this age should
        # have racked up from actual use. -B 254 -S 0 is the standard fix:
        # it stops the idle-unload thrashing (less mechanical wear, and
        # marginally less power than constant park/unpark) while never
        # letting a disk actually spin down, so NFS clients never see a
        # spin-up stall. Two exceptions this can't reach, matched by their
        # stable ID_SERIAL_SHORT (not the kernel name, which can reassign
        # sdX letters across a reboot or rescan) rather than guessed at
        # further: WD-WCAZAC311606 is sdh, a WDC WD20EARX (WD Green) with no
        # ATA APM feature exposed at all — its head-parking comes from an
        # internal "IntelliPark"/idle3 timer that only wdidle3/idle3-tools
        # can reprogram, and doing that safely needs the drive quiesced
        # first. S2RXJ9AB908545 is sdj, a Samsung HN-M101MBB that already
        # reports APM "disabled" yet still racks up load cycles — its
        # parking isn't APM-controlled either. Both are already flagged for
        # replacement on other grounds (pending/reallocated sectors);
        # revisit this with that work instead of fighting each vendor's
        # firmware individually. The RUN target itself uses the by-id path
        # (built from ID_SERIAL, the same value /dev/disk/by-id/ata-* is
        # named from) rather than /dev/%k, so the command it logs and the
        # command it runs both name the physical disk, not a reassignable
        # kernel node.
        services.udev.extraRules = ''
          ACTION=="add|change", KERNEL=="sd[a-z]*", ATTR{queue/rotational}=="1", ENV{DEVTYPE}=="disk", ATTR{queue/scheduler}="bfq"
          ACTION=="add", KERNEL=="sd[a-z]*", ATTR{queue/rotational}=="1", ENV{DEVTYPE}=="disk", ENV{ID_SERIAL_SHORT}!="WD-WCAZAC311606", ENV{ID_SERIAL_SHORT}!="S2RXJ9AB908545", RUN+="${pkgs.hdparm}/bin/hdparm -q -B 254 -S 0 /dev/disk/by-id/ata-$env{ID_SERIAL}"
        '';

        # This VM only has 8GB RAM and has 32GB LVM swap; zram causes OOM during boot
        zramSwap.enable = lib.mkForce false;
        # Disk-backed swap only: a compressed cache in front of it keeps cold
        # pages off the LVM device. Trial; revert if swap-in latency regresses.
        modules.kernelTuning.zswapOn = true;

        # An HBA discovery-error storm (mpt3sas, ~20 lines/s) grew the journal to
        # 3 GB and kept I/O busy; cap it so a repeat cannot fill the root volume.
        services.journald.settings.Journal.SystemMaxUse = "1G";

        # smartd starts before passthrough disks are available; retry until they appear
        systemd.services.smartd.serviceConfig = {
          Restart = "on-failure";
          RestartSec = "10s";
        };

        # Rescan SCSI bus after boot to detect disks the LSI controller missed,
        # then mount any newly-appeared disks and restart mergerfs
        systemd.services.scsi-rescan-and-mount = {
          description = "Rescan SCSI bus and mount late-appearing disks";
          after = [ "multi-user.target" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          path = [ pkgs.util-linux pkgs.coreutils pkgs.gnugrep pkgs.attr pkgs.nfs-utils ];
          script = ''
            # Only do the DESTRUCTIVE SCSI rescan when a branch disk is actually
            # missing. Echoing "- - -" to every scsi_host forces the LSI HBA to
            # re-run discovery, which on this passthrough card emits a
            # `sata affiliation conflict` storm and can transiently drop a live
            # SATA drive behind the expander. When paired with the `systemctl
            # daemon-reload` this service USED to run, that reload re-evaluated
            # the fstab-generated media-storage.mount mid-device-flux and
            # UNMOUNTED the healthy pool — NFS then served empty stub dirs and
            # every client got ENOENT (silent total playback outage, 2026-07-21;
            # boot 0: pool mounted 17:46:18 -> daemon-reload 17:46:22 -> pool
            # Deactivated 17:46:23, never recovered). So: gate the rescan, and
            # NEVER daemon-reload here (the branch .mount units are static, built
            # from fileSystems — they already exist; starting them needs no
            # reload). The media-pool-watchdog below is the catch-all if the pool
            # ever drops anyway.
            expected=${toString (builtins.length mergerfsBranchMounts)}
            branches_mounted() {
              findmnt -rn -o TARGET 2>/dev/null | grep -c '^/media/disks/' || true
            }

            if [ "$(branches_mounted)" -lt "$expected" ]; then
              echo "branches $(branches_mounted)/$expected mounted -> SCSI rescan for late disks"
              for host in /sys/class/scsi_host/host*/scan; do
                echo "- - -" > "$host"
              done
              # Wait for udev to settle after rescan
              ${pkgs.systemd}/bin/udevadm settle --timeout=30
              # Start any disk mounts that are now satisfiable (NO daemon-reload).
              systemctl start --all 'media-disks-*.mount' 'media-parity-*.mount' 2>/dev/null || true
            else
              echo "all $expected branches mounted -> skip destructive SCSI rescan"
            fi

            # Ensure the pool is up (an earlier event may have dropped it). We
            # only ever START it here, never restart: if it is down nothing holds
            # it open so the mount succeeds; if it is up we no-op.
            if ! findmnt -t fuse.mergerfs /media/storage >/dev/null 2>&1; then
              systemctl start media-storage.mount || true
            fi

            # Re-add branches at runtime for any disk that appeared only after
            # the pool mounted. A `systemctl restart media-storage.mount` can
            # NEVER work here: nfsd/smbd hold the FUSE mount open, so the unmount
            # fails "target is busy" and the pool is left exactly as it was (this
            # is why the empty-pool state survived the 2026-07-20 power-loss
            # boot). The mergerfs runtime control file re-globs the branch spec
            # in place with no unmount. Idempotent when branches already present.
            # Guard: only poke a LIVE, mounted pool. Setting branches on a
            # zero-branch / dead FUSE endpoint can crash mergerfs ("Transport
            # endpoint is not connected"). The boot ordering above means the
            # pool is always healthy by the time this runs; the guard just stops
            # a degenerate state from being made worse.
            if [ -e /media/storage/.mergerfs ] \
              && mountpoint -q /media/storage \
              && stat /media/storage >/dev/null 2>&1; then
              setfattr -n user.mergerfs.branches -v '/media/disks/*' /media/storage/.mergerfs || true
              # The glob resets every branch to RW; put the no-create marks back.
              systemctl start media-branch-health-gate.service 2>/dev/null || true
            fi
            # Re-export so a now-present subtree (e.g. /media/storage/media) is
            # actually served rather than answered with ENOENT.
            exportfs -ra 2>/dev/null || true

            # Normalize the category top-dirs on any newly-mounted branch so
            # mergerfs (category.create=lus, which routes new writes to the
            # least-used disk) never lands imports on a branch whose backing
            # media/Movies|TV or downloads dir is still root-owned / non-setgid.
            systemctl start media-branch-normalize.service 2>/dev/null || true
          '';
        };

        # Normalize the media/downloads category top-dirs on EVERY mergerfs
        # branch: correct owner + setgid group + POSIX *default* ACLs. Because
        # setgid propagates the group and the default ACL propagates group-rwX to
        # all new children regardless of the writing service's umask, correctness
        # is INHERITED downward — so this only ever touches the ~5 top-dirs per
        # branch and is never a recursive file walk. Runs at boot and is
        # re-triggered by scsi-rescan-and-mount when a late disk appears.
        #
        # This is the load-bearing guard against the recurring *arr "Access to
        # the path ... is denied" import failures: a freshly-added pool disk's
        # top dirs are root-owned until seeded, and the merged tmpfiles.rules
        # below only reach a single branch via mergerfs, not each backing disk.
        systemd.services.media-branch-normalize = {
          description = "Normalize media/downloads top-dir ownership + default ACLs across all mergerfs branches";
          after = [ "media-storage.mount" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          path = [ pkgs.coreutils pkgs.acl ];
          script = ''
            shopt -s nullglob
            for b in /media/disks/*/; do
              # install -d applies owner/group/mode to existing dirs too, so this
              # also repairs a branch whose top dir is currently root:root.
              install -d -o radarr      -g movies -m 2775 "$b/media/Movies"
              install -d -o sonarr      -g tv     -m 2775 "$b/media/TV"
              install -d -o qbittorrent -g media  -m 2775 \
                      "$b/downloads" "$b/downloads/complete" "$b/downloads/downloading"
              # Default ACLs: new files/dirs inherit group rwX regardless of the
              # writer's umask (covers jellyfin on k8s, which has no systemd UMask).
              setfacl -m g:movies:rwx -d -m g:movies:rwx "$b/media/Movies"
              setfacl -m g:tv:rwx     -d -m g:tv:rwx     "$b/media/TV"
              setfacl -m g:media:rwx  -d -m g:media:rwx \
                      "$b/downloads" "$b/downloads/complete" "$b/downloads/downloading"
            done
          '';
        };

        # Ordering barrier: the mergerfs pool must not mount before its branch
        # disks are mounted. The pool's device is the glob "/media/disks/*", and
        # systemd cannot derive an ordering from a glob string, so media-storage.
        # mount has no dependency on the individual disk mounts. On a cold boot
        # it therefore races them and wins, globbing zero branches -> the pool
        # comes up broken/empty and NFS answers ENOENT for every subtree
        # (root cause of the 2026-07-20 jellyfin/pharos mount failures).
        #
        # This oneshot gathers every branch-disk .mount unit and is inserted
        # between them and the pool mount (requiredBy + before media-storage.
        # mount). The disk deps are SOFT (wants + after, not requires) so a
        # single dead/absent disk still lets the barrier complete and the pool
        # mount with the remaining branches — preserving the fileSystems `nofail`
        # dead-disk tolerance. DefaultDependencies=false keeps the barrier inside
        # the local-fs ordering island (a normal service is ordered after
        # local-fs.target, which would form a cycle with media-storage.mount's
        # Before=local-fs.target).
        systemd.services.media-disks-ready = {
          description = "Barrier: mergerfs branch disks mounted before the pool";
          after = mergerfsBranchMounts;
          wants = mergerfsBranchMounts;
          before = [ "media-storage.mount" ];
          requiredBy = [ "media-storage.mount" ];
          unitConfig.DefaultDependencies = false;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.coreutils}/bin/true";
          };
        };

        # Do not export/serve the pool until mergerfs has actually mounted with
        # its branches. Ordering only (after + wants, never requires) so a pool
        # problem degrades to "server waiting", not NFS/SMB fully down. Combined
        # with the barrier above (which media-storage.mount now requires), this
        # guarantees exportfs runs against a populated pool, never an empty one.
        systemd.services.nfs-server = {
          after = [ "media-storage.mount" ];
          wants = [ "media-storage.mount" ];
        };
        systemd.services.samba-smbd = {
          after = [ "media-storage.mount" ];
          wants = [ "media-storage.mount" ];
        };

        # Catch-all self-heal: if the mergerfs pool ever drops while the box is
        # up (a SAS `sata affiliation conflict` flap, a stray daemon-reload, a
        # branch bounce), NFS keeps serving the now-empty mountpoint stubs and
        # every client gets ENOENT until someone manually remounts — a SILENT
        # total outage (2026-07-21: the pool sat dead for ~2.5h before anyone
        # noticed nothing played). This watchdog detects the pool being gone and
        # brings it straight back, so the failure self-resolves server-side in
        # <=60s instead of needing an ssh in. It only ever STARTs the mount (the
        # pool is unmounted when unhealthy, so nothing holds it open — safe, and
        # it no-ops the instant the pool is a live fuse.mergerfs mount again).
        systemd.services.media-pool-watchdog = {
          description = "Heal the mergerfs pool + NFS export if it drops";
          after = [ "media-storage.mount" ];
          path = [ pkgs.util-linux pkgs.coreutils pkgs.attr pkgs.nfs-utils pkgs.systemd ];
          serviceConfig = {
            Type = "oneshot";
          };
          script = ''
            if findmnt -t fuse.mergerfs /media/storage >/dev/null 2>&1; then
              exit 0
            fi
            echo "mergerfs pool /media/storage is DOWN -> healing"
            systemctl start media-disks-ready.service 2>/dev/null || true
            systemctl start media-storage.mount || true
            if findmnt -t fuse.mergerfs /media/storage >/dev/null 2>&1; then
              # Re-export so a now-present subtree is served rather than ENOENT'd,
              # and re-normalize the branch top-dir ownership/ACLs.
              exportfs -ra 2>/dev/null || true
              systemctl start media-branch-normalize.service 2>/dev/null || true
              echo "mergerfs pool healed"
            else
              echo "mergerfs pool still down after heal attempt" >&2
            fi
          '';
        };
        systemd.timers.media-pool-watchdog = {
          description = "Periodic mergerfs pool health check";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "90s";
            OnUnitActiveSec = "60s";
            AccuracySec = "10s";
          };
        };

        # Keeps new files off disks with pending/uncorrectable sectors or a
        # failed SMART verdict, and off disks at the SnapRAID parity cap. The
        # pool mounts with every branch RW, so this re-applies the marks after
        # each boot and branch re-glob.
        systemd.services.media-branch-health-gate = {
          description = "Mark failing or parity-capped disks no-create in the mergerfs pool";
          after = [ "media-storage.mount" "prometheus-smartctl-exporter.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${mediaBranchHealthGateScript}/bin/media-branch-health-gate";
          };
        };
        systemd.timers.media-branch-health-gate = {
          description = "Periodic mergerfs branch health gate";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "3min";
            OnUnitActiveSec = "10min";
            AccuracySec = "30s";
          };
        };

        # Ghost-dentry watchdog: catches the OTHER way this pool goes silently
        # wrong, distinct from media-pool-watchdog above. That one detects the
        # union being fully unmounted; this one detects the union staying
        # *mounted* while serving stale/broken views -- readdir lists an
        # entry that lookup then can't stat (ghost dentry / stale view). Seen
        # 2026-08-22 (and once 2026-07): mergerfs kept answering, so
        # media-pool-watchdog's `findmnt` check stayed green, but pharos's
        # library scans silently broke because listed files 404'd on stat.
        # The fix both times was restarting the mount + NFS export, so this
        # automates exactly that and reports whether it worked. Script body
        # lives in the outer `let` (mediaStorageWatchdogScript) alongside the
        # other derived host values.
        systemd.services.media-storage-watchdog = {
          description = "Detect + heal ghost dentries / stale views on the mergerfs union";
          after = [ "media-storage.mount" "nfs-server.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${mediaStorageWatchdogScript}/bin/media-storage-watchdog";
            StateDirectory = "media-storage-watchdog";
          };
        };
        systemd.timers.media-storage-watchdog = {
          description = "Periodic ghost-dentry / stale-view check";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "2min";
            OnUnitActiveSec = "2min";
            AccuracySec = "10s";
          };
        };

        environment = {
          pathsToLink = [ "/share/zsh" ];

          systemPackages = with pkgs; [
            driveBaysScript
            parted
            xfsprogs
          ];

          variables = {
            PATH = [
              "\${HOME}/.local/bin"
              "\${HOME}/.config/rofi/scripts"
            ];
          };
        };

        networking = {
          hostName = "home-storage-server-1";
          networkmanager.enable = true;

          firewall = {
            enable = true;
            allowPing = true;

            allowedTCPPorts = [
              22
              2049  # NFS
              111   # RPC
            ];
            allowedUDPPorts = [
              2049  # NFS
              111   # RPC
            ];
          };

          # Static config for the second (jumbo) NIC on br-storage, bound by its
          # fixed MAC. Isolated point-to-point with download-server-1 (10.10.10.1);
          # no gateway/DNS. MTU 9000 must match every hop (bridge + taps + peer).
          networkmanager.ensureProfiles.profiles = {
            storage-jumbo = {
              connection = {
                id = "storage-jumbo";
                type = "ethernet";
                autoconnect = true;
              };
              ethernet = {
                mac-address = "52:54:00:69:9C:40";
                mtu = 9000;
              };
              ipv4 = {
                method = "manual";
                address1 = "10.10.10.2/24";
              };
              ipv6.method = "disabled";
            };
          };
        };

        # Turn on virtio-net multiqueue (the device offers 4 queues but Linux
        # uses 1 until told). Spreads NIC softirq across the 4 vCPUs under the
        # parallel NFS streams. Matches by driver so it covers both NICs.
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

        # Set proper ownership and permissions on media directories
        systemd.tmpfiles.rules = [
          # Impermanence: ensure /var/run is a symlink to ../run.
          # The default 'L' rule doesn't replace an existing directory.
          "L+ /var/run - - - - ../run"

          # /var/lib/nfs is on the tmpfs root; rpc.mountd exits if etab is missing
          # and only nfs-server's exportfs (which starts after it) creates it.
          "d /var/lib/nfs 0755 root root -"
          "f /var/lib/nfs/etab 0644 root root -"

          # Downloads directory: owner=qbittorrent, group=media, setgid bit
          "d /media/storage/downloads 2775 qbittorrent media -"
          "d /media/storage/downloads/downloading 2775 qbittorrent media -"
          "d /media/storage/downloads/complete 2775 qbittorrent media -"

          # Movies directory: owner=radarr, group=movies
          "d /media/storage/media/Movies 2775 radarr movies -"

          # TV directory: owner=sonarr, group=tv
          "d /media/storage/media/TV 2775 sonarr tv -"
        ];

        services = {
          logrotate.checkConfig = false;

          smartd = {
            enable = true;
            autodetect = true;
            notifications = {
              mail.enable = true;
              wall.enable = true;
            };
            defaults.monitored = "-a -o on -s (S/../.././02|L/../../6/03)";
          };

          # NFS Server - runs alongside Samba for performance comparison
          nfs.server = {
            enable = true;
            # Lock to NFSv4 only for better performance and security
            lockdPort = 4001;
            mountdPort = 4002;
            statdPort = 4000;
            # 32 nfsd threads (default 8). Under a scrub/recheck stall all 8
            # default threads park on slow mergerfs getattr/readdir and queue
            # every other client, which surfaces as client-visible stalls /
            # incomplete listings. 32 threads cost only a few KiB kernel stack
            # each (negligible on this RAM-tight box); kept <=32 so we don't
            # over-drive the 16 spindles. Check /proc/net/rpc/nfsd 'th' line.
            nproc = 32;

            exports =
              let
                inherit (outputs.lib.homeStorage) poolFsid;
                aliDesktopIp = outputs.lib.homeLan.hosts.ali-desktop.ip;
              in
              ''
              # Downloads share - optimized for qBittorrent on download-server
              # no_root_squash: Allow root access from client
              # no_subtree_check: Better performance, safe for dedicated exports
              # sync: Ensure data integrity on server (client uses async for speed)
              #
              # fsid=<random UUID> per export (NOT 1/2/3): the pool is a
              # fuse.mergerfs union, and FUSE filesystems share st_dev across
              # branches, which destabilises NFS filehandles -> ESTALE / "files
              # gone" on clients, independent of the readdir-truncation bug.
              # mergerfs remote_filesystems.md: "set each mergerfs export fsid to
              # some random value ... use uuidgen". Do NOT add crossmnt/nohide
              # (these are sibling subtrees of one mergerfs mount with no child
              # mounts; crossmnt synthesises submount filehandles on a FUSE export
              # lacking distinct st_dev -> more ESTALE). Do NOT switch to async.
              /media/storage/downloads    192.168.1.0/24(rw,sync,no_subtree_check,no_root_squash,fsid=9ec7c92a-1c8c-42c1-8b41-77a4a0138268)

              # Movies share - for Radarr
              /media/storage/media/Movies 192.168.1.0/24(rw,sync,no_subtree_check,no_root_squash,fsid=32607c05-4f67-428c-95b1-26de08ae4078)

              # TV share - for Sonarr
              /media/storage/media/TV     192.168.1.0/24(rw,sync,no_subtree_check,no_root_squash,fsid=00a0212d-447f-487d-afbc-3faaafab5b73)

              # Pool-ROOT export for download-server-1 ONLY, so it mounts the
              # whole union once and Sonarr/Radarr can HARDLINK imports
              # (downloads + media library under one st_dev) instead of copying
              # every file back over NFS. Own fresh random fsid (mergerfs/FUSE
              # shares st_dev -> each export needs a distinct fsid). NO
              # crossmnt/nohide (ESTALE on FUSE). Own fresh random fsid. Clients:
              # 10.10.10.1 = download-server-1's jumbo IP, 10.10.10.3 =
              # home-k8s-master-1's jumbo IP (Jellyfin mounts the media/ subdir
              # over this off the LAN br0), plus download's LAN FQDN as a fallback.
              #
              # ali-desktop gets the same pool root, by its fixed LAN address
              # (homeLan, a UniFi DHCP reservation) rather than a name, so a
              # DNS answer cannot widen it. root_squash (the default) unlike
              # the service clients: root on the desktop maps to nobody, and
              # Alison's own uid/gids give her exactly her hss1 access.
              # sec=sys only: no Kerberos realm exists on the LAN yet.
              /media/storage  10.10.10.1(rw,sync,no_subtree_check,no_root_squash,fsid=${poolFsid}) 10.10.10.3(rw,sync,no_subtree_check,no_root_squash,fsid=${poolFsid}) download-server-1.lan(rw,sync,no_subtree_check,no_root_squash,fsid=${poolFsid}) ${aliDesktopIp}(rw,sync,no_subtree_check,root_squash,sec=sys,fsid=${poolFsid})
            '';
          };

          samba = {
            enable = true;
            openFirewall = true;

            settings = {
              global = {
                "aio read size" = "16384";
                "aio write size" = "16384";
                # Cap aio worker threads (default 100). A single smbd can spawn
                # up to 100 aio pthreads -> per-thread stacks (RAM) + a seek-storm
                # that starves the synchronous readdir/getattr path Jellyfin's
                # scan uses. 8 suits an effectively single-streamer workload.
                # (VALIDATE: scan+playback overlap.)
                "aio max threads" = "8";
                # Pin SMB 3.1.1 min: large credits + durable handles so a session
                # survives a long server-side stall without teardown (the
                # prune-on-stall window). Verified the only client (Jellyfin
                # cifs) already negotiates vers=3.1.1, so this breaks nothing.
                "server min protocol" = "SMB3_11";
                "getwd cache" = "yes";
                "oplocks" = "yes";
                # Disable KERNEL oplocks on the FUSE (mergerfs) backend: kernel
                # oplocks on FUSE can stall under concurrent access. Userspace
                # oplocks above stay on. (case-sensitive=true would speed scans
                # further but breaks case-insensitive macOS/Windows access, so
                # left at the safe default.)
                "kernel oplocks" = "no";
                "read raw" = "yes";
                # No hard-coded SO_RCVBUF/SO_SNDBUF: pinning them disables Linux
                # TCP window auto-tuning, hurting LAN throughput and post-stall
                # scan recovery. (VALIDATE: large-copy benchmark.)
                "socket options" = "TCP_NODELAY IPTOS_LOWDELAY";
                "use sendfile" = "yes";
                "write raw" = "yes";

                # Drop per-entry xattr probing. Both default "yes" in Samba 4.x:
                # store dos attributes -> read/write user.DOSATTRIB xattr per
                # file; ea support -> extra EA probing. On mergerfs every
                # getxattr() fans across all 16 branches, a real per-entry cost
                # when enumerating a several-hundred-entry dir during a stall
                # (the listing-truncation/scan-timeout window). Jellyfin/*arr
                # don't need DOS-attr bits; with this off Samba maps them onto
                # the unix perm bits already in the readdir lstat (no syscalls).
                "store dos attributes" = "no";
                "ea support" = "no";
                # Regression guards (defaults, pinned intentionally):
                # - vfs objects empty: never add acl_xattr/streams_xattr/fruit/
                #   recycle/full_audit -- each does per-file getxattr() fanned
                #   across all branches, re-introducing the per-entry stall.
                # - strict sync stays on: a future "strict sync=no" speed hack
                #   would widen the torn / zero-length-file window on a parity
                #   (snapraid) pool.
                "vfs objects" = "";
                "strict sync" = "yes";
                "smbd async dosmode" = "no";
              };

              "storage" = {
                path = "/media/storage";
                browseable = "yes";
                "read only" = "no";
                "guest ok" = "no";
                "valid users" = "ali";
              };

              "k8s-storage" = {
                path = "/media/storage/k8s-storage";
                browseable = "yes";
                "read only" = "no";
                "guest ok" = "no";
                "valid users" = "privoxy monitoring";
              };

              "media" = {
                path = "/media/storage/media";
                browseable = "yes";
                "read only" = "no";
                "guest ok" = "no";
                "valid users" = "ali jellyfin";
              };

              "movies" = {
                path = "/media/storage/media/Movies";
                browseable = "yes";
                "read only" = "no";
                "guest ok" = "no";
                "valid users" = "ali radarr";
              };

              "tv" = {
                path = "/media/storage/media/TV";
                browseable = "yes";
                "read only" = "no";
                "guest ok" = "no";
                "valid users" = "ali sonarr";
              };

              "downloads" = {
                path = "/media/storage/downloads";
                browseable = "yes";
                "read only" = "no";
                "guest ok" = "no";
                "valid users" = "download-server";
              };
            };
          };

          samba-wsdd = {
            enable = true;
            openFirewall = true;
          };

          snapraid = let
            dataDisks = lib.attrsets.filterAttrs (mountPoint: diskOptions:
              lib.strings.hasPrefix "/media/disks" mountPoint
            ) config.fileSystems;

            parityDisks = lib.attrsets.filterAttrs (mountPoint: diskOptions:
              lib.strings.hasPrefix "/media/parity" mountPoint
            ) config.fileSystems;

            # Data disks only. The parity disk is full to within a few GiB by the
            # parity file itself, so a content file (3.6 GB, rewritten via a temp
            # copy) there ran out of space and failed every sync; each data disk
            # already holds its own copy.
            contentFilesOpt = lib.lists.map (item: "${item}/snapraid.content") (builtins.attrNames dataDisks);
            parityFilesOpt = lib.lists.map (item: "${item}/snapraid.parity") (builtins.attrNames parityDisks);

            dataDisksOpt = builtins.map (mountPoint:
              let
                diskName = lib.strings.replaceStrings ["/media/disks/"] [""] mountPoint;
              in
              {
                name = diskName;
                value = mountPoint;
              }
            ) (builtins.attrNames dataDisks);
          in {
            # Disable SnapRAID in VM since we don't have the complex disk setup
            enable = !config.system.isVM;

            contentFiles = contentFilesOpt;
            dataDisks = (builtins.listToAttrs dataDisksOpt);
            parityFiles = parityFilesOpt;

            # qBittorrent's incomplete-download dir (download-server-1 TempPath).
            # Partial files change constantly and hold 1.7 TB on the two 16 TB
            # disks that size the parity file; they are re-fetched on failure.
            exclude = [ "/downloads/downloading/" ];
          };
        };

        # Defer the daily SnapRAID sync AND scrub while the array is busy (heavy
        # NFS downloads / Jellyfin scans saturate the spinning disks, and parity
        # work on top of that thrashes everything -> client readdir stalls that
        # read as "files gone"). ExecCondition runs before the unit: exit 0 =
        # proceed, non-zero = skip this run (systemd marks it "condition failed",
        # not an error); the daily/weekly timer simply retries on the next calm
        # cycle, so it waits out a catch-up automatically. Gate: sustained IO
        # pressure ("some" avg300, a 5-min average) below 40%; idle ~0-10, heavy
        # serving ~85. A read failure defaults to "calm" so it's never blocked
        # forever. The SCRUB was previously ungated and ran at the exact bug
        # window -- gating it is the highest-leverage fix.
        #
        # IOSchedulingClass=idle so an incoming nfsd/smbd read preempts the
        # parity job. NOTE: only the BFQ I/O scheduler honours the idle class;
        # under mq-deadline/none this is inert (harmless) -- BFQ on the
        # rotational pool disks is a separate [VALIDATE-FIRST] change.
        systemd.services.snapraid-sync.serviceConfig = let
          deferCheck = pkgs.writeShellScript "snapraid-defer-check" ''
            A=$(${pkgs.gawk}/bin/awk '/^some/{for(i=1;i<=NF;i++) if($i ~ /^avg300=/){sub(/avg300=/,"",$i); print $i}}' /proc/pressure/io)
            ${pkgs.gawk}/bin/awk -v a="''${A:-0}" 'BEGIN{ exit !((a+0) < 40) }'
          '';
        in {
          ExecCondition = "${deferCheck}";
          IOSchedulingClass = "idle";
        };
        systemd.services.snapraid-scrub.serviceConfig = let
          # Identical script name+content -> same /nix/store path as the sync
          # gate above (no duplication cost).
          deferCheck = pkgs.writeShellScript "snapraid-defer-check" ''
            A=$(${pkgs.gawk}/bin/awk '/^some/{for(i=1;i<=NF;i++) if($i ~ /^avg300=/){sub(/avg300=/,"",$i); print $i}}' /proc/pressure/io)
            ${pkgs.gawk}/bin/awk -v a="''${A:-0}" 'BEGIN{ exit !((a+0) < 40) }'
          '';
        in {
          ExecCondition = "${deferCheck}";
          IOSchedulingClass = "idle";
        };

        # Paused: the retired Samsung S2RXJ9AB908545 is still in the SnapRAID content
        # file, and the parity needs a full scrub. Remove once its removal sync and
        # that scrub are done, its rescue folders are gone and `snapraid diff` is clean.
        systemd.services.snapraid-sync.startAt = lib.mkForce [ ];
        systemd.services.snapraid-scrub.startAt = lib.mkForce [ ];

        # Prioritise smbd's I/O + CPU over the idle-class parity scrubber so a
        # Jellyfin SMB readdir/read is dispatched ahead of background work (the
        # consumer-side symmetry to the idle class on snapraid above; takes full
        # effect under BFQ). Samba serves each client in a userspace smbd
        # process, so unlike knfsd (kernel kthreads, not tunable here) this
        # works. Unit name confirmed as samba-smbd.service.
        systemd.services."samba-smbd".serviceConfig = {
          IOSchedulingClass = "best-effort";
          IOSchedulingPriority = 0;
          Nice = -5;
        };

        sops = {
          defaultSopsFile = self + "/secrets/main.enc.yaml";
          defaultSopsFormat = "yaml";
          age.sshKeyPaths = [ "/persistence/etc/ssh/keys/ssh_host_ed25519_key" ];

          secrets = builtins.listToAttrs (map (user: {
            name = "samba/${user}";
            value = {
              format = "yaml";
              group = config.users.users.root.group;
              mode = "0400";
              owner = config.users.users.root.name;
              sopsFile = ./secrets/samba-passwords.enc.yaml;
            };
          }) sambaUsers) // {
            "disk-evacuation-api/token" = {
              format = "yaml";
              key = "data/token";
              mode = "0400";
              owner = "root";
              sopsFile = ./secrets/disk-evacuation-api.enc.yaml;
            };
          };
        };

        systemd.services.samba-setup-passwords = {
          description = "Set Samba user passwords from sops secrets";
          after = [ "samba-smbd.service" ];
          requiredBy = [ "samba-smbd.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = lib.concatMapStringsSep "\n" (user: ''
            password=$(cat "${config.sops.secrets."samba/${user}".path}")
            printf '%s\n%s\n' "$password" "$password" | ${pkgs.samba}/bin/smbpasswd -s -a "${user}"
          '') sambaUsers;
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
          groups = {
            # Fixed GIDs to match download-server-1
            bazarr = { gid = 5007; };
            download-server = { gid = 5004; };
            games = { gid = outputs.lib.homeStorage.aliGroups.games; };
            jellyfin = { gid = 5005; };
            media = { gid = 5000; };  # Shared group for all media services
            movies = { gid = outputs.lib.homeStorage.aliGroups.movies; };
            music = { gid = outputs.lib.homeStorage.aliGroups.music; };
            privoxy = { gid = 5006; };
            qbittorrent = { gid = 5001; };
            radarr = { gid = 5002; };
            sonarr = { gid = 5003; };
            tv = { gid = outputs.lib.homeStorage.aliGroups.tv; };
            deluge = { gid = 5010; };
            monitoring = { gid = 5015; };
          };

          users = {
            ali = {
              description = "Alison Jenkins";
              extraGroups = [
                "docker"
                "games"
                "movies"
                "music"
                "networkmanager"
                "tv"
                "wheel"
              ];
              # hashedPasswordFile = config.sops.secrets.ali.path;
              hashedPasswordFile = "/persistence/passwords/ali";
              # initialPassword = "initPw!";
              isNormalUser = true;
              openssh.authorizedKeys.keys = [ outputs.lib.sshKeys.primary ];
            };
            bazarr = {
              description = "Bazarr user";
              group = "bazarr";
              uid = 5007;
              extraGroups = ["media" "movies" "tv"];  # Add to shared media group
              home = "/var/lib/bazarr";
              createHome = false;
              isSystemUser = true;
            };
            download-server = {
              description = "Download Server user";
              group = "download-server";
              uid = 5004;
              hashedPasswordFile = "/persistence/passwords/download-server";
              isNormalUser = true;
            };
            # Add qbittorrent user to match download server
            qbittorrent = {
              description = "qBittorrent user";
              group = "qbittorrent";
              uid = 5001;
              extraGroups = ["media"];  # Add to shared media group
              home = "/var/lib/qBittorrent";
              createHome = false;
              isSystemUser = true;
            };
            radarr = {
              description = "Radarr user";
              group = "radarr";
              uid = 5002;
              extraGroups = ["media" "movies"];  # Add to shared media group
              hashedPasswordFile = "/persistence/passwords/radarr";
              isNormalUser = true;
            };
            sonarr = {
              description = "Sonarr user";
              group = "sonarr";
              uid = 5003;
              extraGroups = ["media" "tv"];  # Add to shared media group
              hashedPasswordFile = "/persistence/passwords/sonarr";
              isNormalUser = true;
            };
            jellyfin = {
              description = "Jellyfin user";
              group = "jellyfin";
              uid = 5005;
              extraGroups = ["media" "movies" "tv" "music"];  # Add to shared media group
              hashedPasswordFile = "/persistence/passwords/jellyfin";
              isNormalUser = true;
            };
            privoxy = {
              description = "Privoxy user";
              group = "privoxy";
              uid = 5006;
              hashedPasswordFile = "/persistence/passwords/privoxy";
              isNormalUser = true;
            };
            monitoring = {
              description = "Monitoring user";
              group = "monitoring";
              uid = 5015;
              hashedPasswordFile = "/persistence/passwords/monitoring";
              isNormalUser = true;
            };
            deluge = {
              description = "Deluge user";
              group = "deluge";
              uid = 5010;
              extraGroups = ["media"];
              home = "/var/lib/deluge";
              createHome = false;
              isSystemUser = true;
            };
            root = {
              hashedPasswordFile = "/persistence/passwords/root";
            };
          };
        };
      })
    ];
  };
}
