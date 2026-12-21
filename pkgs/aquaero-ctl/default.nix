{
  lib,
  rustPlatform,
  clippy,
  rustfmt,
}:

# Builds the aquaero-ctl CLI and the aquaero-tui terminal interface from the
# scripts/aquaero-ctl workspace, and tests them with the aquaero lib they use.
# The packages are named so that a later workspace member, such as a GUI, is
# not built or linted here. The TUI's `fake` feature stays off, so the
# installed binary has no --fake flag. No hook or CI step in this repository
# runs `cargo fmt` or clippy, so the check phase does, and a lint or format
# failure fails the build.
rustPlatform.buildRustPackage {
  pname = "aquaero-ctl";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ../../scripts/aquaero-ctl;
    fileset = lib.fileset.difference ../../scripts/aquaero-ctl (
      lib.fileset.unions [
        (lib.fileset.maybeMissing ../../scripts/aquaero-ctl/target)
        ../../scripts/aquaero-ctl/flake.nix
        ../../scripts/aquaero-ctl/flake.lock
        ../../scripts/aquaero-ctl/.gitignore
      ]
    );
  };
  cargoLock.lockFile = ../../scripts/aquaero-ctl/Cargo.lock;

  cargoBuildFlags = [
    "-p"
    "aquaero-ctl"
    "-p"
    "aquaero-tui"
  ];
  cargoTestFlags = [
    "-p"
    "aquaero"
    "-p"
    "aquaero-ctl"
    "-p"
    "aquaero-tui"
  ];

  doCheck = true;
  nativeCheckInputs = [
    clippy
    rustfmt
  ];
  preCheck = ''
    cargo fmt --check -p aquaero -p aquaero-ctl -p aquaero-tui
    cargo clippy -p aquaero -p aquaero-ctl -p aquaero-tui --all-targets -- -D warnings
  '';

  meta = {
    description = "Read and set the stored configuration of an Aquacomputer aquaero fan controller, from the command line or a terminal interface";
    license = lib.licenses.mit;
    mainProgram = "aquaero-ctl";
    platforms = lib.platforms.linux;
    maintainers = [ ];
  };
}
