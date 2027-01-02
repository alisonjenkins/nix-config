{ config, lib, pkgs, ... }:
let
  cfg = config.modules.rustBuildCache;
  tomlFormat = pkgs.formats.toml { };

  sweepUnits = pkgs.callPackage ./package.nix { };

  pruneExternalTargets = pkgs.writeShellApplication {
    name = "prune-external-cargo-targets";
    runtimeInputs = [ pkgs.coreutils pkgs.findutils ];
    text = ''
      max_age_days=$1
      shift
      shopt -s nullglob

      for pattern in "$@"; do
        # the glob is the point: it must expand here
        # shellcheck disable=SC2231
        for dir in $pattern; do
          [[ -d $dir && ! -L $dir && -f $dir/CACHEDIR.TAG ]] || continue
          if [[ -n $(find "$dir" -type f -mtime "-$max_age_days" -print -quit) ]]; then
            continue
          fi
          printf 'event=prune_target path=%q\n' "$dir" >&2
          rm -rf -- "$dir"
        done
      done
    '';
  };

  # The sccache server reads SCCACHE_BASEDIRS once, from the client that
  # spawns it, so the list is rebuilt on every call: a worktree created
  # while a server is up shares hits only after that server exits.
  sccacheWithBasedirs = pkgs.writeShellApplication {
    name = "sccache";
    text = ''
      shopt -s nullglob
      basedirs=()
      for pattern in ${lib.escapeShellArgs cfg.sccacheBasedirGlobs}; do
        # the glob is the point: it must expand here
        # shellcheck disable=SC2231
        for dir in $pattern; do
          if [[ -e $dir/.git ]]; then
            basedirs+=("$dir")
          fi
        done
      done
      if ((''${#basedirs[@]})); then
        SCCACHE_BASEDIRS=$(IFS=:; printf '%s' "''${basedirs[*]}")
        export SCCACHE_BASEDIRS
      fi
      exec ${lib.getExe pkgs.sccache} "$@"
    '';
  };

  # One jobserver for every cargo build of this user: concurrent builds share
  # the CPUs instead of each starting nproc jobs (two at once ran load ~200
  # on ali-desktop's 32 threads).
  jobserverDaemon = pkgs.writers.writePython3Bin "cargo-jobserver" { } (builtins.readFile ./cargo-jobserver.py);
  jobserverFifo = "\${XDG_RUNTIME_DIR}/cargo-jobserver.fifo";
  jobserverStart = pkgs.writeShellScript "cargo-jobserver-start" ''
    tokens=${if cfg.jobserver.tokens == null then "$(( $(${pkgs.coreutils}/bin/nproc) - 1 ))" else toString cfg.jobserver.tokens}
    exec ${lib.getExe jobserverDaemon} "$XDG_RUNTIME_DIR/cargo-jobserver.fifo" "$tokens" 60
  '';
  # CARGO_MAKEFLAGS, not MAKEFLAGS: make would read MAKEFLAGS as a parent
  # jobserver and run serial makefiles in parallel.
  jobserverFlags = "-j --jobserver-auth=fifo:${jobserverFifo}";
  jobserverOn = cfg.jobserver.enable && pkgs.stdenv.hostPlatform.isLinux;

  sweepSchedule = {
    OnCalendar = cfg.sweep.frequency;
    Persistent = true;
    RandomizedDelaySec = "30m";
  };
in {
  options.modules.rustBuildCache = {
    enable = lib.mkEnableOption "sccache, slimmer dev profiles and periodic cargo-sweep of target dirs";

    sccacheBasedirGlobs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = map (p: "${config.home.homeDirectory}/git/${p}") [
        "*/*/.claude/worktrees/*"
        "*/.claude/worktrees/*"
        "*/*"
        "*"
      ];
      description = ''
        Globs for git checkouts whose root sccache strips from Rust hash keys
        (SCCACHE_BASEDIRS), so one crate built in two worktrees shares a
        cache entry. The first matching root wins, so list nested checkouts
        before their parents.
      '';
    };

    sccacheSize = lib.mkOption {
      type = lib.types.str;
      default = "20G";
      description = "Hard cap on the sccache local disk cache (SCCACHE_CACHE_SIZE).";
    };

    jobserver = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Share one GNU make jobserver (a FIFO held by a systemd user service)
          between every cargo build, through CARGO_MAKEFLAGS, so builds that
          run at once split the CPUs instead of each taking all of them. A
          lone build still gets every slot. Linux only.
        '';
      };

      tokens = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        description = ''
          Spare job slots in the jobserver; each build also holds one of its
          own. null means nproc - 1, read when the service starts.
        '';
      };
    };

    sweep = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Run cargo-sweep on a systemd user timer.";
      };

      roots = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "${config.home.homeDirectory}/git" ];
        description = "Directories searched recursively for cargo target dirs.";
      };

      maxAgeDays = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1;
        description = "Delete target artifacts not used for this many days.";
      };

      frequency = lib.mkOption {
        type = lib.types.str;
        default = "daily";
        description = "systemd OnCalendar expression for the sweep.";
      };

      unitRoots = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = cfg.sweep.roots ++ [ "${config.home.homeDirectory}/.cache" ];
        defaultText = lib.literalExpression ''config.modules.rustBuildCache.sweep.roots ++ [ "''${config.home.homeDirectory}/.cache" ]'';
        description = ''
          Directories searched for target dirs in the layout cargo has used
          since build/<crate>/<hash>, which cargo-sweep cannot read. Each
          compiled crate not used within maxAgeDays is deleted.
        '';
      };

      unitExclude = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "${config.home.homeDirectory}/.cache/blood" ];
        description = "Path globs the search of unitRoots does not enter.";
      };

      externalTargetGlobs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [
          "${config.home.homeDirectory}/.cache/*/target"
          "${config.home.homeDirectory}/git/.cm-shared-target*"
          "${config.home.homeDirectory}/git/*/.cm-shared-target*"
        ];
        description = ''
          Globs of CARGO_TARGET_DIR directories that live outside any project,
          which cargo-sweep cannot find. A match is deleted whole when no file
          in it changed within maxAgeDays. Only directories holding the
          CACHEDIR.TAG that cargo writes are touched.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ sccacheWithBasedirs pkgs.cargo-sweep ];

    # `[env]` reaches the compiler through cargo, so agents and IDEs that
    # never source a login shell still get the cache cap.
    home.file.".cargo/config.toml".source = tomlFormat.generate "cargo-config.toml" {
      build = {
        rustc-wrapper = lib.getExe sccacheWithBasedirs;
        incremental = false;
      };
      env.SCCACHE_CACHE_SIZE = cfg.sccacheSize;
      profile.dev = {
        debug = "line-tables-only";
        split-debuginfo = "unpacked";
      };
    };

    home.sessionVariables = lib.mkIf jobserverOn { CARGO_MAKEFLAGS = jobserverFlags; };
    # environment.d expands ${XDG_RUNTIME_DIR}, so apps started outside a
    # login shell (IDEs, agents) share the jobserver too.
    systemd.user.sessionVariables = lib.mkIf jobserverOn { CARGO_MAKEFLAGS = jobserverFlags; };

    systemd.user.services.cargo-jobserver = lib.mkIf jobserverOn {
      Unit.Description = "Shared jobserver for cargo builds";
      Service = {
        ExecStart = "${jobserverStart}";
        # Without the daemon a FIFO left behind would hold no tokens and
        # serialise every build; cargo warns and runs alone when it is gone.
        ExecStopPost = "${pkgs.coreutils}/bin/rm -f %t/cargo-jobserver.fifo";
        Restart = "always";
        RestartSec = 5;
      };
      Install.WantedBy = [ "default.target" ];
    };

    systemd.user.services.cargo-sweep = lib.mkIf (cfg.sweep.enable && pkgs.stdenv.hostPlatform.isLinux) {
      Unit.Description = "Delete stale cargo build artifacts";
      Service = {
        Type = "oneshot";
        Nice = 19;
        IOSchedulingClass = "idle";
        ExecStart = lib.escapeShellArgs ([
          (lib.getExe pkgs.cargo-sweep)
          "sweep"
          "--recursive"
          "--hidden"
          "--time"
          (toString cfg.sweep.maxAgeDays)
        ] ++ cfg.sweep.roots);
      };
    };

    systemd.user.timers.cargo-sweep = lib.mkIf (cfg.sweep.enable && pkgs.stdenv.hostPlatform.isLinux) {
      Unit.Description = "Delete stale cargo build artifacts";
      Timer = sweepSchedule;
      Install.WantedBy = [ "timers.target" ];
    };

    systemd.user.services.cargo-sweep-units = lib.mkIf (cfg.sweep.enable && pkgs.stdenv.hostPlatform.isLinux) {
      Unit.Description = "Delete stale cargo build units in the new target layout";
      Service = {
        Type = "oneshot";
        Nice = 19;
        IOSchedulingClass = "idle";
        ExecStart = lib.escapeShellArgs ([
          (lib.getExe sweepUnits)
          "--days"
          (toString cfg.sweep.maxAgeDays)
        ]
        ++ lib.concatMap (glob: [ "--exclude" glob ]) cfg.sweep.unitExclude
        ++ cfg.sweep.unitRoots);
      };
    };

    systemd.user.timers.cargo-sweep-units = lib.mkIf (cfg.sweep.enable && pkgs.stdenv.hostPlatform.isLinux) {
      Unit.Description = "Delete stale cargo build units in the new target layout";
      Timer = sweepSchedule;
      Install.WantedBy = [ "timers.target" ];
    };

    systemd.user.services.cargo-prune-external-targets = lib.mkIf (cfg.sweep.enable && pkgs.stdenv.hostPlatform.isLinux) {
      Unit.Description = "Delete stale cargo target dirs outside any project";
      Service = {
        Type = "oneshot";
        Nice = 19;
        IOSchedulingClass = "idle";
        ExecStart = lib.escapeShellArgs ([
          (lib.getExe pruneExternalTargets)
          (toString cfg.sweep.maxAgeDays)
        ] ++ cfg.sweep.externalTargetGlobs);
      };
    };

    systemd.user.timers.cargo-prune-external-targets = lib.mkIf (cfg.sweep.enable && pkgs.stdenv.hostPlatform.isLinux) {
      Unit.Description = "Delete stale cargo target dirs outside any project";
      Timer = sweepSchedule;
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
