{ self, ... }: {
  # bats suite for the nix skill's detect-inputs.sh.
  # Model-free and network-free. Run with:
  #   nix build .#checks.<system>.skills-nix
  perSystem = { pkgs, ... }:
    let
      src = self.lib.repoSubset [ "home/skills/nix/scripts" ];
    in
    {
      checks.skills-nix = pkgs.runCommand "skills-nix"
        {
          nativeBuildInputs = [ pkgs.bats pkgs.jq pkgs.gnugrep pkgs.coreutils ];
        } ''
        bats ${src}/home/skills/nix/scripts/tests
        touch $out
      '';
    };
}
