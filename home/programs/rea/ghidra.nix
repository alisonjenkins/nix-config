pkgs: let
  # Ghidra stays on nixpkgs_rea_pin (see flake.nix): its native decompiler
  # segfaults against newer glibc. The JDK is the host's, so the Java side
  # gets current security fixes; the pin's openjdk carried brotli 1.2.0.
  jdk = pkgs.jdk21;
  ghidra = pkgs.rea-toolchain.ghidra-bin.override { openjdk21 = jdk; };
in {
  # REA accepts Ghidra 12.1.x and a full JDK 21+. Shared with the rea-ghidra
  # check in flake-modules/packages.nix so the test exercises what ships.
  installDir = "${ghidra}/lib/ghidra";
  javaHome = "${jdk}/lib/openjdk";
}
