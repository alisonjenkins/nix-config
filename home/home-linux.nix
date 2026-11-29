{
  inputs,
  lib,
  hostname ? null,
  ...
}: {
  imports =
    [
      ./home-common.nix
      ./programs
      ./programs/linux-only
      inputs.sops-nix.homeManagerModules.sops
      inputs.zen-browser.homeModules.default
    ]
    ++ lib.optional (hostname != null && builtins.pathExists (./machines + "/${hostname}")) ./machines/${hostname};
}
