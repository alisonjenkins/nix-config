{ config, lib, pkgs, ... } @ args:
let
  cfg = config.modules.overseer;
  inputs = args.inputs or (throw "inputs not passed to home-manager module overseer");
in
{
  options.modules.overseer = {
    enable = lib.mkEnableOption "overseer agentic task orchestrator CLI";
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      # nixpkgs 26.11 links aws-lc-sys and rusqlite against system libraries; overseer does not list them yet.
      (inputs.overseer.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
        nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ pkgs.pkg-config ];
        buildInputs = (old.buildInputs or [ ]) ++ [ pkgs.aws-lc pkgs.sqlite ];
      }))
    ];
  };
}
