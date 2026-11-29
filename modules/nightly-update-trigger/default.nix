# Starts the nightly flake update (.github/workflows/update.yaml) from a
# systemd timer at home, instead of GitHub's cron.
#
# Why: the home self-hosted runners do the nightly's work, and power is cheap
# 00:30-05:30 UK time. GitHub's scheduled runs started the 02:00 job 7-10
# hours late (2026-11-21..25), so the work ran on daytime power. A timer here
# fires on time in local time (Europe/London, so BST is handled) and has
# Persistent=false: a night the host was down is skipped, not run late in the
# day. update-shepherd.yaml opens an issue when a night is missed.
#
# Credential: a dedicated GitHub App, "nix-config nightly dispatch", with
# repository permission "Actions: read and write" and nothing else, installed
# on alisonjenkins/nix-config only. It can start and cancel workflow runs; it
# cannot read or push code or touch secrets. Each night the script signs a JWT
# with the App's private key, gets an installation token limited to that repo
# and actions: write (valid for an hour), dispatches, and revokes the token.
# Store the private key (PEM) with sops under the key given by `keySecret` and
# set `appId`. The dispatch script and its tests are
# .github/scripts/nightly-dispatch.sh and
# .github/scripts/tests/nightly-dispatch.bats.
#
# Check it with:  systemctl list-timers nightly-update-trigger
#                 journalctl -u nightly-update-trigger
# Run it by hand: systemctl start nightly-update-trigger
{ config, inputs, lib, pkgs, ... }:
let
  cfg = config.modules.nightlyUpdateTrigger;
  dispatch = pkgs.writeShellApplication {
    name = "nightly-dispatch";
    runtimeInputs = [ pkgs.curl pkgs.coreutils pkgs.jq pkgs.openssl ];
    text = builtins.readFile (inputs.self + "/.github/scripts/nightly-dispatch.sh");
  };
in
{
  options.modules.nightlyUpdateTrigger = {
    enable = lib.mkEnableOption "a local timer that starts the nightly flake update workflow";

    onCalendar = lib.mkOption {
      type = lib.types.str;
      default = "*-*-* 02:00:00";
      description = ''
        When to start the workflow, in the host's local time (systemd.time(7)).
        Keep it inside the 00:30-05:30 UK cheap-power window, with room for
        the run to finish.
      '';
    };

    repo = lib.mkOption {
      type = lib.types.str;
      default = "alisonjenkins/nix-config";
      description = "Repository (owner/name) whose workflow is started.";
    };

    workflow = lib.mkOption {
      type = lib.types.str;
      default = "update.yaml";
      description = "Workflow file to start. It must have a workflow_dispatch trigger.";
    };

    ref = lib.mkOption {
      type = lib.types.str;
      default = "main";
      description = "Branch the workflow runs on.";
    };

    appId = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "1234567";
      description = ''
        ID (or client ID) of the dispatch-only GitHub App, from its settings
        page. Not a secret. See the header of this module.
      '';
    };

    keySecret = lib.mkOption {
      type = lib.types.str;
      default = "nightly-dispatch-app-key";
      description = "Name of the sops secret holding the App's private key (PEM).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = cfg.appId != null;
      message = "modules.nightlyUpdateTrigger.appId must be set to the dispatch App's ID.";
    }];

    sops.secrets.${cfg.keySecret} = {
      owner = "root";
      mode = "0400";
    };

    systemd.services.nightly-update-trigger = {
      description = "Start the nightly flake update workflow on GitHub";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      environment = {
        REPO = cfg.repo;
        WORKFLOW = cfg.workflow;
        REF = cfg.ref;
        APP_ID = toString cfg.appId;
        KEY_FILE = "%d/app-key";
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe dispatch;
        LoadCredential = "app-key:${config.sops.secrets.${cfg.keySecret}.path}";
        DynamicUser = true;
        # It only talks to api.github.com.
        CapabilityBoundingSet = "";
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectSystem = "strict";
        # AF_UNIX: glibc resolves names through nscd.
        RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [ "@system-service" "~@privileged" ];
      };
    };

    systemd.timers.nightly-update-trigger = {
      description = "Start the nightly flake update inside the cheap-power window";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.onCalendar;
        # A missed night is skipped rather than run on daytime power.
        Persistent = false;
        AccuracySec = "1min";
      };
    };
  };
}
