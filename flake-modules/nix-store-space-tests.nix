{ self, ... }: {
  # Hermetic bats tests for modules/nix-store-space (fake df and nix-store).
  # Run with: nix build .#checks.<system>.nix-store-space-bats
  perSystem = { pkgs, ... }:
    let
      src = self.lib.repoSubset [ "modules/nix-store-space" ];
    in
    {
      checks.nix-store-space-bats = pkgs.runCommand "nix-store-space-bats"
        { nativeBuildInputs = [ pkgs.bats pkgs.coreutils ]; } ''
        bats ${src}/modules/nix-store-space/tests
        touch $out
      '';
    };
}
