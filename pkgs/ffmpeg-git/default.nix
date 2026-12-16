{ lib, fetchFromGitHub, base }:

# FFmpeg 9.1 (2026-11-19) is the first release with the fixes for the ffmpeg
# CVEs vulnix reports on 9.0.2 and 8.1.x, but nixpkgs still ships 9.0.2, so
# build the 9.1 release and swap it into each consumer.
# `base` must come from the same nixpkgs set as the consumer: mixing sets
# links glibc symbols (GLIBC_2.43/2.44) the consumer's libc does not have.
base.overrideAttrs (old: rec {
  version = "9.1";
  src = fetchFromGitHub {
    owner = "FFmpeg";
    repo = "FFmpeg";
    rev = "n${version}";
    hash = "sha256-XK9nk9wqoINbMqjTE6dWm4E5b3wmke4vsqeHshgu6UQ=";
  };
  # nixpkgs' patches target the 9.0 tarball and need not apply to 9.1
  patches = [ ];
  # 9.1 dropped these options, so configure rejects nixpkgs' flags for them
  configureFlags = lib.subtractLists [
    "--disable-opengl"
    "--disable-libcelt"
    "--disable-libshaderc"
  ] old.configureFlags;
})
