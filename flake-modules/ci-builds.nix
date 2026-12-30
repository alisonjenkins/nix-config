# Desktop closures as one attrset, for nix-fast-build. Under legacyPackages
# rather than checks, so `nix flake check` does not build the closures and the
# PR check does not touch them.
{ self, lib, ... }:
{
  perSystem = { system, ... }: {
    legacyPackages = lib.optionalAttrs (system == "x86_64-linux") {
      ciBuilds.desktops = lib.genAttrs
        [ "ali-desktop" "ali-framework-laptop" "ali-steam-deck" "ali-work-laptop" ]
        (host: self.nixosConfigurations.${host}.config.system.build.toplevel);
    };
  };
}
