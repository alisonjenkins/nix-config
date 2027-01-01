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
  version = "0.0.27";

  sources = {
    x86_64-linux = {
      host = "linux-x86_64";
      sha256 = "cf8ed8424b7a6bf28425c3464ba9f4d4c005bd0a3c424a14df612ece0e28878a";
    };
    aarch64-linux = {
      host = "linux-arm64";
      sha256 = "ad4bcbe4fe12e65ca046b0d20f3ee0da6071c7149c9a466cf1626da9133971a8";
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
