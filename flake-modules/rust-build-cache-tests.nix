{ self, ... }: {
  # Run with: nix build .#checks.x86_64-linux.rust-build-cache-bats
  perSystem = { pkgs, lib, ... }:
    let
      src = self.lib.repoSubset [ "home/modules/rust-build-cache" ];
    in
    {
      checks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        rust-build-cache-bats = pkgs.runCommand "rust-build-cache-bats"
          {
            nativeBuildInputs = [
              pkgs.bats
              pkgs.util-linux
              (pkgs.callPackage "${src}/home/modules/rust-build-cache/package.nix" { })
            ];
          } ''
          bats ${src}/home/modules/rust-build-cache/tests
          touch $out
        '';
      };
    };
}
