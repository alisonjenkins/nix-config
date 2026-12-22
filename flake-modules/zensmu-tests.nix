{ self, lib, ... }:
let
  host = self.nixosConfigurations.ali-desktop;

  # The host as it is, with only modules.zensmu.enable forced.
  configWith = enable: (host.extendModules {
    modules = [ { modules.zensmu.enable = lib.mkForce enable; } ];
  }).config;

  on = configWith true;
  off = configWith false;

  drivers = cfg: lib.filter (p: lib.hasPrefix "zensmu-driver" (p.pname or "")) cfg.boot.extraModulePackages;
  apps = cfg: lib.filter (p: (p.pname or "") == "zensmu") cfg.environment.systemPackages;
  # Anything here would run ZenSMU without a person starting it.
  startedBySystemd = cfg: lib.filter (lib.hasInfix "zensmu")
    (lib.attrNames cfg.systemd.units ++ lib.attrNames cfg.systemd.user.units);
in
{
  # Run with: nix build .#checks.x86_64-linux.zensmu
  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      # Holds the driver built for ali-desktop's own kernel. No CI job runs this:
      # it evaluates a whole host, which the PR check avoids. Run it by hand
      # after a kernel or ZenSMU bump.
      checks.zensmu =
        assert lib.assertMsg (drivers off == [ ] && apps off == [ ])
          "modules.zensmu installs something while it is disabled";
        assert lib.assertMsg (lib.length (drivers on) == 1 && lib.length (apps on) == 1)
          "modules.zensmu must install one driver and one app when enabled";
        assert lib.assertMsg (startedBySystemd on == [ ])
          "modules.zensmu must not start ZenSMU by itself";
        pkgs.linkFarmFromDrvs "zensmu-check" (drivers on ++ apps on);
    };
}
