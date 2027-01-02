# One garbage collection for the whole host when the Nix store runs low on
# space, instead of Nix's own min-free collection. Nix runs that one in every
# daemon worker separately and makes the client wait for it, so on a busy
# builder each job queues for its own collection (ADR 0086). min-free stays as
# a last resort, far below the level this module collects at.
{ config, lib, pkgs, ... }:
let
  cfg = config.modules.nixStoreSpace;
  gib = 1024 * 1024 * 1024;
  script = pkgs.writeShellApplication {
    name = "nix-store-space";
    runtimeInputs = [ pkgs.coreutils config.nix.package ];
    text = builtins.readFile ./nix-store-space.sh;
  };
in
{
  options.modules.nixStoreSpace = {
    enable = lib.mkEnableOption "one shared garbage collection when the Nix store runs low on space";
    startGiB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 50;
      description = "Collect garbage when less than this is free.";
    };
    targetGiB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 100;
      description = "Stop collecting once this much is free.";
    };
    lastResortGiB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 10;
      description = ''
        Nix's min-free: below this every daemon worker collects for itself and
        its client waits. It only guards against a full disk.
      '';
    };
    retryMinutes = lib.mkOption {
      type = lib.types.ints.positive;
      default = 60;
      description = "Wait this long after a collection that could not free enough, unless space drops further.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.lastResortGiB < cfg.startGiB && cfg.startGiB < cfg.targetGiB;
        message = "modules.nixStoreSpace: needs lastResortGiB < startGiB < targetGiB.";
      }
    ];

    nix.settings = {
      min-free = cfg.lastResortGiB * gib;
      max-free = 2 * cfg.lastResortGiB * gib;
    };

    systemd.services.nix-store-space = {
      description = "Collect Nix store garbage when space is low";
      serviceConfig = {
        Type = "oneshot";
        StateDirectory = "nix-store-space";
        ExecStart = "${lib.getExe script} /nix/store /var/lib/nix-store-space/last ${toString cfg.startGiB} ${toString cfg.targetGiB} ${toString cfg.retryMinutes}";
        # Builds and services go first.
        Nice = 10;
        IOSchedulingClass = "idle";
      };
    };
    systemd.timers.nix-store-space = {
      description = "Check free space in the Nix store";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        OnUnitInactiveSec = "5min";
        AccuracySec = "30s";
      };
    };
  };
}
