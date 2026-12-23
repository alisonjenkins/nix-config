{ self, ... }: {
  # Hermetic bats tests for scripts/try-pr/try-pr.sh. gh, nix, sudo, hostname,
  # nproc, nice and ionice are fakes written by the tests; git is real, with a
  # local bare repo standing in for GitHub.
  # Run with: nix build .#checks.<system>.try-pr-bats
  perSystem = { pkgs, ... }:
    let
      src = self.lib.repoSubset [ "scripts/try-pr" ];
    in
    {
      checks.try-pr-bats = pkgs.runCommand "try-pr-bats"
        {
          nativeBuildInputs = [
            pkgs.bats
            pkgs.coreutils
            pkgs.git
            pkgs.gnugrep
            pkgs.gnused
            pkgs.jq
          ];
        } ''
        # The sandbox has no /usr/bin/env, so rewrite the shebangs on a writable copy.
        cp -r ${src}/scripts/try-pr work
        chmod -R u+w work
        patchShebangs work
        export HOME="$TMPDIR"
        bats work/tests
        touch $out
      '';
    };
}
