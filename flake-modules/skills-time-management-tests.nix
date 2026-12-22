{ self, ... }: {
  # bats suite and alias lint for the time-management skill's tm script.
  # Model-free and network-free. Run with:
  #   nix build .#checks.<system>.skills-time-management
  perSystem = { pkgs, ... }:
    let
      src = self.lib.repoSubset [ "home/skills/time-management/scripts" ];
    in
    {
      checks.skills-time-management = pkgs.runCommand "skills-time-management"
        {
          nativeBuildInputs = [ pkgs.bats pkgs.gawk pkgs.coreutils ];
          # Named-zone tests read the tz database through date.
          TZDIR = "${pkgs.tzdata}/share/zoneinfo";
        } ''
        bash ${src}/home/skills/time-management/scripts/lint-aliases.sh \
          ${src}/home/skills/time-management/scripts/backends
        bats ${src}/home/skills/time-management/scripts/tests
        touch $out
      '';
    };
}
