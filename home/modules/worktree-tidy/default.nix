{ config, lib, pkgs, ... }:
let
  cfg = config.modules.worktreeTidy;

  script = pkgs.writeShellApplication {
    name = "tidy-worktrees";
    runtimeInputs = [
      cfg.package
      pkgs.coreutils
      pkgs.findutils
      # The user git config names both as bare commands: gh for HTTPS
      # credentials, git-lfs as a required filter.
      pkgs.gh
      pkgs.git
      pkgs.git-lfs
      pkgs.openssh
    ];
    text = builtins.readFile ./tidy-worktrees.sh;
  };
in
{
  options.modules.worktreeTidy = {
    enable = lib.mkEnableOption "a timer that removes git worktrees and local branches whose work has landed";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.worktree-tidy;
      defaultText = lib.literalExpression "pkgs.worktree-tidy";
      description = "The worktree-tidy package that decides what has landed and removes it.";
    };

    roots = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "${config.home.homeDirectory}/git" ];
      defaultText = lib.literalExpression ''[ "''${config.home.homeDirectory}/git" ]'';
      description = ''
        Folders searched for repositories that have linked worktrees. A
        repository without any is not visited, so its landed branches stay
        until `worktree-tidy --clean` is run in it by hand.
      '';
    };

    exclude = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "*/merge-trains/*"
        "*/.claude/worktrees/*"
        "*/archive/*"
      ];
      example = [ "*/vendor/*" ];
      description = ''
        Shell globs matched against the whole path; the search does not enter
        a match. The defaults are the merge train's own clones, clones
        nested inside a worktree, and archived projects.
      '';
    };

    keep = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "bench-*" ];
      description = ''
        Shell globs matched against the branch name, the worktree path and the
        end of that path, in every repository. A match is never removed, by
        this timer or by `worktree-tidy --clean` run by hand. For a worktree
        that looks landed but is still wanted, such as a long-lived build
        folder. Use `git config --add worktree-tidy.keep` for one repository.
      '';
    };

    idleHours = lib.mkOption {
      type = lib.types.ints.positive;
      default = 48;
      description = ''
        A worktree is left alone until its HEAD has not moved for this long.
        Longer than worktree-tidy's own default, because nobody reads the list
        before this timer acts on it.
      '';
    };

    frequency = lib.mkOption {
      type = lib.types.str;
      default = "daily";
      example = "Mon *-*-* 03:00:00";
      description = "When to run, as a systemd OnCalendar expression.";
    };
  };

  config = lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = [ script ];

    programs.git.settings = lib.mkIf (cfg.keep != [ ]) {
      worktree-tidy.keep = cfg.keep;
    };

    systemd.user.services.worktree-tidy = {
      Unit = {
        Description = "Remove git worktrees and branches whose work has landed";
        # Do not make a home-manager switch wait for a run.
        X-SwitchMethod = "keep-old";
      };
      # No sandboxing: worktree-tidy reads /proc to see which worktrees a
      # process is using, and a hidden process looks like an idle worktree.
      Service = {
        Type = "oneshot";
        Nice = 19;
        IOSchedulingClass = "idle";
        ExecStart = lib.escapeShellArgs (
          [ (lib.getExe script) "--idle-hours" (toString cfg.idleHours) ]
          ++ lib.concatMap (glob: [ "--exclude" glob ]) cfg.exclude
          ++ cfg.roots
        );
      };
    };

    systemd.user.timers.worktree-tidy = {
      Unit.Description = "Remove landed git worktrees and branches on a schedule";
      Timer = {
        OnCalendar = cfg.frequency;
        Persistent = true;
        RandomizedDelaySec = "30m";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
