{ self, ... }: {
  # Hermetic bats tests for the worktree-tidy timer's script
  # (home/modules/worktree-tidy), run with the real worktree-tidy.
  # Run with: nix build .#checks.x86_64-linux.worktree-tidy-timer-bats
  perSystem = { pkgs, lib, self', ... }:
    let
      src = self.lib.repoSubset [ "home/modules/worktree-tidy" ];
    in
    {
      checks = lib.optionalAttrs (self'.packages ? worktree-tidy) {
        worktree-tidy-timer-bats = pkgs.runCommand "worktree-tidy-timer-bats"
          {
            nativeBuildInputs = [
              pkgs.bats
              pkgs.git
              self'.packages.worktree-tidy
            ];
          } ''
          bats ${src}/home/modules/worktree-tidy/tests
          touch $out
        '';
      };
    };
}
