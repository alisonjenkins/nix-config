{ self, ... }: {
  # Run with: nix build .#checks.<system>.claude-scratch-bats
  perSystem = { pkgs, ... }: {
    checks.claude-scratch-bats = pkgs.runCommand "claude-scratch-bats"
      {
        nativeBuildInputs = [
          pkgs.bats
          (pkgs.callPackage (self + "/modules/claude-scratch/package.nix") { })
        ];
      } ''
      bats ${self + "/modules/claude-scratch/tests"}
      touch $out
    '';
  };
}
