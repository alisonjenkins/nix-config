{
  lib,
  rustPlatform,
  fetchFromGitHub,
  fetchurl,
  onnxruntime,
  ladspa-sdk,
}:

let
  # ONNX models and native-engine weights, pinned to the sums in HushMic
  # v1.0.0's scripts/setup-assets.sh. The plugin finds the weights and the
  # light fallback model next to the main model, so all four share a folder.
  hf = "https://huggingface.co/Ceva-IP/DPDFNet/resolve/main/onnx";
  ceva = "https://raw.githubusercontent.com/ceva-ip/DPDFNet/6a5dbd3ea5dbea88c30a2be8e7c689b5eb26b533/native_inference/artifacts/v1";
  mirror = "https://github.com/Fovty/HushMic/releases/download/v1.0.0";
  assets = {
    "dpdfnet8_48khz_hr.onnx" = fetchurl {
      url = "${hf}/dpdfnet8_48khz_hr.onnx?download=true";
      hash = "sha256-ezr7smCgj+mvPRbjvamSlxvh5+lR0d7nwtI19cQ/VjE=";
    };
    "dpdfnet2_48khz_hr.onnx" = fetchurl {
      url = "${hf}/dpdfnet2_48khz_hr.onnx?download=true";
      hash = "sha256-fwV1pc7Auk/9j4vWV+BtAH5MzdlV12+quSK50ykdwUs=";
    };
    "dpdfnet8_48khz_hr.weights.f32" = fetchurl {
      urls = [
        "${ceva}/dpdfnet8_48khz_hr/weights.f32"
        "${mirror}/dpdfnet8_48khz_hr.weights.f32"
      ];
      hash = "sha256-Wlu2eoYZCQxU3CeTU2/oE/44EjsjbURfNDOq/jB1Up0=";
    };
    "dpdfnet2_48khz_hr.weights.f32" = fetchurl {
      urls = [
        "${ceva}/dpdfnet2_48khz_hr/weights.f32"
        "${mirror}/dpdfnet2_48khz_hr.weights.f32"
      ];
      hash = "sha256-y3JIuPzL/3sy8lTsLtAGHmBFFLLM2Y2ZfNCBqHZCTns=";
    };
  };
  modelDir = "${placeholder "out"}/share/hushmic/models";
in
rustPlatform.buildRustPackage rec {
  pname = "dpdfnet-ladspa";
  version = "1.0.0";

  src = fetchFromGitHub {
    owner = "Fovty";
    repo = "HushMic";
    tag = "v${version}";
    hash = "sha256-5XbqvGlUUbIWLXM4iaO6ZOh07KTLumtQeeZnopZvFTs=";
  };

  cargoHash = "sha256-kUPWjyfhGbtwrC86mpy2C7MToDrRAm7L5oYzzVCmQQc=";

  cargoBuildFlags = [ "-p" "dpdfnet-ladspa" ];
  # Unit tests only: the harness=false suites re-exec through /proc/self/exe,
  # which the build sandbox does not allow.
  cargoTestFlags = [ "-p" "dpdfnet-ladspa" "--lib" ];
  # Asserts the test thread starts SCHED_OTHER; nix-daemon builds may run
  # under SCHED_IDLE (daemonCPUSchedPolicy), which the thread inherits.
  checkFlags = [ "--skip=rt::tests::timeshare_data_loop_in_this_process_never_requests_a_policy_change" ];

  # Baked into the plugin with env!(), so EasyEffects needs no wrapper vars.
  HUSHMIC_BUILD_MODEL = "${modelDir}/dpdfnet8_48khz_hr.onnx";
  HUSHMIC_BUILD_DYLIB = "${onnxruntime}/lib/libonnxruntime.so";

  postInstall = ''
    install -Dm755 "$out/lib/libdpdfnet_ladspa.so" "$out/lib/ladspa/libdpdfnet_ladspa.so"
    rm "$out/lib/libdpdfnet_ladspa.so"
    ${lib.concatStrings (
      lib.mapAttrsToList (name: src: ''
        install -Dm644 ${src} "${modelDir}/${name}"
      '') assets
    )}
  '';

  # EasyEffects 8.3 loads label dpdfnet_mono from libdpdfnet_ladspa.so; a
  # rename upstream would build fine and only show "not installed" in the UI.
  doInstallCheck = true;
  nativeInstallCheckInputs = [ ladspa-sdk ];
  installCheckPhase = ''
    runHook preInstallCheck
    analyseplugin "$out/lib/ladspa/libdpdfnet_ladspa.so" dpdfnet_mono
    runHook postInstallCheck
  '';

  meta = {
    description = "DPDFNet real-time noise suppression as a LADSPA plugin (EasyEffects' DPDFNet backend)";
    homepage = "https://github.com/Fovty/HushMic";
    license = with lib.licenses; [ mit asl20 ];
    platforms = [ "x86_64-linux" ];
  };
}
