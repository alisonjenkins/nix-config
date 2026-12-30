{ self, ... }: {
  # Bats test for the per-boot file sync in the magic-vr-pack server
  # entrypoint. Run with:
  #   nix build .#checks.<system>.minecraft-magic-vr-pack-files-bats
  perSystem = { pkgs, lib, system, ... }:
    lib.optionalAttrs (system == "x86_64-linux" || system == "aarch64-linux") {
      checks.minecraft-magic-vr-pack-files-bats = pkgs.runCommand "minecraft-magic-vr-pack-files-bats"
        {
          nativeBuildInputs = [ pkgs.bats ];
          PACK_FILES_LIB = self + "/pkgs/magic-vr-pack-server/pack-files.sh";
          ENTRYPOINT = self + "/pkgs/magic-vr-pack-server/entrypoint.sh";
          SERVER = self.packages.${system}.magic-vr-pack-server;
        } ''
        bats ${self + "/pkgs/magic-vr-pack-server/tests"}
        touch $out
      '';
    };
}
