# Eval check that a nixpkgs update cannot change the CachyOS kernel's hash:
# the pinned upstream overlay must give one kernel derivation whichever
# nixpkgs it is applied to, or the stock kernel misses upstream's cache. Nothing is compiled.
# Run with: nix build .#checks.x86_64-linux.cachyos-kernel-stable --no-link
{ self, inputs, ... }:
{
  perSystem = { pkgs, system, ... }:
    let
      inherit (pkgs) lib;
      kernelDrv = nixpkgs: builtins.unsafeDiscardStringContext (import nixpkgs {
        inherit system;
        overlays = [
          self.overlays.unstable-packages
          inputs.nix-cachyos-kernel.overlays.pinned
        ];
      }).cachyosKernels.linuxPackages-cachyos-latest-lto-zen4.kernel.drvPath;

      onStable = kernelDrv inputs.nixpkgs;
      onUnstable = kernelDrv inputs.nixpkgs_unstable;
    in
    {
      # Upstream only builds these kernels for x86_64-linux.
      checks = lib.optionalAttrs (system == "x86_64-linux") {
        cachyos-kernel-stable =
          if onStable == onUnstable then
            pkgs.runCommand "cachyos-kernel-stable" { } "touch $out"
          else
            throw ''
              The CachyOS kernel derivation depends on the host's nixpkgs, so every nixpkgs update would recompile it:
                nixpkgs:          ${onStable}
                nixpkgs_unstable: ${onUnstable}
              Upstream's kernel must take its build inputs from inputs.nix-cachyos-kernel.inputs.nixpkgs; check for an overlay that changes them.
            '';
      };
    };
}
