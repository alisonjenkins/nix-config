{ self, ... }: {
  # Hermetic bats tests for home-storage-server-1's disk-apm script.
  # Run with: nix build .#checks.<system>.disk-apm-bats
  perSystem = { pkgs, ... }:
    let
      src = self.lib.repoSubset [ "flake-modules/hosts/home-storage-server-1" ];
      hostDir = "${src}/flake-modules/hosts/home-storage-server-1";
    in
    {
      checks.disk-apm-bats = pkgs.runCommand "disk-apm-bats"
        {
          nativeBuildInputs = [ pkgs.bats pkgs.shellcheck ];
          DISK_APM = "${hostDir}/disk-apm.sh";
        } ''
        shellcheck "$DISK_APM"
        bats ${hostDir}/tests/disk-apm.bats
        touch $out
      '';
    };
}
