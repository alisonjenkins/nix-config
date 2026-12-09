{ inputs, self, ... }:
let
  lib = inputs.nixpkgs.lib;
in
{
  # Evaluates modules/vr's Steam Frame dongle workarounds (rtw89_8852cu) and
  # exercises the generated udev init script against synthetic sysfs/debugfs
  # trees.
  #
  # Run with: nix build .#checks.x86_64-linux.vr-frame-dongle-eval
  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      checks.vr-frame-dongle-eval =
        let
          eval = vrCfg: lib.nixosSystem {
            inherit system;
            modules = [
              self.nixosModules.vr
              {
                modules.vr = vrCfg;
                networking.networkmanager.enable = true;
                boot.loader.grub.enable = false;
                fileSystems."/" = { device = "none"; fsType = "tmpfs"; };
                system.stateVersion = "25.11";
              }
            ];
          };

          enabledCfg = (eval {
            enable = true;
            frameDongle = {
              disablePowerSave = true;
              preserveMacAddress = true;
            };
          }).config;

          defaultCfg = (eval { enable = true; }).config;

          nmConf = enabledCfg.environment.etc."NetworkManager/NetworkManager.conf".source;
          defaultNmConf = defaultCfg.environment.etc."NetworkManager/NetworkManager.conf".source;
          udevRules = enabledCfg.services.udev.extraRules;
          defaultUdevRules = defaultCfg.services.udev.extraRules;
          modprobe = enabledCfg.boot.extraModprobeConfig;
          defaultModprobe = defaultCfg.boot.extraModprobeConfig;

          expect = name: ok: lib.assertMsg ok "vr-frame-dongle-eval: ${name}";
        in
        assert expect "modprobe sets disable_ps_mode=Y when enabled"
          (lib.hasInfix "options rtw89_core disable_ps_mode=Y" modprobe);
        assert expect "modprobe omits rtw89_core by default"
          (!lib.hasInfix "rtw89_core" defaultModprobe);
        assert expect "udev disables USB autosuspend for 28de:2432"
          (lib.hasInfix ''ATTR{idVendor}=="28de", ATTR{idProduct}=="2432", ATTR{power/control}="on"'' udevRules);
        assert expect "udev runs steam-frame-dongle-init on rtw89_8852cu"
          (lib.hasInfix "steam-frame-dongle-init" udevRules);
        assert expect "udev omits dongle rules by default"
          (!lib.hasInfix "rtw89_8852cu" defaultUdevRules && !lib.hasInfix "28de" defaultUdevRules);
        pkgs.runCommand "vr-frame-dongle-eval"
          {
            inherit nmConf defaultNmConf udevRules;
            nativeBuildInputs = [ pkgs.gnugrep pkgs.coreutils ];
          }
          ''
            set -euo pipefail

            # NetworkManager.conf renders both driver-scoped sections and merges
            # wifi.powersave + wifi.cloned-mac-address cleanly.
            grep -q '^\[device-steam-frame-dongle\]$' "$nmConf"
            grep -q '^wifi\.scan-rand-mac-address=false$' "$nmConf"
            grep -q '^\[connection-steam-frame-dongle\]$' "$nmConf"
            grep -q '^wifi\.powersave=2$' "$nmConf"
            grep -q '^wifi\.cloned-mac-address=permanent$' "$nmConf"
            if grep -q 'steam-frame-dongle' "$defaultNmConf"; then
              echo "vr-frame-dongle-eval: default NetworkManager.conf unexpectedly has dongle section" >&2
              exit 1
            fi

            script="$(printf '%s\n' "$udevRules" | grep -oE '/nix/store/[^" ]+/bin/steam-frame-dongle-init' | head -n1)"
            if [ -z "$script" ] || [ ! -x "$script" ]; then
              echo "vr-frame-dongle-eval: could not locate executable steam-frame-dongle-init in udev rules" >&2
              exit 1
            fi

            tmp="$(mktemp -d)"
            mkdir -p "$tmp/sys/wlp0/phy80211" "$tmp/debug/phy9/rtw89"
            printf 'phy9\n' > "$tmp/sys/wlp0/phy80211/name"

            # Case 1: preserves existing bits (0x04 -> 0x24).
            printf 'Disabled DM: 0x04\n[2] SAR: Y\n' > "$tmp/debug/phy9/rtw89/disable_dm"
            FRAME_DONGLE_SKIP_IW=1 \
              FRAME_DONGLE_SYSFS_NET="$tmp/sys" \
              FRAME_DONGLE_DEBUGFS_IEEE80211="$tmp/debug" \
              "$script" wlp0 2>"$tmp/err1"
            [ "$(cat "$tmp/debug/phy9/rtw89/disable_dm")" = "0x24" ]
            grep -q 'event=frame_dongle_ips_disabled.*prev=0x4 next=0x24' "$tmp/err1"

            # Case 2: idempotent when bit 0x20 is already set.
            printf 'Disabled DM: 0x24\n' > "$tmp/debug/phy9/rtw89/disable_dm"
            FRAME_DONGLE_SKIP_IW=1 \
              FRAME_DONGLE_SYSFS_NET="$tmp/sys" \
              FRAME_DONGLE_DEBUGFS_IEEE80211="$tmp/debug" \
              "$script" wlp0 2>"$tmp/err2"
            grep -q '^Disabled DM: 0x24$' "$tmp/debug/phy9/rtw89/disable_dm"
            [ ! -s "$tmp/err2" ]

            # Case 3: exits 0 and logs structured skip when debugfs is off.
            FRAME_DONGLE_SKIP_IW=1 \
              FRAME_DONGLE_SYSFS_NET="$tmp/sys" \
              FRAME_DONGLE_DEBUGFS_IEEE80211="$tmp/missing-debugfs" \
              "$script" wlp0 2>"$tmp/err3"
            grep -q 'event=frame_dongle_ips_skip reason=debugfs_unavailable' "$tmp/err3"

            # Case 3b: skips without clobbering when disable_dm format is unexpected.
            printf 'unexpected\n' > "$tmp/debug/phy9/rtw89/disable_dm"
            FRAME_DONGLE_SKIP_IW=1 \
              FRAME_DONGLE_SYSFS_NET="$tmp/sys" \
              FRAME_DONGLE_DEBUGFS_IEEE80211="$tmp/debug" \
              "$script" wlp0 2>"$tmp/err3b"
            [ "$(cat "$tmp/debug/phy9/rtw89/disable_dm")" = "unexpected" ]
            grep -q 'event=frame_dongle_ips_skip reason=unexpected_format' "$tmp/err3b"

            # Case 4: rejects missing interface argument.
            if FRAME_DONGLE_SKIP_IW=1 "$script" 2>"$tmp/err4"; then
              echo "vr-frame-dongle-eval: expected non-zero exit for missing iface" >&2
              exit 1
            fi
            grep -q 'event=frame_dongle_init status=error reason=missing_iface' "$tmp/err4"

            cp "$nmConf" "$out"
          '';
    };
}
