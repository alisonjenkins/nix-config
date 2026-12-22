{ config, lib, pkgs, ... }:
let
  cfg = config.modules.zensmu;
in
{
  options.modules.zensmu.enable = lib.mkEnableOption ''
    ZenSMU and its kernel driver, for reading and tuning AMD Ryzen CPUs.

    The driver loads at boot and any local user can read its sensors. Changing
    a setting needs root. Nothing is applied at boot or on resume
  '';

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !config.hardware.cpu.amd.ryzen-smu.enable;
        message = "modules.zensmu and hardware.cpu.amd.ryzen-smu both install a module called ryzen_smu; enable only one";
      }
    ];

    # udev loads it by PCI ID, so it needs no boot.kernelModules entry.
    boot.extraModulePackages = [
      (config.boot.kernelPackages.callPackage ../../pkgs/zensmu/driver.nix { inherit (pkgs) zensmu; })
    ];

    environment.systemPackages = [ pkgs.zensmu ];
  };
}
