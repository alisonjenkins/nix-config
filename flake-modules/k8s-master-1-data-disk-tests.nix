{ inputs, self, ... }:
let
  lib = inputs.nixpkgs.lib;
  host = self.nixosConfigurations.home-kvm-hypervisor-1.config;
  lvUnits = lib.filter (lib.hasPrefix "dev-k8s_master_1_data-")
    host.systemd.services.nixvirt.wants;
in
{
  # NixOS VM test for the drive that holds home-k8s-master-1's disks: the
  # formatter, growing an LV, and unlocking at boot with the host's crypttab.
  #
  # Under `packages`, not `checks`, for the same reason as hetzner-tests.nix:
  # `nix flake check` builds every check, and a VM boot is too slow for that.
  #
  # Run with: nix build .#k8s-master-1-data-disk
  perSystem = { self', system, pkgs, ... }:
    let
      formatterFor = serial: lib.getExe (self'.packages.format-k8s-master-1-data.override {
        device = "/dev/disk/by-id/virtio-${serial}";
      });
    in
    lib.optionalAttrs (system == "x86_64-linux") {
      packages.k8s-master-1-data-disk = pkgs.testers.runNixOSTest {
        name = "k8s-master-1-data-disk";

        nodes.machine = { pkgs, ... }: {
          environment.systemPackages = [ pkgs.cryptsetup ];
          virtualisation.emptyDiskImages = [
            # Same size as the real drive; the image is sparse.
            { size = 1907729; driveConfig.deviceExtraOpts.serial = "data"; }
            { size = 64; driveConfig.deviceExtraOpts.serial = "other"; }
            { size = 64; driveConfig.deviceExtraOpts.serial = "labelled"; }
          ];
        };

        testScript = ''
          crypttab = ${builtins.toJSON host.environment.etc.crypttab.text}
          lv_units = ${builtins.toJSON lvUnits}
          format_data = "${formatterFor "data"}"
          format_other = "${formatterFor "other"}"
          format_labelled = "${formatterFor "labelled"}"
          key = "/etc/luks/k8s-master-1-data.key"
          part = "/dev/disk/by-partlabel/k8s-master-1-data"
          vg = "/dev/k8s_master_1_data"

          def size(lv):
              return int(machine.succeed(f"blockdev --getsize64 {vg}/{lv}"))

          def refuses(command, reason):
              status, output = machine.execute(f"{command} 2>&1")
              assert status != 0, f"{command} was not refused"
              assert reason in output, output

          assert len(lv_units) == 3, lv_units
          machine.wait_for_unit("multi-user.target")

          with subtest("a drive with someone else's data is refused"):
              machine.succeed("mkfs.ext4 -q /dev/disk/by-id/virtio-other")
              other = machine.succeed("sha256sum /dev/disk/by-id/virtio-other")
              refuses(format_other, "is not empty")
              machine.fail(f"test -e {key}")

          with subtest("an empty drive gets the whole layout"):
              machine.succeed(f"{format_data} >&2")
              machine.succeed("udevadm settle")
              dump = machine.succeed(f"cryptsetup luksDump {part}")
              assert "sector: 512 [bytes]" in dump, dump
              machine.succeed(f"cryptsetup isLuks --type luks2 {part}")
              assert machine.succeed(f"stat -c '%a %s' {key}").strip() == "400 64"
              # Exact sizes of the qcow2 disks that are copied in.
              assert size("root") == 311385128960, size("root")
              assert size("nix-store") == 322122547200, size("nix-store")
              assert size("nix-builds") == 400 * 1024**3, size("nix-builds")
              label = machine.succeed(f"blkid -o value -s LABEL {vg}/nix-builds").strip()
              assert label == "nix-builds", label

          with subtest("nix-builds grows while mounted"):
              machine.succeed(
                  f"echo raw-guest-data | dd of={vg}/root conv=fsync",
                  f"mkdir -p /mnt && mount {vg}/nix-builds /mnt && echo kept > /mnt/file",
                  "lvextend -L +200G k8s_master_1_data/nix-builds",
                  f"resize2fs {vg}/nix-builds",
              )
              assert size("nix-builds") == 600 * 1024**3, size("nix-builds")
              fs = int(machine.succeed("df -B1 --output=size /mnt | tail -1"))
              assert fs > 580 * 1024**3, fs
              machine.succeed("umount /mnt")

          def assert_data_kept():
              assert "raw-guest-data" in machine.succeed(f"head -c 14 {vg}/root")
              machine.succeed(f"mount {vg}/nix-builds /mnt && grep -x kept /mnt/file && umount /mnt")
              assert size("nix-builds") == 600 * 1024**3, size("nix-builds")

          with subtest("a second run keeps the data, the key and the new size"):
              before = machine.succeed(f"sha256sum {key}")
              machine.succeed(f"{format_data} >&2")
              machine.succeed("udevadm settle")
              assert machine.succeed(f"sha256sum {key}") == before
              assert_data_kept()

          with subtest("a second run at the same time is refused"):
              refuses(f"flock /run/lock/format-k8s-master-1-data.lock {format_data}", "already running")

          with subtest("a labelled partition holding a filesystem is refused"):
              machine.succeed(
                  "wipefs -q --all /dev/disk/by-id/virtio-labelled",
                  "echo 'type=linux, name=k8s-master-1-data' | sfdisk -q --label gpt /dev/disk/by-id/virtio-labelled",
                  "udevadm settle",
                  "mkfs.ext4 -q /dev/disk/by-id/virtio-labelled-part1",
                  "udevadm settle",
              )
              labelled = machine.succeed("sha256sum /dev/disk/by-id/virtio-labelled")
              refuses(format_labelled, "holds ext4")
              assert machine.succeed("sha256sum /dev/disk/by-id/virtio-labelled") == labelled
              # Two partitions with one label would make {part} ambiguous below.
              machine.succeed("wipefs -q --all /dev/disk/by-id/virtio-labelled-part1 /dev/disk/by-id/virtio-labelled", "udevadm settle")
              machine.succeed(f"udevadm trigger --settle && cryptsetup isLuks {part}")

          with subtest("a lost key is reported, not replaced"):
              machine.succeed(f"mv {key} /root/key")
              refuses(format_data, "its key")
              machine.fail(f"test -e {key}")
              machine.succeed(f"mv /root/key {key}")

          with subtest("the host's crypttab brings all three LVs back at boot"):
              # Written late: systemd would open the partition during formatting.
              machine.succeed(f"cat > /etc/crypttab <<'EOF'\n{crypttab}EOF")
              machine.shutdown()
              machine.start()
              for unit in lv_units:
                  machine.wait_for_unit(unit)
              assert_data_kept()

          with subtest("the other drive was never touched"):
              assert machine.succeed("sha256sum /dev/disk/by-id/virtio-other") == other
        '';
      };
    };
}
