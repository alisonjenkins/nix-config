{ self, ... }: {
  # Hermetic bats tests for the `git` skill's scripts (merge-onto-default.sh,
  # poll-pr-review.sh, pr-status.sh, rebase-onto-default.sh, watch-pr.sh, etc).
  # Run with: nix build .#checks.<system>.git-skill-bats
  perSystem = { pkgs, self', ... }:
    let
      src = self.lib.repoSubset [ "home/skills/git/scripts" ];
      paritySrc = self.lib.repoSubset [ "home/skills/git/scripts" "pkgs/merge-train/tests" ];
    in
    {
      checks.git-skill-bats = pkgs.runCommand "git-skill-bats"
        {
          nativeBuildInputs = [
            pkgs.bats
            pkgs.parallel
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
        export HOME="$TMPDIR" # for GNU parallel, behind bats --jobs
        # One after another the cases took most of the PR check's 4.5 minutes.
        bats --jobs "$NIX_BUILD_CORES" ${src}/home/skills/git/scripts/tests
        touch $out
      '';

      # The same merge-train cases against the Rust binary, the parity oracle
      # for the rewrite (pkgs/merge-train). The cases run merge-train.sh from
      # the scripts directory, so a copy of it holds the binary under that
      # name; the test file itself knows nothing of this, which keeps its
      # recorded mutation baseline valid. Case 54 is about bash's ERR trap; the
      # binary names a failed command in its error instead. The cases put a
      # fake gh first in PATH, and the package's wrapper would put the real one
      # ahead of it, so they run the binary inside the wrapper.
      checks.merge-train-rust-bats = pkgs.runCommand "merge-train-rust-bats"
        {
          nativeBuildInputs = [
            pkgs.bats
            pkgs.parallel
            pkgs.git
            pkgs.jq
            pkgs.openssh
            pkgs.coreutils
            pkgs.gnused
            pkgs.gawk
            pkgs.findutils
            pkgs.util-linux
          ];
        } ''
        export HOME="$TMPDIR" # for GNU parallel, behind bats --jobs
        bash ${paritySrc}/pkgs/merge-train/tests/parity.sh \
          ${self'.packages.merge-train}/bin/.merge-train-wrapped ${paritySrc}/home/skills/git/scripts \
          --jobs "$NIX_BUILD_CORES"
        touch $out
      '';
    };
}
