{
  lib,
  fetchurl,
  stdenvNoCC,
}:

let
  rev = "787e2bde51f316fdd6727dbe37b765f37c766413";

  model = fetchurl {
    url = "https://huggingface.co/rhasspy/piper-voices/resolve/${rev}/en/en_GB/jenny_dioco/medium/en_GB-jenny_dioco-medium.onnx";
    hash = "sha256-YroYOlBM/NiBbsG1DuhW7TGMzJ3SL9C+3X2DnJXfog4=";
  };

  config = fetchurl {
    url = "https://huggingface.co/rhasspy/piper-voices/resolve/${rev}/en/en_GB/jenny_dioco/medium/en_GB-jenny_dioco-medium.onnx.json";
    hash = "sha256-LSiAQUXjfPayd9F0F3aaLIT25BVyc2eN/klSQMxuAOk=";
  };
in
stdenvNoCC.mkDerivation {
  pname = "piper-voice-jenny-dioco";
  version = "medium";

  dontUnpack = true;

  installPhase = ''
    mkdir -p $out/share/piper-voices
    cp ${model} $out/share/piper-voices/en_GB-jenny_dioco-medium.onnx
    cp ${config} $out/share/piper-voices/en_GB-jenny_dioco-medium.onnx.json
  '';

  meta = with lib; {
    description = "Piper TTS voice model - Jenny DioCo (British English female, medium quality)";
    homepage = "https://huggingface.co/rhasspy/piper-voices";
    license = licenses.free; # Custom attribution license - credit voice as "Jenny (Dioco)"
    platforms = platforms.all;
  };
}
