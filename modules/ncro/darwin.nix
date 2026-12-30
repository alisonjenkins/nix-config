{ inputs }:
{ config, lib, pkgs, ... }:
let
  cfg = config.modules.ncro;
  common = import ./common.nix { inherit lib cfg; };
in
{
  options.modules.ncro = common.options (import ../../lib/binary-caches.nix { inherit lib; }).darwin;

  config = lib.mkIf cfg.enable {
    services.ncro = {
      enable = true;
      # The upstream darwin module does not default to its own flake's package.
      package = inputs.ncro.packages.${pkgs.stdenv.hostPlatform.system}.ncro;
      # launchd appends to one log file that nothing rotates.
      settings = common.settings // {
        logging = common.settings.logging // { level = "warn"; };
      };
      addUpstreamPublicKeys = false;
    };
    nix.settings.substituters = common.substituters;
  };
}
