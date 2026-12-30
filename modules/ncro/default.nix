{ inputs }:
{ config, lib, pkgs, ... }:
let
  cfg = config.modules.ncro;
  common = import ./common.nix { inherit lib cfg; };
  caches = import ../../lib/binary-caches.nix { inherit lib; };
in
{
  options.modules.ncro = common.options (caches.linux {
    cachyosKernel = config.modules.base.enableCachyOSKernel or false;
  });

  config = lib.mkIf cfg.enable {
    # CI runner pods see the host's system profile and look for ncro there.
    environment.systemPackages = [ config.services.ncro.package ];

    services.ncro = {
      enable = true;
      package = import ./package.nix { inherit inputs pkgs; };
      inherit (common) settings;
      # The host already trusts these keys.
      addUpstreamPublicKeys = false;
    };
    nix.settings.substituters = common.substituters;

    # Upstream only restarts on failure and gives up after repeated starts.
    systemd.services.ncro = {
      serviceConfig.Restart = lib.mkForce "always";
      unitConfig.StartLimitIntervalSec = 0;
    };
  };
}
