# Call this through a kernel's package set: kernelPackages.callPackage.
{
  lib,
  stdenv,
  fetchFromGitHub,
  kernel,
  kernelModuleMakeFlags,
  zensmu,
}:

let
  kernelBuild = "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build";
in
stdenv.mkDerivation (finalAttrs: {
  pname = "zensmu-driver-${kernel.version}";
  version = "0.4.2";

  # The brauliobo fork, not nixpkgs' ryzen-smu: ZenSMU needs its
  # /dev/ryzen_smu interface.
  src = fetchFromGitHub {
    owner = "brauliobo";
    repo = "ryzen_smu";
    tag = "v${finalAttrs.version}";
    hash = "sha256-6YhQYDoUXMQo3eUGJG5bwVHTHfA6E3yIvPxm8q96+4c=";
  };

  # Fail when a ZenSMU bump expects a different driver release.
  postPatch = ''
    if ! grep -qxF 'RYZEN_SMU_VERSION="${finalAttrs.version}"' ${zensmu.src}/packaging/ryzen_smu.lock; then
      echo "zensmu ${zensmu.version} does not pin ryzen_smu ${finalAttrs.version}; it wants:" >&2
      grep RYZEN_SMU_VERSION ${zensmu.src}/packaging/ryzen_smu.lock >&2
      exit 1
    fi
  '';

  hardeningDisable = [ "pic" ];
  nativeBuildInputs = kernel.moduleBuildDependencies;
  enableParallelBuilding = true;

  makeFlags = kernelModuleMakeFlags ++ [ "KERNEL_BUILD=${kernelBuild}" ];
  buildFlags = [ "modules" ];

  # Not extra/: ZenSMU ignores a driver there and asks for a DKMS install.
  installPhase = ''
    runHook preInstall
    install -Dm644 ryzen_smu.ko -t $out/lib/modules/${kernel.modDirVersion}/kernel/drivers/ryzen_smu
    runHook postInstall
  '';

  meta = {
    description = "Kernel driver for the AMD Ryzen SMU, the fork ZenSMU pins";
    homepage = "https://github.com/brauliobo/ryzen_smu";
    license = lib.licenses.gpl2Only;
    platforms = [ "x86_64-linux" ];
  };
})
