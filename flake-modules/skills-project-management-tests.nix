{ self, ... }: {
  # bats suite and alias lint for the project-management skill's pm script.
  # Model-free and network-free (gh is faked). Run with:
  #   nix build .#checks.<system>.skills-project-management
  perSystem = { pkgs, ... }:
    let
      src = self.lib.repoSubset [ "home/skills/project-management/scripts" ];
    in
    {
      checks.skills-project-management = pkgs.runCommand "skills-project-management"
        {
          nativeBuildInputs = [ pkgs.bats pkgs.jq pkgs.gawk pkgs.coreutils pkgs.git ];
        } ''
        bash ${src}/home/skills/project-management/scripts/lint-aliases.sh \
          ${src}/home/skills/project-management/scripts/backends
        bats ${src}/home/skills/project-management/scripts/tests
        touch $out
      '';
    };
}
