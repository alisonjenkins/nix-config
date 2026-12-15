# Per-user work done for as long as a SteamVR session runs (see
# pkgs/steamvr-session-watch). The system side, which needs root, is in
# modules/vr (session.nixDaemonCpuQuota).
{ config, lib, pkgs, inputs, ... }:
let
  cfg = config.modules.vr.session;

  # The delegation skill's own stop script, from the flake rather than
  # ~/.claude/skills, so this doesn't depend on Claude Code being installed.
  # It goes through the local-LLM queue worker, like every other stop.
  stopLocalProfile = "${inputs.self.lib.skills.delegation}/scripts/stop-local-profile.sh";

  stopForSession = pkgs.writeShellScript "steamvr-session-local-llm" ''
    # FORCE_SWITCH: a reservation is a Claude session asking to keep its
    # model loaded, and the game comes first. Nothing is reloaded when the
    # session ends; the next switch-local-profile.sh loads it again.
    LOCAL_LLM_FORCE_SWITCH=1 exec ${pkgs.bash}/bin/bash ${stopLocalProfile}
  '';
in
{
  options.modules.vr.session.stopLocalLlm = lib.mkEnableOption ''
    stopping the local LLM profile (modules.delegateToLocal) when a SteamVR
    session starts, so the model's VRAM goes to the game. A loaded profile
    can hold most of a 16 GB card
  '';

  config = lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && cfg.stopLocalLlm) {
    systemd.user.services.steamvr-session-local-llm = {
      Unit.Description = "Stop the local LLM when a SteamVR session starts";
      Install.WantedBy = [ "default.target" ];
      Service = {
        ExecStart = "${lib.getExe pkgs.steamvr-session-watch} ${stopForSession}";
        # The stop script, and the queue worker it starts if none is
        # running, need these. The user's profile comes after them because
        # a worker started here goes on to serve later switches, which run
        # llama-server from the profile.
        Environment = "PATH=${lib.makeBinPath (with pkgs; [
          bash coreutils curl findutils gawk gnugrep gnused jq procps util-linux yq-go
        ])}:/etc/profiles/per-user/%u/bin:%h/.nix-profile/bin:/run/current-system/sw/bin";
        Restart = "on-failure";
        RestartSec = 2;
      };
    };
  };
}
