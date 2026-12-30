{ config, lib, pkgs, ... }:
let
  cfg = config.modules.darwinStableCodesign;
  args = lib.escapeShellArgs [ cfg.identity cfg.keychain ];
in
{
  options.modules.darwinStableCodesign = {
    enable = lib.mkEnableOption "re-signing apps so macOS permission grants survive rebuilds";

    apps = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "Rectangle.app" ];
      description = "App bundles in /Applications/Nix Apps to re-sign on every switch.";
    };

    identity = lib.mkOption {
      type = lib.types.str;
      default = "nix-darwin-codesign";
      description = "Common name of the self-signed code signing certificate.";
    };

    keychain = lib.mkOption {
      type = lib.types.str;
      default = "/Library/Keychains/System.keychain";
      description = "Keychain holding the identity. Activation runs as root.";
    };
  };

  config = lib.mkIf cfg.enable {
    # postActivation runs after nix-darwin has copied the apps.
    system.activationScripts.postActivation.text = lib.mkAfter ''
      ${pkgs.bash}/bin/bash ${../../scripts/darwin-codesign/setup.sh} ${args} \
        || echo "darwin-codesign: could not create the signing identity" >&2
      ${pkgs.bash}/bin/bash ${../../scripts/darwin-codesign/sign.sh} ${args} ${lib.escapeShellArgs cfg.apps}
    '';
  };
}
