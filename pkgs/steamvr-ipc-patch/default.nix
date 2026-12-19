{
  lib,
  stdenv,
  python3,
  makeWrapper,
}:
# Patches SteamVR 2.19.7's vrclient.so and vrcompositor so a game quit cannot trip the
# "robust_list is corrupt" abort (ValveSoftware/SteamVR-for-Linux#1106).
# Nothing runs it automatically: it is a manual, reversible tool.
# docs/adr/0077-patch-steamvr-vrclient-robust-list-in-place.md has the why.
stdenv.mkDerivation {
  pname = "steamvr-ipc-patch";
  version = "27305959";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./steamvr_ipc_patch.py
      ./test_steamvr_ipc_patch.py
      ./patches.json
      ./harness/harness.c
    ];
  };

  nativeBuildInputs = [ makeWrapper ];
  nativeCheckInputs = [ python3 python3.pkgs.flake8 ];
  doCheck = true;

  buildPhase = ''
    runHook preBuild
    $CC -O1 -Wall -Wextra -Werror -o steamvr-ipc-patch-harness harness/harness.c -ldl
    runHook postBuild
  '';

  checkPhase = ''
    runHook preCheck
    flake8 --show-source --ignore=E501 steamvr_ipc_patch.py test_steamvr_ipc_patch.py
    python3 -m unittest -v test_steamvr_ipc_patch
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 steamvr_ipc_patch.py patches.json -t $out/share/steamvr-ipc-patch
    makeWrapper ${python3.interpreter} $out/bin/steamvr-ipc-patch \
      --add-flags "-I $out/share/steamvr-ipc-patch/steamvr_ipc_patch.py"
    install -Dm755 steamvr-ipc-patch-harness -t $out/bin
    runHook postInstall
  '';

  meta = {
    description = "Reversible patch for SteamVR's robust-list abort on game quit";
    platforms = [ "x86_64-linux" ];
    mainProgram = "steamvr-ipc-patch";
  };
}
