{ config, lib, pkgs, username, ... }:
let
  cfg = config.modules.claudeScratch;
  clean = pkgs.callPackage ./package.nix { };
in
{
  options.modules.claudeScratch = {
    enable = lib.mkEnableOption "keeping Claude Code's scratch files in a folder on disk";

    directory = lib.mkOption {
      type = lib.types.path;
      example = "/persistence/claude-tmp";
      description = ''
        Folder on a disk-backed filesystem. Claude Code adds `claude-<uid>`
        below it. Keep the path short: Unix sockets can be created there.
      '';
    };

    keepDays = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3;
      description = ''
        At boot, remove session folders in which nothing changed for this many
        days. Nothing is removed between boots, when sessions can be live.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.tmpfiles.rules = [ "d ${cfg.directory} 0700 ${username} users -" ];

    home-manager.users.${username}.programs.claude-code.settings.env.CLAUDE_CODE_TMPDIR = cfg.directory;

    systemd.services.claude-scratch-clean = {
      description = "Remove old Claude Code scratch folders";
      wantedBy = [ "multi-user.target" ];
      after = [ "systemd-tmpfiles-setup.service" ];
      # Logins wait for this, so no session starts while it runs.
      before = [ "systemd-user-sessions.service" ];
      unitConfig.RequiresMountsFor = [ cfg.directory ];
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = username;
        ExecStart = "${lib.getExe clean} ${cfg.directory} ${toString cfg.keepDays}";
        TimeoutStartSec = "2min";
      };
    };
  };
}
