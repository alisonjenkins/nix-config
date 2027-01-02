{ inputs, lib, ... }:
let
  drive = "/dev/disk/by-id/nvme-Samsung_SSD_9100_PRO_2TB_S7YFNJ0L222462A";
  keyFile = "/etc/luks/k8s-master-1-data.key";
  label = "k8s-master-1-data";

  mkDisk = device: {
    disko.devices = {
      disk.${label} = {
        type = "disk";
        inherit device;
        content = {
          type = "gpt";
          partitions.luks = {
            size = "100%";
            inherit label;
            type = "CA7D7CCB-63ED-4C53-861C-1742536059CC"; # GPT type for LUKS
            content = {
              type = "luks";
              name = "k8s_master_1_data_crypt";
              initrdUnlock = false;
              settings = {
                inherit keyFile;
                allowDiscards = true;
                bypassWorkqueues = true;
              };
              # The guest's disks were created with 512-byte sectors.
              extraFormatArgs = [ "--type luks2" "--sector-size 512" ];
              content = {
                type = "lvm_pv";
                vg = "k8s_master_1_data";
              };
            };
          };
        };
      };

      lvm_vg.k8s_master_1_data = {
        type = "lvm_vg";
        lvs = {
          # No content: these two hold a copy of the old disks. nix-store
          # was 300G then and has been grown since.
          root.size = "290G";
          nix-store.size = "600G";
          nix-builds = {
            size = "400G";
            content = {
              type = "filesystem";
              format = "ext4";
              extraArgs = [ "-L" "nix-builds" ];
            };
          };
        };
      };
    };
  };

  mkFormatter = { pkgs, device }:
    pkgs.writeShellApplication {
      name = "format-k8s-master-1-data";
      runtimeInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.util-linux ];
      text = ''
        device=${lib.escapeShellArg device}
        key=${lib.escapeShellArg keyFile}
        label=${lib.escapeShellArg label}

        die() { echo "format-k8s-master-1-data: $*" >&2; exit 1; }

        [ "$(id -u)" -eq 0 ] || die "run this as root"
        [ -b "$device" ] || die "drive $device is not present"

        # Held until disko exits: exec keeps the descriptor open.
        exec 9> /run/lock/format-k8s-master-1-data.lock
        flock --nonblock 9 || die "already running"

        ours=no
        if lsblk --noheadings --output PARTLABEL "$device" | grep -Fxq "$label"; then
          ours=yes
        fi
        signatures=$(wipefs --no-act --noheadings "$device")
        if [ "$ours" = no ] && [ -n "$signatures" ]; then
          die "drive $device is not empty, and has no $label partition; nothing was changed"
        fi

        # disko formats a labelled partition that is not LUKS, whatever it holds.
        while read -r part partlabel; do
          [ "$partlabel" = "$label" ] || continue
          holds=$(wipefs --no-act --noheadings --output TYPE "$part" | sort -u)
          case $holds in
            "" | crypto_LUKS) ;;
            *) die "partition $part is labelled $label but holds $holds; nothing was changed" ;;
          esac
        done < <(lsblk --noheadings --raw --output PATH,PARTLABEL "$device")

        if [ ! -e "$key" ]; then
          # A new key cannot open an existing LUKS partition.
          [ "$ours" = no ] || die "$label exists but its key $key is missing; restore the key"
          install -d -m 0700 "$(dirname "$key")"
          (umask 0377 && head -c 64 /dev/urandom > "$key")
        fi
        [ "$(stat -c %s "$key")" -eq 64 ] || die "key $key is not 64 bytes long"

        exec ${lib.getExe (inputs.disko.lib._cliFormat (mkDisk device) pkgs)}
      '';
    };
in
{
  # Only the drive that holds home-k8s-master-1's disks. It is kept out of
  # this host's own disko config, because wiping with that one also wipes the
  # boot drives. Steps: docs/home-k8s-master-1-build-disk.md.
  flake.diskoConfigurations.k8s-master-1-data = mkDisk drive;

  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      # The VM test overrides `device`.
      packages.format-k8s-master-1-data =
        lib.makeOverridable mkFormatter { inherit pkgs; device = drive; };
    };
}
