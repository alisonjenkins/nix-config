{
  lib,
  rustPlatform,
  clippy,
  rustfmt,
  makeWrapper,
  libGL,
  libxkbcommon,
  wayland,
  libx11,
  libxcursor,
  libxi,
  libxrandr,
}:

# Builds the aquaero-ctl CLI, the aquaero-tui terminal interface and the
# aquaero-gui window from the scripts/aquaero-ctl workspace, and tests them
# with the aquaero lib they use. The `fake` features stay off, so no installed
# binary has a --fake flag. No hook or CI step in this repository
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
    "-p"
    "aquaero-gui"
  ];
  cargoTestFlags = [
    "-p"
    "aquaero"
    "-p"
    "aquaero-ctl"
    "-p"
    "aquaero-tui"
    "-p"
    "aquaero-gui"
  ];

  doCheck = true;
  nativeCheckInputs = [
    clippy
    rustfmt
  ];
  preCheck = ''
    cargo fmt --check -p aquaero -p aquaero-ctl -p aquaero-tui -p aquaero-gui
    cargo clippy -p aquaero -p aquaero-ctl -p aquaero-tui -p aquaero-gui --all-targets -- -D warnings
  '';

  # winit and glutin dlopen the windowing and GL libraries at run time, so
  # nothing links them and the window would not open without this path.
  nativeBuildInputs = [ makeWrapper ];
  postFixup = ''
    wrapProgram $out/bin/aquaero-gui --prefix LD_LIBRARY_PATH : ${
      lib.makeLibraryPath [
        libGL
        libxkbcommon
        wayland
        libx11
        libxcursor
        libxi
        libxrandr
      ]
    }
  '';

  meta = {
    description = "Read and set the stored configuration of an Aquacomputer aquaero fan controller, from the command line, a terminal interface or a window";
    license = lib.licenses.mit;
    mainProgram = "aquaero-ctl";
    platforms = lib.platforms.linux;
    maintainers = [ ];
  };
}
