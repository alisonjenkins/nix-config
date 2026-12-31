# Holds a LACT profile while a GameMode game runs, in place of GameMode's own
# GPU setting. GameMode writes the performance level straight to sysfs, so it
# would overwrite the VR profile of a session that is already running. LACT
# keeps holds in a stack, so the two can share the card.
{ config, lib, pkgs, ... }:
let
  profile = config.modules.gamemodeGpuProfile;
  gameUnit = "gamemode-nix-daemon-cap.service";
in
{
  options.modules.gamemodeGpuProfile = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "Game";
    description = ''
      LACT profile to hold while a GameMode game runs. It gives way to a
      SteamVR session. Setting it turns GameMode's own GPU setting off.
    '';
  };

  config = lib.mkIf (profile != null) {
    assertions = [
      {
        assertion = config.services.lact.enable
          && config.services.lact.settings.profiles or { } ? ${profile};
        message = "modules.gamemodeGpuProfile needs services.lact with a profile named ${profile}.";
      }
      {
        assertion = config.modules.gamemodeNixDaemonCap.enable;
        message = "modules.gamemodeGpuProfile follows ${gameUnit}, so it needs modules.gamemodeNixDaemonCap.enable.";
      }
    ];

    # Tied to the unit GameMode's hooks already start and stop, so users get no
    # further polkit rights.
    systemd.services.gamemode-gpu-profile = {
      description = "Hold the ${profile} LACT profile while a GameMode game runs";
      wantedBy = [ gameUnit ];
      partOf = [ gameUnit ];
      after = [ "lactd.service" ];
      startLimitIntervalSec = 0;
      serviceConfig = {
        Type = "simple";
        ExecStart = "${lib.getExe pkgs.lact-hold-profile} --yield-to '/dev/shm/u*-ValveIPCSharedObj-SteamVR' ${lib.escapeShellArg profile}";
        Restart = "on-failure";
        RestartSec = "5s";
      };
    };
  };
}
