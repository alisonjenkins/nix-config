{ config, lib, options, pkgs, ... }:
let
  cfg = config.modules.libvirtd;
  # The whole stack comes from one nixpkgs set: overlays/default.nix, virt-stack.
  virt = pkgs.virtStack;
in
{
  options.modules.libvirtd = {
    enable = lib.mkEnableOption "libvirt virtualization";

    parallelShutdown = lib.mkOption {
      type = lib.types.int;
      default = 4;
      description = "Number of VMs to shut down in parallel.";
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      virtualisation.libvirtd = {
        enable = true;
        package = virt.libvirt;
        parallelShutdown = cfg.parallelShutdown;
        # Gracefully ACPI-shutdown guests on host shutdown/reboot instead of the
        # default "suspend" (managedsave). VMs with PCI <hostdev> passthrough
        # (home-k8s-master-1 GPU, home-storage-server-1 HBA) cannot be
        # managed-saved — libvirt-guests would fail the save and hard-kill them
        # ungracefully on every host reboot. "shutdown" avoids that.
        onShutdown = "shutdown";
        qemu = {
          package = virt.qemu;
          runAsRoot = true;
          swtpm = {
            enable = true;
            package = virt.swtpm;
          };
          vhostUserPackages = [ virt.virtiofsd ];
        };
      };

      environment.systemPackages = [ virt.OVMF ];
    }

    # NixVirt (hosts that import it) has its own libvirt option and sets
    # virtualisation.libvirtd.package from it; keep the two on one libvirt.
    # NixVirt builds its helper's Python bindings from its own nixpkgs, and
    # older bindings fail to build against a newer libvirt, so that nixpkgs
    # (flake.nix, nixvirt follows) must ship the same libvirt.
    (lib.optionalAttrs (options.virtualisation ? libvirt) {
      virtualisation.libvirt.package = virt.libvirt;
      assertions = [{
        assertion = options.virtualisation.libvirt.package.default.version == virt.libvirt.version;
        message = "NixVirt's nixpkgs has libvirt ${options.virtualisation.libvirt.package.default.version} but pkgs.virtStack has ${virt.libvirt.version}; point nixvirt's nixpkgs follows in flake.nix at the nixpkgs set the virt-stack overlay uses.";
      }];
    })
  ]);
}
