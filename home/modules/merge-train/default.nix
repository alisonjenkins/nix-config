{ config, lib, pkgs, ... }:
let
  cfg = config.modules.mergeTrain;

  # Interpolate the directory, not the file: merge-train.sh calls
  # check-no-fixups.sh, verify-signed.sh and lib/ from its own directory,
  # so a store path holding only the script finds none of them.
  script = "${../../skills/git/scripts}/merge-train.sh";

  runtimePath = lib.makeBinPath [
    pkgs.bash
    pkgs.coreutils
    pkgs.gh
    pkgs.git
    # The user git config names a bare `git-lfs` filter with
    # filter.lfs.required, so checkouts of LFS paths fail without it.
    pkgs.git-lfs
    pkgs.gnugrep
    pkgs.gnused
    pkgs.jq
    pkgs.openssh
    pkgs.util-linux
  ];

  repoOptions = { ... }: {
    options = {
      repo = lib.mkOption {
        type = lib.types.strMatching "alisonjenkins/[A-Za-z0-9._-]+";
        example = "alisonjenkins/elementium";
        description = ''
          GitHub repository the train lands PRs on. The script refuses any
          owner other than alisonjenkins, so the type does too.
        '';
      };

      worktree = lib.mkOption {
        type = lib.types.str;
        example = "/home/ali/git/merge-trains/elementium";
        description = ''
          A checkout used only by the train. The script refuses to run when
          it has uncommitted changes, and it resets the train branch there.
          Never point it at a checkout you work in.
        '';
      };

      remote = lib.mkOption {
        type = lib.types.str;
        default = "origin";
        description = "Git remote that points at the repository.";
      };

      base = lib.mkOption {
        type = lib.types.str;
        default = "main";
        description = "Default branch the train lands on.";
      };

      batchMax = lib.mkOption {
        type = lib.types.ints.positive;
        default = 8;
        description = "Most PRs in one train (decision git/0004).";
      };

      requiredChecks = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "flake-check" ];
        description = ''
          Check names that must pass on a PR head before it joins and on the
          train PR before it lands. Empty means every reported check.
        '';
      };

      trainMustRun = lib.mkOption {
        type = lib.types.listOf (lib.types.strMatching "[^|\"%$\\\\]+");
        default = [ ];
        example = [ "full ci" ];
        description = ''
          Check names that must have run and passed on the train PR before it
          lands, on top of the rules of requiredChecks. Name the slow check
          here when requiredChecks is empty: otherwise a train can land on a
          quick check that finished before the slow one was registered. Names
          can hold spaces. Only the Rust train reads this.
        '';
      };

      sshAuthSock = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "/home/ali/.1password/agent.sock";
        description = ''
          SSH agent socket for the run. systemd user services do not get the
          login shell's SSH_AUTH_SOCK, and the train needs an agent to push
          over SSH and to sign its merge commits with an SSH key. Null leaves
          it unset.
        '';
      };

      frequency = lib.mkOption {
        type = lib.types.str;
        default = "*:*";
        description = "systemd OnCalendar expression for runs (default: every minute).";
      };

      pollInterval = lib.mkOption {
        type = lib.types.ints.positive;
        default = 10;
        description = "Seconds between looks at the train's CI, so it lands soon after CI passes.";
      };
    };
  };

  unitName = name: "merge-train-${name}";
in
{
  options.modules.mergeTrain = {
    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      example = lib.literalExpression "pkgs.merge-train";
      description = ''
        The Rust merge train (pkgs/merge-train). It reads the same QUEUE_*
        variables and lands PRs the same way as merge-train.sh, and brings
        its own helper scripts. Null runs merge-train.sh instead.
      '';
    };

    repos = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule repoOptions);
      default = { };
      description = ''
        Repositories that get a merge-train timer, keyed by a short unit
        name. Empty by default, so nothing lands until a repo is added here
        and its PRs carry the queue:ready label. Enable on ali-desktop only
        (decision git/0004). Train merge commits are signed with the user's
        git signing setup, so the signer must work without a prompt while
        the timer runs.
      '';
    };
  };

  config = lib.mkIf (cfg.repos != { } && pkgs.stdenv.hostPlatform.isLinux) {
    systemd.user.services = lib.mapAttrs'
      (name: r: lib.nameValuePair (unitName name) {
        Unit = {
          Description = "Merge train for ${r.repo}";
          # A run lasts minutes; restarting it on switch makes home-manager wait on it and time out.
          X-SwitchMethod = "keep-old";
        };
        Service = {
          Type = "oneshot";
          # "-": a missing checkout is not a systemd error. The script then
          # stops with "QUEUE_WORKTREE is not a valid directory: <path>",
          # which names the path to clone, instead of status=200/CHDIR.
          WorkingDirectory = "-${r.worktree}";
          Environment = [
            "PATH=${runtimePath}"
            "QUEUE_WORKTREE=${r.worktree}"
            "QUEUE_ALLOWED_REPOS=${r.repo}"
            "QUEUE_REMOTE=${r.remote}"
            "QUEUE_BASE=${r.base}"
            "QUEUE_BATCH_MAX=${toString r.batchMax}"
            "QUEUE_POLL_INTERVAL=${toString r.pollInterval}"
            # Quoted: systemd splits an unquoted Environment= value on spaces.
            "\"QUEUE_REQUIRED_CHECKS=${lib.concatStringsSep " " r.requiredChecks}\""
            "\"QUEUE_TRAIN_MUST_RUN=${lib.concatStringsSep "|" r.trainMustRun}\""
          ] ++ lib.optional (r.sshAuthSock != null) "SSH_AUTH_SOCK=${r.sshAuthSock}";
          ExecStart =
            if cfg.package != null
            then "${cfg.package}/bin/merge-train"
            else "${pkgs.bash}/bin/bash ${script}";
        };
      })
      cfg.repos;

    systemd.user.timers = lib.mapAttrs'
      (name: r: lib.nameValuePair (unitName name) {
        Unit.Description = "Run the merge train for ${r.repo}";
        Timer = {
          OnCalendar = r.frequency;
          # The default accuracy is a minute, which would undo a run every minute.
          AccuracySec = "5s";
          Persistent = true;
        };
        Install.WantedBy = [ "timers.target" ];
      })
      cfg.repos;
  };
}
