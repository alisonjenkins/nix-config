# One nice level for games, whoever sets it.
#
# GameMode renices a game when it registers; ananicy-cpp applies its rule on
# every exec and fork, so again whenever the game starts a thread. With two
# different values ananicy undoes GameMode's. Both read this one instead.
{ config, inputs, lib, pkgs, ... }:
let
  cfg = config.modules.gamePriority;

  patchesDir = builtins.path { path = inputs.self + "/patches"; name = "nix-config-patches"; };

  gameType = nice: ''{ "type": "Game", "nice": ${toString nice},'';
in
{
  options.modules.gamePriority = {
    enable = lib.mkEnableOption "one nice level for games in GameMode and ananicy";

    nice = lib.mkOption {
      type = lib.types.ints.between (-20) (-1);
      default = -10;
      description = "Nice level for games. Keep it above -12, where the VR compositor runs.";
    };
  };

  config = lib.mkIf cfg.enable {
    programs.gamemode = {
      package = pkgs.gamemode.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ "${patchesDir}/gamemode-renice-inherited-boost.patch" ];
      });
      settings.general.renice = -cfg.nice;
    };

    services.ananicy = {
      rulesProvider = pkgs.ananicy-rules-cachyos.overrideAttrs (old: {
        postInstall = (old.postInstall or "") + ''
          substituteInPlace $out/etc/ananicy.d/00-types.types \
            --replace-fail '${gameType (-5)}' '${gameType cfg.nice}'
        '';
      });

      extraRules = [
        { name = "wine-preloader"; inherit (cfg) nice; ioclass = "realtime"; }
        { name = "wine64-preloader"; inherit (cfg) nice; ioclass = "realtime"; }
        { name = "proton"; inherit (cfg) nice; ioclass = "realtime"; }

        # The bundled rules cover vrserver but not the compositor, which must
        # outrank the game or the headset drops frames.
        { name = "vrcompositor"; type = "LowLatency_RT"; }
        { name = "vrcompositor.real"; type = "LowLatency_RT"; }
      ];
    };
  };
}
