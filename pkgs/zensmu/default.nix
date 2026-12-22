{
  lib,
  stdenv,
  rustPlatform,
  fetchFromGitHub,
  installShellFiles,
  makeWrapper,
  libGL,
  libxkbcommon,
  wayland,
  libx11,
  libxcursor,
  libxi,
  libxrandr,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "zensmu";
  version = "0.13.15";

  src = fetchFromGitHub {
    owner = "brauliobo";
    repo = "zensmu";
    tag = "v${finalAttrs.version}";
    hash = "sha256-8Id+w8uWUxjUAKI+skx4qxYA1tvgbObJu95ehHHm88Q=";
  };

  cargoHash = "sha256-URFdWg641JeL8KOBcnfDjHX3xHYCLUvYv+g+NUVtc+I=";

  # polkit matches the exact path the GUI hands to pkexec.
  postPatch = ''
    substituteInPlace packaging/polkit/org.zensmu.policy \
      --replace-fail /usr/bin/zensmu $out/bin/zensmu
    substituteInPlace packaging/desktop/zensmu-gui.desktop \
      --replace-fail /usr/bin/zensmu-gui zensmu-gui
    substituteInPlace crates/zensmu-gui/src/elevate/protocol.rs \
      --replace-fail '"/usr/bin/zensmu"' "\"$out/bin/zensmu\""
  '';

  nativeBuildInputs = [ installShellFiles makeWrapper ];

  cargoTestFlags = [ "--workspace" "--no-fail-fast" ];
  # The sandbox root is owned by nobody, which the first two reject as
  # untrusted, and it has no /bin/bash for the third.
  checkFlags = map (test: "--skip=driver::tests::${test}") [
    "driver_staging_directory_is_private"
    "temporary_parent_requires_trusted_ancestors_and_fallback"
    "thin_packaging_hooks_are_consistent_valid_shell_and_delegate_to_zensmu"
  ];

  # The systemd units and resume hook are left out: they re-apply tuning with
  # --allow-extreme and no one watching.
  postInstall = ''
    install -Dm644 packaging/polkit/org.zensmu.policy -t $out/share/polkit-1/actions
    install -Dm644 packaging/desktop/zensmu-gui.desktop -t $out/share/applications
    install -Dm644 packaging/desktop/zensmu.svg -t $out/share/icons/hicolor/scalable/apps
  '' + lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
    installShellCompletion --cmd zensmu \
      --bash <($out/bin/zensmu completions bash) \
      --zsh <($out/bin/zensmu completions zsh) \
      --fish <($out/bin/zensmu completions fish)
    $out/bin/zensmu manpage > zensmu.1
    installManPage zensmu.1
  '';

  # winit and glutin open these at run time, so the linker never records them.
  postFixup = ''
    wrapProgram $out/bin/zensmu-gui \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [
        libGL
        libxkbcommon
        wayland
        libx11
        libxcursor
        libxi
        libxrandr
      ]}
  '';

  meta = {
    description = "AMD Ryzen SMU telemetry, Curve Optimizer and PBO control";
    homepage = "https://github.com/brauliobo/zensmu";
    license = lib.licenses.mit;
    mainProgram = "zensmu";
    platforms = [ "x86_64-linux" ];
  };
})
