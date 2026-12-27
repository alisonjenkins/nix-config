# Prebuilt release: the Blood compiler is self-hosting, so building from source
# needs an earlier blood binary anyway.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  clang,
}:

let
  version = "0.0.25";

  sources = {
    x86_64-linux = {
      host = "linux-x86_64";
      sha256 = "0c5e90877eda2a174500dbe02f37b35b0c5e771a7e60919b3eb42cb517fd7e84";
    };
    aarch64-linux = {
      host = "linux-arm64";
      sha256 = "68a0dd09f4386ee8a39c4120857e015fc94afa1830ca98341bb7a0fb294b2249";
    };
  };

  source =
    sources.${stdenv.hostPlatform.system}
      or (throw "blood-lang: no release for ${stdenv.hostPlatform.system}");
in
stdenv.mkDerivation {
  pname = "blood-lang";
  inherit version;

  src = fetchurl {
    url = "https://github.com/anomalyco/blood/releases/download/v${version}/blood-${version}-${source.host}.tar.gz";
    inherit (source) sha256;
  };

  # The archive has no top-level directory.
  sourceRoot = ".";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;

  # blood finds std-store/ next to its own executable, so the tree stays together.
  # A downloaded toolchain cannot run on NixOS, so switching toolchains is off.
  installPhase = ''
    runHook preInstall

    mkdir -p $out/lib/blood $out/bin
    cp -a blood blood-dev std-store share LICENSE THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt $out/lib/blood/
    for tool in blood blood-dev; do
      makeWrapper $out/lib/blood/$tool $out/bin/$tool \
        --prefix PATH : ${lib.makeBinPath [ clang ]} \
        --set-default BLOOD_TOOLCHAIN local \
        --set-default BLOOD_TOOLCHAIN_AUTO 0
    done

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck

    export HOME=$TMPDIR
    $out/bin/blood new hello
    cd hello
    $out/bin/blood test
    $out/bin/blood run

    runHook postInstallCheck
  '';

  meta = {
    description = "Compiler and toolchain for the Blood programming language";
    homepage = "https://blood-lang.org/";
    license = lib.licenses.mit;
    mainProgram = "blood";
    platforms = builtins.attrNames sources;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
