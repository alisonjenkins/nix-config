{
  lib,
  rustPlatform,
  pkg-config,
  libjpeg_turbo,
  clippy,
  rustfmt,
}:

rustPlatform.buildRustPackage {
  pname = "camera-fanout";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [ ./Cargo.toml ./Cargo.lock ./src ./tests ./benches ];
  };
  cargoLock.lockFile = ./Cargo.lock;

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ libjpeg_turbo ];

  # Frame pointers keep perf and flamegraph stacks usable on the release build.
  env.RUSTFLAGS = "-C force-frame-pointers=yes";

  # Unit and recovery tests are hermetic (fake devices only), so the build runs them.
  doCheck = true;
  nativeCheckInputs = [ clippy rustfmt ];
  preCheck = ''
    cargo fmt --check
    cargo clippy --all-targets --offline -- -D warnings
  '';

  meta = {
    description = "Decode the webcam's MJPG once and fan it out to v4l2loopback devices";
    license = lib.licenses.mit;
    mainProgram = "camera-fanout";
    platforms = lib.platforms.linux;
  };
}
