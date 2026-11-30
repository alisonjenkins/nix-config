{ inputs, self, ... }:
let
  lib = inputs.nixpkgs.lib;
in
{
  # NixOS VM test for modules/cloud-hypervisor-vms (nested KVM: the test
  # machine runs cloud-hypervisor, which boots a tiny busybox guest).
  #
  # Under `packages`, not `checks`, like hetzner-tests.nix: a VM boot is too
  # slow for `nix flake check`. Needs a builder with nested KVM.
  #
  # Run with: nix build .#cloud-hypervisor-vms-test -L
  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      packages.cloud-hypervisor-vms-test =
        let
          guestKernel = pkgs.linuxPackages.kernel;

          guestModules = pkgs.makeModulesClosure {
            # Modules live in the kernel's "modules" output.
            kernel = guestKernel.modules;
            firmware = pkgs.emptyDirectory;
            # allowMissing: some of these are built in.
            allowMissing = true;
            rootModules = [ "virtio_pci" "virtio_blk" "virtio_net" "evdev" "button" ];
          };

          busybox = pkgs.pkgsStatic.busybox;

          # The guest: report what it sees on the serial port, then power off
          # on the first input event (the ACPI power button is the only input
          # device cloud-hypervisor gives it).
          guestInit = pkgs.writeScript "guest-init" ''
            #!${busybox}/bin/sh
            export PATH=${busybox}/bin
            mount -t proc proc /proc
            mount -t sysfs sys /sys
            mount -t devtmpfs dev /dev
            for m in virtio_pci virtio_blk virtio_net evdev button; do
              modprobe "$m" 2>/dev/ttyS0
            done
            # Devices probe asynchronously; report only once they are there.
            for i in $(seq 30); do
              [ -e /sys/class/net/eth0 ] && [ -e /sys/block/vda ] && break
              sleep 1
            done
            ip link set eth0 up
            ip addr add 10.0.99.2/24 dev eth0
            (
              while true; do
                echo "GUEST-READY mac=$(cat /sys/class/net/eth0/address) disk_sectors=$(cat /sys/block/vda/size) discard_max_bytes=$(cat /sys/block/vda/queue/discard_max_bytes) rx_queues=$(ls /sys/class/net/eth0/queues | grep -c rx) watchdog=$(ls /dev/watchdog0 2>/dev/null)" > /dev/ttyS0
                sleep 2
              done
            ) &
            # Echo serial input back, so the test can prove host -> guest
            # input works (the LUKS passphrase path).
            ( while read -r line; do echo "GOT:$line"; done ) < /dev/ttyS0 > /dev/ttyS0 &
            until [ -e /dev/input/event0 ]; do sleep 1; done
            dd if=/dev/input/event0 of=/dev/null bs=24 count=1 2>/dev/null
            echo "GUEST-POWEROFF" > /dev/ttyS0
            poweroff -f
          '';

          guestInitrd = pkgs.makeInitrd {
            contents = [
              { object = guestInit; symlink = "/init"; }
              { object = "${guestModules}/lib/modules"; symlink = "/lib/modules"; }
            ];
          };
        in
        pkgs.testers.runNixOSTest {
          name = "cloud-hypervisor-vms";

          nodes.host = { ... }: {
            imports = [ self.nixosModules.cloud-hypervisor-vms ];

            virtualisation = {
              memorySize = 2048;
              cores = 2;
            };
            # Nested KVM. Only the CPU vendor's module loads; the other fails
            # harmlessly.
            boot.kernelModules = [ "kvm-amd" "kvm-intel" ];

            networking.useNetworkd = true;
            systemd.network = {
              enable = true;
              netdevs."10-br-test".netdevConfig = {
                Kind = "bridge";
                Name = "br-test";
                MTUBytes = "9000";
              };
              networks."10-br-test" = {
                matchConfig.Name = "br-test";
                address = [ "10.0.99.1/24" ];
                networkConfig.ConfigureWithoutCarrier = true;
                linkConfig.RequiredForOnline = "no";
              };
            };

            environment.systemPackages = [ pkgs.socat ];

            modules.cloudHypervisorVms = {
              enable = true;
              vms = {
                tiny = {
                  autostart = false;
                  vcpus = 2;
                  memoryMiB = 256;
                  firmware = null;
                  kernel = {
                    image = "${guestKernel.dev}/vmlinux";
                    initrd = "${guestInitrd}/initrd";
                    cmdline = "console=ttyS0 panic=-1";
                  };
                  disks = [ { path = "/var/lib/cloud-hypervisor/tiny.raw"; } ];
                  nics = [ {
                    tap = "vm-tiny";
                    mac = "52:54:00:12:34:56";
                    bridge = "br-test";
                    mtu = 9000;
                  } ];
                  shutdownTimeoutSec = 60;
                };

                # Error path: a passthrough device that is not on this host.
                vfio-missing = {
                  autostart = false;
                  vcpus = 1;
                  memoryMiB = 128;
                  firmware = null;
                  kernel.image = "${guestKernel.dev}/vmlinux";
                  balloon.enable = false;
                  pciDevices = [ "0000:ff:1f.7" ];
                };
              };
            };
          };

          testScript = ''
            import time

            sock = "/run/cloud-hypervisor/tiny/serial.sock"
            serial = "timeout 5 socat"

            host.wait_for_unit("multi-user.target")
            host.wait_for_unit("systemd-networkd.service")

            with subtest("tap is owned by the VMM user, multiqueue, on the bridge, jumbo"):
                host.wait_until_succeeds("ip link show vm-tiny")
                link = host.succeed("ip -d link show vm-tiny")
                assert "master br-test" in link, link
                assert "mtu 9000" in link, link
                assert "multi_queue" in link, link

            with subtest("fails clearly when the disk is missing"):
                host.fail("systemctl start cloud-hypervisor-tiny")
                host.succeed("journalctl -u cloud-hypervisor-tiny --no-pager | grep -q 'disk /var/lib/cloud-hypervisor/tiny.raw does not exist'")
                # Restart=on-failure would keep retrying; stop it.
                # stop also clears the failed state; reset-failed then finds the unit
                # unloaded and exits 1, hence || true.
                host.succeed("systemctl stop cloud-hypervisor-tiny; systemctl reset-failed cloud-hypervisor-tiny || true")

            host.succeed(
                "truncate -s 64M /var/lib/cloud-hypervisor/tiny.raw",
                "chown cloud-hypervisor:cloud-hypervisor /var/lib/cloud-hypervisor/tiny.raw",
            )
            host.succeed("systemctl start cloud-hypervisor-tiny")
            host.wait_for_unit("cloud-hypervisor-tiny.service")

            with subtest("VMM runs unprivileged and confined"):
                pid = host.succeed("systemctl show -P MainPID cloud-hypervisor-tiny").strip()
                status = host.succeed(f"cat /proc/{pid}/status")
                print(status)
                assert "Seccomp:\t2" in status, "seccomp filter not active"
                assert "NoNewPrivs:\t1" in status
                assert "CapEff:\t0000000000000000" in status, "VMM has capabilities"
                user = host.succeed(f"ps -o user:32= -p {pid}").strip()
                assert user == "cloud-hypervisor", user

            with subtest("guest boots and sees its disk, NIC and MAC"):
                # The driver runs commands under pipefail: piping socat into
                # grep -m1 fails on a match (socat gets EPIPE), so capture first.
                try:
                    line = host.wait_until_succeeds(
                        f"{serial} -u UNIX-CONNECT:{sock} - > /tmp/serial.out || true; grep -m1 GUEST-READY /tmp/serial.out",
                        timeout=120,
                    )
                finally:
                    print(host.execute("cat /tmp/serial.out")[1])
                print(line)
                assert "mac=52:54:00:12:34:56" in line, line
                assert "disk_sectors=131072" in line, line
                assert "rx_queues=2" in line, line

            with subtest("guest is reachable over the bridge"):
                host.wait_until_succeeds("ping -c1 -W2 10.0.99.2", timeout=60)

            with subtest("serial input reaches the guest (passphrase path)"):
                host.wait_until_succeeds(
                    f"(echo serial-passphrase-test; sleep 3) | {serial} - UNIX-CONNECT:{sock} > /tmp/input.out || true; grep -m1 GOT:serial-passphrase-test /tmp/input.out",
                    timeout=60,
                )

            with subtest("console helper connects without a tty"):
                host.wait_until_succeeds(
                    "sleep 5 | timeout 10 cloud-hypervisor-console tiny > /tmp/console.out || true; grep -m1 GUEST-READY /tmp/console.out",
                    timeout=60,
                )

            with subtest("console helper explains its usage"):
                out = host.fail("cloud-hypervisor-console 2>&1")
                assert "usage: cloud-hypervisor-console" in out, out

            with subtest("stop powers the guest off gracefully"):
                start = time.monotonic()
                host.succeed("systemctl stop cloud-hypervisor-tiny")
                took = time.monotonic() - start
                journal = host.succeed("journalctl -u cloud-hypervisor-tiny --no-pager")
                assert "guest powered off" in journal, journal
                assert took < 60, f"stop took {took:.0f}s, so the VMM was killed"

            with subtest("VFIO pre-start names the missing device"):
                host.fail("systemctl start cloud-hypervisor-vfio-missing")
                host.succeed("journalctl -u cloud-hypervisor-vfio-missing --no-pager | grep -q 'PCI device 0000:ff:1f.7 is not present'")
                host.succeed("systemctl stop cloud-hypervisor-vfio-missing")
          '';
        };
    };
}
