{ config, lib, pkgs, ... }:
let
  cfg = config.modules.strobes;
  strobesq = pkgs.writeScriptBin "strobesq"
    "#!${pkgs.python3}/bin/python3 -I\n${builtins.readFile ./strobesq.py}";
in
{
  options.modules.strobes = {
    enable = lib.mkEnableOption "the read-only strobesq CLI";

  };

  config = lib.mkIf cfg.enable {
    home.packages = [ strobesq ];
  };
}
