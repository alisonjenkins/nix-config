{ config, lib, pkgs, ... }:
let
  cfg = config.modules.strobes;
  strobesq = pkgs.writeScriptBin "strobesq"
    "#!${pkgs.python3}/bin/python3 -I\n${builtins.readFile ./strobesq.py}";
in
{
  options.modules.strobes = {
    enable = lib.mkEnableOption "the read-only strobesq CLI and the strobes Claude Code skill";

    skills = lib.mkOption {
      type = lib.types.path;
      readOnly = true;
      default = pkgs.linkFarm "strobes-skills" [
        { name = "strobes"; path = ./skills/strobes; }
      ];
      description = "Directory of skill directories, merged into Claude Code's skills by programs/claude-code.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ strobesq ];
  };
}
