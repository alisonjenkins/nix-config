{ self, ... }: {
  # Hermetic bats tests for the `git` skill's scripts (merge-onto-default.sh,
  # poll-pr-review.sh, pr-status.sh, rebase-onto-default.sh, watch-pr.sh, etc).
  # Run with: nix build .#checks.<system>.git-skill-bats
  perSystem = { pkgs, self', ... }:
    {
      checks.git-skill-bats = pkgs.runCommand "git-skill-bats"
        {
          nativeBuildInputs = [
            pkgs.bats
            pkgs.git
            pkgs.jq
            pkgs.openssh
            pkgs.coreutils
            pkgs.gnused
            pkgs.gawk
            pkgs.findutils
            # flock, for merge-train.sh's run lock.
            pkgs.util-linux
          ];
        } ''
        bats ${self + "/home/skills/git/scripts"}/tests
        touch $out
      '';

      # The same merge-train cases against the Rust binary, the parity oracle
      # for the rewrite (pkgs/merge-train).
      checks.merge-train-rust-bats = pkgs.runCommand "merge-train-rust-bats"
        {
          nativeBuildInputs = [
            pkgs.bats
            pkgs.git
            pkgs.jq
            pkgs.openssh
            pkgs.coreutils
            pkgs.gnused
            pkgs.gawk
            pkgs.findutils
            pkgs.util-linux
          ];
          MERGE_TRAIN_BIN = "${self'.packages.merge-train}/bin/merge-train";
        } ''
        bats ${self + "/home/skills/git/scripts"}/tests/merge-train.bats
        touch $out
      '';
    };
}
