{ self, ... }: {
  # Run with: nix build .#checks.<system>.darwin-codesign-bats
  perSystem = { pkgs, ... }:
    let
      src = self.lib.repoSubset [ "scripts/darwin-codesign" ];
    in
    {
      checks.darwin-codesign-bats = pkgs.runCommand "darwin-codesign-bats"
        {
          nativeBuildInputs = [ pkgs.bats pkgs.coreutils pkgs.gnugrep ];
        } ''
        bats ${src}/scripts/darwin-codesign/tests
        touch $out
      '';
    };
}
