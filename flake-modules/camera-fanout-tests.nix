{ inputs, self, ... }:
let
  lib = inputs.nixpkgs.lib;

  # Default-mode output of modules/virtual-cameras (enable only, every other
  # option left at its default) as it renders on main, before camera-fanout.
  # Golden: evaluated against main's nixosModules.virtual-cameras, then Nix
  # store paths replaced with /nix/store/STORE (see `normalise` below). Sections:
  # boot.extraModprobeConfig, each WirePlumber conf file in
  # configPackages (default hideFromPipewire), and the virtual-camera@.service
  # unit text.
  golden = ''
      === extraModprobeConfig
      options v4l2loopback devices=4 video_nr=10,11,12,13 card_label="Virtual Camera 1,Virtual Camera 2,Virtual Camera 3,Virtual Camera 4" exclusive_caps=1,1,1,1 max_buffers=2


      === wireplumber 55-hide-v4l2loopback.conf
      monitor.v4l2.rules = [
        {
          matches = [
            {
              api.v4l2.cap.driver = "v4l2 loopback"
            }
          ]
          actions = {
            update-props = {
              device.disabled = true
              node.disabled = true
            }
          }
        }
      ]
      === unit virtual-camera@.service
      [Unit]
      After=pipewire.service wireplumber.service
      Description=Feed PipeWire camera into virtual camera %i
      Wants=pipewire.service wireplumber.service

      [Service]
      Environment="GST_PLUGIN_SYSTEM_PATH_1_0=/nix/store/STORE/lib/gstreamer-1.0:/nix/store/STORE/lib/gstreamer-1.0:/nix/store/STORE/lib/gstreamer-1.0:/nix/store/STORE/lib/gstreamer-1.0"
      Environment="LOCALE_ARCHIVE=/nix/store/STORE/lib/locale/locale-archive"
      Environment="PATH=/nix/store/STORE/bin:/nix/store/STORE/bin:/nix/store/STORE/bin:/nix/store/STORE/bin:/nix/store/STORE/bin:/nix/store/STORE/sbin:/nix/store/STORE/sbin:/nix/store/STORE/sbin:/nix/store/STORE/sbin:/nix/store/STORE/sbin"
      Environment="TZDIR=/nix/store/STORE/share/zoneinfo"
      ExecStart=/nix/store/STORE %i
      Restart=on-failure
      RestartSec=2
      Type=exec
  '';

  # Store paths change with every nixpkgs bump; hash, name and version are
  # all dropped so the check pins structure, not package versions.
  normalise = "sed -E 's#/nix/store/[a-z0-9]{32}-[^/:\" ]+#/nix/store/STORE#g'";
in
{
  # Pins the default-mode output of modules/virtual-cameras to main's, so the
  # camera-fanout changes cannot silently alter hosts that do not set `source`
  # or any per-slot option (the laptops).
  #
  # Run with: nix build .#checks.x86_64-linux.virtual-cameras-eval
  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      checks.virtual-cameras-eval =
        let
          sys = lib.nixosSystem {
            inherit system;
            modules = [
              self.nixosModules.virtual-cameras
              {
                modules.virtual-cameras.enable = true;
                boot.loader.grub.enable = false;
                fileSystems."/" = { device = "none"; fsType = "tmpfs"; };
                system.stateVersion = "25.11";
              }
            ];
          };
          cfg = sys.config;
        in
        pkgs.runCommand "virtual-cameras-eval"
          {
            passAsFile = [ "expected" ];
            expected = golden;
            modprobe = cfg.boot.extraModprobeConfig;
            unit = builtins.unsafeDiscardStringContext
              cfg.systemd.user.units."virtual-camera@.service".text;
            wp = pkgs.symlinkJoin {
              name = "virtual-cameras-wireplumber";
              paths = cfg.services.pipewire.wireplumber.configPackages;
            };
          }
          ''
            {
              printf '=== extraModprobeConfig\n'
              printf '%s' "$modprobe"
              for f in "$wp"/share/wireplumber/wireplumber.conf.d/*; do
                printf '=== wireplumber %s\n' "$(basename "$f")"
                cat "$f"
              done
              printf '=== unit virtual-camera@.service\n'
              printf '%s' "$unit"
            } > actual.txt

            ${normalise} actual.txt | sed '$a\' > actual.norm
            ${normalise} "$expectedPath" | sed '$a\' > expected.norm

            if ! diff -u expected.norm actual.norm; then
              echo "virtual-cameras-eval: default-mode output differs from main (expected = main golden, actual = this branch)" >&2
              exit 1
            fi
            cp actual.txt $out
          '';

      # Device mode with an mjpeg slot: camera-fanout gets `=mjpeg`, the slot
      # always enumerates (exclusive_caps=0), PipeWire sees it, and a mode set
      # on it is refused.
      #
      # Run with: nix build .#checks.x86_64-linux.virtual-cameras-mjpeg-eval
      checks.virtual-cameras-mjpeg-eval =
        let
          eval = slot2: lib.nixosSystem {
            inherit system;
            modules = [
              self.nixosModules.virtual-cameras
              {
                modules.virtual-cameras = {
                  enable = true;
                  source = "device";
                  count = 2;
                  cameraCard = "Test Camera";
                  slots."2" = slot2;
                };
                # Only the arguments matter here; a stub keeps the crate unbuilt.
                nixpkgs.overlays = [
                  (final: _: { camera-fanout = final.writeShellScriptBin "camera-fanout" ""; })
                ];
                boot.loader.grub.enable = false;
                fileSystems."/" = { device = "none"; fsType = "tmpfs"; };
                system.stateVersion = "25.11";
              }
            ];
          };
          cfg = (eval { format = "mjpeg"; pipewire = true; label = "Webcam MJPEG"; }).config;
          failed = assertions: map (a: a.message) (lib.filter (a: !a.assertion) assertions);
          withMode = failed (eval { format = "mjpeg"; width = 640; }).config.assertions;
          wp = builtins.readFile "${lib.head cfg.services.pipewire.wireplumber.configPackages}/share/wireplumber/wireplumber.conf.d/55-camera-fanout.conf";
          execStart = cfg.systemd.user.services.camera-fanout.serviceConfig.ExecStart;
          expect = name: ok: lib.assertMsg ok "virtual-cameras-mjpeg-eval: ${name}";
        in
        assert expect "ExecStart passes video11=mjpeg"
          (lib.hasInfix "/dev/video11=mjpeg" execStart);
        assert expect "the yuyv slot keeps its mode"
          (lib.hasInfix "/dev/video10=1280x720@30" execStart);
        assert expect "mjpeg slot has exclusive_caps=0"
          (lib.hasInfix "exclusive_caps=1,0 " cfg.boot.extraModprobeConfig);
        assert expect "mjpeg slot gets a fixed node.name"
          (lib.hasInfix "node.name = \"virtual-camera-2\"" wp);
        assert expect "a valid mjpeg slot passes every assertion"
          (failed cfg.assertions == [ ]);
        assert expect "a mode on an mjpeg slot is refused"
          (lib.any (lib.hasInfix "an mjpeg slot") withMode);
        pkgs.writeText "virtual-cameras-mjpeg-eval" execStart;

      # NixOS VM test for pkgs/camera-fanout. The guest has a v4l2loopback
      # "camera" (/dev/video10), four YUYV output slots (/dev/video11-14) and one
      # MJPEG passthrough slot (/dev/video15, exclusive_caps=0), so the
      # daemon's real V4L2 ioctls run against a kernel driver. No host
      # /dev/video* device is opened.
      #
      # The daemon is started directly with the arguments modules/virtual-cameras
      # builds in device mode (module defaults: input 1920x1080@60, slots
      # 1280x720@30). The writer is ffmpeg looping the synthetic fixtures as MJPG.
      #
      # Under `packages`, not `checks`, for the same reason as wifi-regdom-tests.nix:
      # a VM boot is too slow for `nix flake check`.
      #
      # Run with: nix build .#camera-fanout-vm
      packages.camera-fanout-vm = pkgs.testers.runNixOSTest {
        name = "camera-fanout-vm";

        nodes.machine = { config, pkgs, ... }: {
          virtualisation.memorySize = 2048;
          virtualisation.cores = 2;

          boot.extraModulePackages = [ config.boot.kernelPackages.v4l2loopback ];
          boot.kernelModules = [ "v4l2loopback" ];
          boot.extraModprobeConfig = ''
            options v4l2loopback devices=6 video_nr=10,11,12,13,14,15 card_label="Camera,Slot1,Slot2,Slot3,Slot4,Passthrough" exclusive_caps=1,1,1,1,1,0 max_buffers=2
          '';

          environment.systemPackages = [
            pkgs.ffmpeg-headless
            pkgs.v4l-utils
            self.packages.${system}.camera-fanout
          ];
        };

        testScript = ''
          WRITER = "ffmpeg -nostdin -loglevel error -re -loop 1 -framerate 30 -start_number 0 -i ${self + "/pkgs/camera-fanout/tests/fixtures"}/frame-%d.jpg -c:v copy -f v4l2 /dev/video10"
          DAEMON = "camera-fanout --device /dev/video10 --input 1920x1080@60 --output /dev/video11=1280x720@30 --output /dev/video12=1280x720@30 --output /dev/video13=1280x720@30 --output /dev/video14=1280x720@30 --output /dev/video15=mjpeg"

          def start_writer():
              machine.succeed("pkill -x ffmpeg || true")
              machine.succeed(f"setsid -f {WRITER} > /tmp/writer.log 2>&1 < /dev/null")

          # 60 frames of YUYV 1280x720 (2 bytes per pixel).
          SLOT_BYTES = 60 * 1280 * 720 * 2

          def read_all_slots():
              machine.succeed("rm -f /tmp/read-*.rc /tmp/read-*.yuv /tmp/read-*.log")
              for n in [11, 12, 13, 14]:
                  machine.succeed(
                      f"setsid -f sh -c 'timeout --foreground 15 v4l2-ctl -d /dev/video{n} --stream-mmap --stream-count=60 --stream-to=/tmp/read-{n}.yuv > /tmp/read-{n}.log 2>&1; echo $? > /tmp/read-{n}.rc' >/dev/null 2>&1 </dev/null"
                  )
              for n in [11, 12, 13, 14]:
                  machine.wait_until_succeeds(f"test -s /tmp/read-{n}.rc", timeout=30)
              for n in [11, 12, 13, 14]:
                  rc = machine.succeed(f"cat /tmp/read-{n}.rc").strip()
                  size = int(machine.succeed(f"stat -c %s /tmp/read-{n}.yuv"))
                  assert rc == "0", f"slot {n}: v4l2-ctl exit {rc}"
                  assert size == SLOT_BYTES, f"slot {n}: {size} bytes, want {SLOT_BYTES} (60 frames)"

          machine.wait_for_unit("multi-user.target")
          machine.wait_until_succeeds("test -e /dev/video10 && test -e /dev/video15", timeout=60)

          with subtest("v4l2loopback accepts MJPG as an output format"):
              start_writer()
              machine.wait_until_succeeds("v4l2-ctl -d /dev/video10 --get-fmt-video | grep -q MJPG", timeout=60)
              machine.succeed("timeout 60 v4l2-ctl -d /dev/video10 --stream-mmap --stream-count=5 --stream-to=/tmp/camera.mjpg")
              assert int(machine.succeed("stat -c %s /tmp/camera.mjpg")) > 0

          with subtest("daemon fans the camera out to all four slots"):
              machine.succeed(f"setsid -f {DAEMON} > /tmp/fanout.log 2>&1 < /dev/null")
              machine.wait_until_succeeds("pgrep -x camera-fanout", timeout=30)
              for n in [11, 12, 13, 14]:
                  machine.wait_until_succeeds(f"v4l2-ctl -d /dev/video{n} --get-fmt-video | grep -q YUYV", timeout=60)
              pid = machine.succeed("pgrep -x camera-fanout").strip()
              machine.succeed("sleep 5")

          with subtest("four concurrent readers each get 60 frames"):
              read_all_slots()

          with subtest("a slot nobody reads costs next to nothing"):
              journal = "journalctl --no-pager -o cat _COMM=camera-fanout"
              machine.fail(f"{journal} | grep -q 'readers are not reported'")
              machine.succeed(f"{journal} | grep -q 'reader changed'")

              def cpu_ticks():
                  fields = machine.succeed(f"cat /proc/{pid}/stat").rsplit(")", 1)[1].split()
                  return int(fields[11]) + int(fields[12])

              def ticks_over_5s():
                  before = cpu_ticks()
                  machine.succeed("sleep 5")
                  return cpu_ticks() - before

              idle = ticks_over_5s()
              machine.succeed("setsid -f timeout 20 v4l2-ctl -d /dev/video11 --stream-mmap > /tmp/busy.log 2>&1 < /dev/null")
              machine.succeed("sleep 1")
              busy = ticks_over_5s()
              # A reader that dies without stopping its stream must not keep the slot busy.
              # nixpkgs wraps v4l2-ctl, and the kernel keeps 15 characters of the name.
              machine.succeed("pkill -KILL -x '[.]v4l2-ctl-wrapp'")
              machine.succeed("sleep 1")
              after = ticks_over_5s()
              print(f"camera-fanout CPU ticks over 5 s: idle {idle}, one reader {busy}, reader killed {after}")
              assert idle * 4 < busy, f"idle {idle} ticks, one reader {busy}"
              assert after * 4 < busy, f"reader killed {after} ticks, one reader {busy}"

          with subtest("passthrough slot serves the camera's JPEGs"):
              machine.wait_until_succeeds("v4l2-ctl -d /dev/video15 --get-fmt-video | grep -q MJPG", timeout=60)
              machine.succeed("timeout 30 v4l2-ctl -d /dev/video15 --stream-mmap --stream-count=10 --stream-to=/tmp/pass.mjpg")
              head = machine.succeed("head -c 2 /tmp/pass.mjpg | od -An -tx1").split()
              assert head == ["ff", "d8"], f"passthrough frame starts {head}, want ff d8"
              # Per-frame bytesused: 10 frames stay far below 10 full 1080p buffers.
              size = int(machine.succeed("stat -c %s /tmp/pass.mjpg"))
              assert 0 < size < 10 * 1920 * 1080, f"passthrough read {size} bytes"

          with subtest("writer stop and restart: daemon recovers without exiting"):
              machine.succeed("pkill -x ffmpeg")
              machine.wait_until_succeeds("journalctl --no-pager -o cat _COMM=camera-fanout | grep -q 'camera reopen'", timeout=30)
              assert machine.succeed("pgrep -x camera-fanout").strip() == pid
              start_writer()
              read_all_slots()
              assert machine.succeed("pgrep -x camera-fanout").strip() == pid
        '';
      };
    };
}
