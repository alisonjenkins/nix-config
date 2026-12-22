{ self, ... }: {
  # Hermetic bats tests for scripts/hetzner-volume-verify (verify.sh, retain-pv.sh,
  # destroy-old-volume.sh, check-no-call.sh, migrate-files.sh, table-checksums.sql). kubectl, lsblk, cryptsetup,
  # curl and hcloud are fakes in tests/bin; sql.bats starts a throwaway Postgres.
  # Run with: nix build .#checks.<system>.hetzner-volume-verify-bats
  perSystem = { pkgs, ... }:
    let
      src = self.lib.repoSubset [ "scripts/hetzner-volume-verify" ];
    in
    {
      checks.hetzner-volume-verify-bats = pkgs.runCommand "hetzner-volume-verify-bats"
        {
          nativeBuildInputs = [
            pkgs.bats
            pkgs.coreutils
            pkgs.diffutils
            pkgs.findutils
            pkgs.gawk
            pkgs.gettext
            pkgs.gnugrep
            pkgs.gnused
            pkgs.jq
            pkgs.postgresql
            (pkgs.python3.withPackages (ps: [ ps.lz4 ]))
          ];
        } ''
        # The sandbox has no /usr/bin/env, so rewrite the scripts' shebangs on a writable copy.
        cp -r ${src}/scripts/hetzner-volume-verify work
        chmod -R u+w work
        patchShebangs work
        bats work/tests
        touch $out
      '';
    };
}
