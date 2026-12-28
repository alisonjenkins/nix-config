# Caps nix-daemon's CPU while a GameMode game runs.
#
# GameMode's [custom] hooks run as the user, and `systemctl set-property
# nix-daemon.service` from there asks for the admin password at every game
# start and end. Polkit only sees the unit and the verb, not which property
# is set, so allowing that call would hand over every property of a root
# daemon. The hooks instead start and stop one root-owned unit whose commands
# are fixed here, and polkit lets the gamemode group do only that.
{ config, lib, pkgs, ... }:
let
  cfg = config.modules.gamemodeNixDaemonCap;

  unit = "gamemode-nix-daemon-cap";
  nixDaemonCap = lib.getExe pkgs.nix-daemon-cap;
  declaredQuota = config.systemd.services.nix-daemon.serviceConfig.CPUQuota or "";

  # gamemoded reads gamemode.ini with inih, whose lines stop at 200 bytes: an
  # inline hook with two store paths loses its tail, so each hook is one
  # script path. --no-ask-password makes a refused call fail instead of
  # opening a password dialog over the game.
  hook = name: message: verb: pkgs.writeShellScript name ''
    ${pkgs.libnotify}/bin/notify-send '${message}' || true
    exec ${config.systemd.package}/bin/systemctl --no-ask-password ${verb} ${unit}.service
  '';
in
{
  options.modules.gamemodeNixDaemonCap = {
    enable = lib.mkEnableOption "a CPU cap on nix-daemon while a GameMode game runs";

    quota = lib.mkOption {
      type = lib.types.strMatching "[1-9][0-9]*%";
      default = "80%";
      description = "CPUQuota nix-daemon gets while a game runs.";
    };
  };

  config = lib.mkIf cfg.enable {
    programs.gamemode.settings.custom = {
      start = "${hook "gamemode-start-hook" "GameMode started" "start"}";
      end = "${hook "gamemode-end-hook" "GameMode ended" "stop"}";
    };

    # Through nix-daemon-cap, which shares the cap with the SteamVR session
    # watcher (modules/vr), so whichever ends first leaves the other's cap.
    systemd.services.${unit} = {
      description = "Cap nix-daemon's CPU while a GameMode game runs";
      # Games that start and exit in quick succession must not trip the
      # start limit and lose the cap.
      startLimitIntervalSec = 0;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${nixDaemonCap} hold gamemode ${lib.escapeShellArg cfg.quota} ${lib.escapeShellArg declaredQuota}";
        # Post, so a start that fails halfway drops its hold too.
        ExecStopPost = "${nixDaemonCap} release gamemode ${lib.escapeShellArg declaredQuota}";
      };
    };

    # Only root applies caps, so only root writes the holders.
    systemd.tmpfiles.settings."10-nix-daemon-cap"."/run/nix-daemon-cap".d = {
      mode = "0755";
      user = "root";
      group = "root";
    };

    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (
          action.id == "org.freedesktop.systemd1.manage-units" &&
          action.lookup("unit") == "${unit}.service" &&
          (action.lookup("verb") == "start" || action.lookup("verb") == "stop") &&
          subject.isInGroup("gamemode")
        ) {
          return polkit.Result.YES;
        }
      });
    '';
  };
}
