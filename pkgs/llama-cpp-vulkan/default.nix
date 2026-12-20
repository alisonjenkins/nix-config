{
  fetchurl,
  llama-cpp,
  runCommand,
}:

# nixpkgs master's llama.cpp with Vulkan. Since 1.2.0 upstream builds its own
# Shaderc and downloads the sources with CMake FetchContent, which the sandbox
# blocks ("Could not resolve hostname"). nixpkgs has not adapted its recipe, so
# the same four tarballs, pinned in upstream's
# ggml/src/ggml-vulkan/cmake/shaderc/sources.json, are fetched here and handed
# over through GGML_VULKAN_SHADERC_SOURCE_DIR. Drop this once nixpkgs' recipe
# does that itself and use `llama-cpp.override { vulkanSupport = true; }`.
let
  shadercSources = {
    shaderc = fetchurl {
      url = "https://codeload.github.com/google/shaderc/tar.gz/b64fd42c4a2a9d501c47aca5d3571f7673a5e9cc";
      sha256 = "b0f73c2f50df5f24e78fae6d04f1e95131c65ea3ea13fd8998a317a5d632a51f";
    };
    glslang = fetchurl {
      url = "https://codeload.github.com/KhronosGroup/glslang/tar.gz/e1b562a8bed273a02f30b59b66a5d499793cede5";
      sha256 = "907174a24713c6202c146f164bf81783f1fbc79c8cb821a30f18f159eb980312";
    };
    spirv-tools = fetchurl {
      url = "https://codeload.github.com/KhronosGroup/SPIRV-Tools/tar.gz/ef96ed763b43b59b33b31b362f09a02b729fa1c9";
      sha256 = "82c62146083fd558735a3171cf97cfc47903ca7d368482e87f94bd44883c0f00";
    };
    spirv-headers = fetchurl {
      url = "https://codeload.github.com/KhronosGroup/SPIRV-Headers/tar.gz/04fd3caa1e8267e4d95c806cad901181728e1006";
      sha256 = "392f4801409aad9c4f1b77745f179952fd6264e4c8bd0fc1bc45dfa6807bf6d0";
    };
  };

  # The layout utils/git-sync-deps would produce: the dependencies live under
  # the Shaderc checkout's third_party/.
  shadercTree = runCommand "shaderc-with-third-party" { } ''
    mkdir -p $out/third_party/glslang $out/third_party/spirv-tools $out/third_party/spirv-headers
    tar -xzf ${shadercSources.shaderc} -C $out --strip-components=1
    tar -xzf ${shadercSources.glslang} -C $out/third_party/glslang --strip-components=1
    tar -xzf ${shadercSources.spirv-tools} -C $out/third_party/spirv-tools --strip-components=1
    tar -xzf ${shadercSources.spirv-headers} -C $out/third_party/spirv-headers --strip-components=1
  '';
in
(llama-cpp.override { vulkanSupport = true; }).overrideAttrs (old: {
  cmakeFlags = (old.cmakeFlags or [ ]) ++ [
    "-DGGML_VULKAN_SHADERC_SOURCE_DIR=${shadercTree}"
  ];
})
