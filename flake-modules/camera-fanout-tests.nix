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
    };
}
