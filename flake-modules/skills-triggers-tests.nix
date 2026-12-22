{ self, ... }: {
  # Vocabulary gate for skill descriptions: every phrase in a skill's
  # triggers.json must share a word with its description. Model-free.
  # Run with: nix build .#checks.<system>.skills-triggers
  perSystem = { pkgs, ... }:
    let
      src = self.lib.repoSubset [ "home/skills" ];
    in
    {
      checks.skills-triggers = pkgs.runCommand "skills-triggers"
        {
          nativeBuildInputs = [ pkgs.bats pkgs.jq pkgs.yq-go ];
        } ''
        bash ${src}/home/skills/skill-authoring/scripts/check-triggers.sh ${src}/home/skills
        bats ${src}/home/skills/skill-authoring/scripts/tests/check-triggers.bats
        bats ${src}/home/skills/skill-authoring/scripts/tests/eval-triggers.bats
        touch $out
      '';
    };
}
