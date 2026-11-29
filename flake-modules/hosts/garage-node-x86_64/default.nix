# Netboot image for x86_64 garage machines: old PCs that PXE boot, run from
# RAM and join home-cluster-1 as k3s agents. One image serves every x86_64
# machine; per-machine identity comes from the kernel command line (see
# modules/netboot-node). Served by modules/netboot-server on
# home-k8s-master-1.
#
# Build the boot files without the server:
#   nix build .#nixosConfigurations.garage-node-x86_64.config.system.build.kexecTree
{ inputs, self, ... }:
let
  system = "x86_64-linux";
  lib = inputs.nixpkgs.lib;
in
{
  flake.nixosConfigurations.garage-node-x86_64 = lib.nixosSystem {
    specialArgs = {
      inherit inputs;
      inherit (self) outputs;
    };
    modules = [
      { nixpkgs.hostPlatform = system; }

      self.nixosModules.home-lan-hosts
      self.nixosModules.locale
      self.nixosModules.netboot-node

      ({ modulesPath, outputs, pkgs, ... }: {
        imports = [
          (modulesPath + "/installer/netboot/netboot.nix")
          (modulesPath + "/profiles/all-hardware.nix")
          (modulesPath + "/profiles/minimal.nix")
        ];

        # pkgs.unstable for k3s (must match home-k8s-master-1). modules.base,
        # which applies the full overlay set elsewhere, is too heavy for a
        # RAM-only node.
        nixpkgs.overlays = [ outputs.overlays.unstable-packages ];

        modules.netbootNode = {
          enable = true;
          serverAddr = "https://${outputs.lib.homeLan.hosts.home-k8s-master-1.fqdn}:6443";
          # Must match the server's version (see home-k8s-master-1).
          k3sPackage = pkgs.unstable.k3s_1_34;
          nodeLabels = {
            "home.alison-jenkins.com/netboot" = "true";
            "home.alison-jenkins.com/pool" = "garage";
          };
          # Opt-in, as with the Hetzner Karpenter pools: only workloads that
          # tolerate it land on garage machines, so a machine can be powered
          # off without moving core services.
          nodeTaints = [ "workload=garage:NoSchedule" ];
          authorizedKeys = [ outputs.lib.sshKeys.primary ];
        };
        modules.homeLanHosts.enable = true;
        modules.locale.enable = true;
        # modules.locale ships every locale (~200 MB), all of it held in RAM here.
        i18n.supportedLocales = lib.mkForce [ "en_GB.UTF-8/UTF-8" "en_US.UTF-8/UTF-8" ];
        # No nohang here (unlike the disk-backed nodes): it pulls in
        # pkgs.master and a second Python, about 250 MB of RAM on every node.
        # The kernel OOM killer and kubelet eviction cover memory pressure.

        # Faster builds: the default zstd -19 is slow and saves little space.
        netboot.squashfsCompression = "zstd -Xcompression-level 6";

        console.keyMap = "us";
        time.timeZone = "Europe/London";
        system.stateVersion = "26.05";
      })
    ];
  };
}
