{ config, lib, pkgs, inputs, outputs, username, ... }:

with lib;

let
  cfg = config.modules.desktop;
  gcfg = cfg.gaming;

  binauralSurroundDefaults = import ./binaural-surround-defaults.nix;

  patchesDir = builtins.path { path = inputs.self + "/patches"; name = "nix-config-patches"; };

  # Steam's FHS sandbox cannot pass file capabilities to gamescope's
  # /run/wrappers wrapper ("failed to inherit capabilities: Operation not
  # permitted"), so it runs a bubblewrap that tolerates capabilities with
  # --cap-add ALL.
  steamBubblewrap = pkgs.bubblewrap.overrideAttrs (old: {
    patches = (old.patches or []) ++ [
      "${patchesDir}/bubblewrap-allow-caps.patch"
    ];
  });

  # Arguments for `steam.override`, taking the package set the override is
  # applied to (a host may pass its own extended set).
  steamFhsArgs = p: {
    buildFHSEnv = args: (p.buildFHSEnv.override {
      bubblewrap = steamBubblewrap;
    }) (args // {
      extraBwrapArgs = (args.extraBwrapArgs or []) ++ [ "--cap-add" "ALL" ];
    });
    # hidapi: see NixOS/nixpkgs#518150 (Steam Controller 2026 firmware updater).
    extraPkgs = pp: [ steamBubblewrap pp.hidapi ];
    extraProfile = gcfg.steamFhsProfile;
    # Tell pressure-vessel to use the patched bubblewrap instead of its bundled one.
    extraEnv.BWRAP = "${steamBubblewrap}/bin/bwrap";
  };

  # nixos-unstable's mesa expression, built with the system package set. Every
  # GUI process dlopen()s the graphics package, so it must link the system's
  # glibc; pkgs.unstable.mesa links unstable's, which breaks once the two
  # channels differ. mesa-libclc and venus-protocol only exist in unstable,
  # and libgbm must match the mesa version, so they come from there too.
  # venus-protocol is passed only when unstable has it: older unstable mesa
  # neither takes nor needs it. wayland-protocols comes from unstable too:
  # unstable mesa can require a newer one than the system set has, and it is
  # only XML and headers read at build time, so nothing links against it.
  unstableNixpkgs = inputs.nixpkgs_unstable + "/pkgs";
  venusProtocolPath = unstableNixpkgs + "/by-name/ve/venus-protocol/package.nix";
  mesaOnSystemLibc = callPackage:
    let
      mesa-libclc = callPackage (unstableNixpkgs + "/by-name/me/mesa-libclc/package.nix") { };
      libgbm = callPackage (unstableNixpkgs + "/development/libraries/mesa/gbm.nix") { };
      wayland-protocols = callPackage (unstableNixpkgs + "/by-name/wa/wayland-protocols/package.nix") { };
    in
    callPackage (unstableNixpkgs + "/development/libraries/mesa/default.nix") ({
      inherit mesa-libclc libgbm wayland-protocols;
    } // lib.optionalAttrs (builtins.pathExists venusProtocolPath) {
      venus-protocol = callPackage venusProtocolPath { };
    });

  # Launch-time Proton runner updater (see options.modules.desktop.gaming.protonRunners).
  protonRunnersActive = gcfg.enable && gcfg.protonRunners.enable;

  # One "name|repo|assetRegex" record per runner, fed to the updater via the
  # PROTON_RUNNERS environment variable.
  protonRunnerLines =
    lib.concatMapStringsSep "\n"
      (r: "${r.name}|${r.repo}|${r.assetRegex}")
      gcfg.protonRunners.runners;

  updateProtonRunners = pkgs.writeShellApplication {
    name = "update-proton-runners";
    runtimeInputs = with pkgs; [ curl jq gnutar gzip xz coreutils gnugrep ];
    text = builtins.readFile ./proton-runners/update-proton-runners.sh;
  };

  # `steam` shim: refresh the runners (blocking, parallel) then hand off to the
  # real Steam package. Added to systemPackages with hiPrio so it shadows the
  # Steam package's own bin/steam for both CLI and the desktop launcher.
  steamWithRunnerUpdate = pkgs.writeShellApplication {
    name = "steam";
    runtimeInputs = [ updateProtonRunners pkgs.systemd ];
    text = ''
      # The portal keys Remote Play's saved capture grant to an app id taken
      # from the caller's systemd unit. Launched from tofi-drun, Steam was app
      # "tofi-drun", missed the grant, and got a picker no headset can answer.
      # app-launch-steam-<pid>.scope reads as "steam", like the autostart unit.
      if [ -z "''${STEAM_NO_EXTRA_FLAGS:-}" ] \
          && [ -S "''${XDG_RUNTIME_DIR:-/nonexistent}/bus" ] \
          && ! [[ "$(< /proc/self/cgroup)" =~ /app-([^/]*-)?steam([-@][^/]*)?\.(scope|service)$ ]]; then
        exec systemd-run --user --scope --collect --quiet --slice=app.slice \
          --unit="app-launch-steam-$$" -- "$0" "$@"
      fi

      PROTON_RUNNERS=${lib.escapeShellArg protonRunnerLines} update-proton-runners || true

      # The extra flags suit the desktop session and actively break others.
      # -pipewire in particular forces portal desktop capture, which inside a
      # headless gamescope session has no desktop to capture and hands back a
      # 0x0 stream, hanging the client. Callers that run Steam somewhere other
      # than the desktop session opt out.
      if [ -n "''${STEAM_NO_EXTRA_FLAGS:-}" ]; then
        exec ${config.programs.steam.package}/bin/steam "$@"
      fi
      exec ${config.programs.steam.package}/bin/steam ${lib.escapeShellArgs gcfg.steamExtraFlags} "$@"
    '';
  };

  # Store path a declared ROM will occupy. A fixed-output path is a function of
  # name and hash alone, so rebuilding the same requireFile here reproduces the
  # exact path the consuming package looks for, with no hash-encoded string
  # pinned in this file to rot.
  #
  # The context is discarded deliberately: these paths only ever name GC roots
  # and fill a manifest. Keeping the context would put every declared ROM in
  # the system closure, which would both make the host unbuildable without all
  # of them present and drag copyrighted game images into anything the closure
  # is copied to (deploy-rs, binary cache pushes).
  romStorePath = rom: builtins.unsafeDiscardStringContext "${pkgs.requireFile {
    inherit (rom) hash;
    name = rom.fileName;
    message = "Not fetched yet. Run: fetch-rom ${rom.fileName}";
  }}";

  # Everything fetch-rom needs, as data. Keeping this out of the script body is
  # what makes the ROM count irrelevant: the script is a fixed size whether one
  # cartridge is declared or a thousand.
  romManifest = pkgs.writeText "roms.json" (builtins.toJSON
    (mapAttrs (_: rom: {
      inherit (rom) fileName hash s3Uri sets;
      storePath = romStorePath rom;
    }) gcfg.roms));

  # Fetches declared dumps from S3 into the store under the exact name+hash
  # their consuming derivations expect. Idempotent by construction: a store
  # path is content-addressed, so anything already present is skipped.
  fetchRom = pkgs.writeShellApplication {
    name = "fetch-rom";
    runtimeInputs = [ pkgs.awscli2 pkgs.coreutils pkgs.findutils pkgs.jq config.nix.package ];
    text = ''
      manifest=${romManifest}
      profile="''${AWS_PROFILE:-${gcfg.romsAwsProfile}}"
      jobs="''${FETCH_ROM_JOBS:-4}"

      usage() {
        cat <<'EOF'
      Usage:
        fetch-rom <handle>...     fetch the named ROMs
        fetch-rom --set <name>    fetch every ROM belonging to a set
        fetch-rom --all           fetch everything declared
        fetch-rom --list          list declared ROMs and their state
        fetch-rom --sets          list declared sets

      Environment:
        AWS_PROFILE      overrides the configured profile
        FETCH_ROM_JOBS   parallel downloads (default 4)
      EOF
      }

      # Re-entrant worker: the dispatcher below runs this through xargs so
      # downloads overlap. Splitting it out keeps parallelism to one xargs call
      # rather than hand-rolled job control.
      fetch_one() {
        local handle="$1" entry file hash uri store_path workdir dump actual
        entry="$(jq -c --arg h "$handle" '.[$h]' "$manifest")"
        file="$(jq -r '.fileName' <<<"$entry")"
        hash="$(jq -r '.hash' <<<"$entry")"
        uri="$(jq -r '.s3Uri' <<<"$entry")"
        store_path="$(jq -r '.storePath' <<<"$entry")"

        if [ -e "$store_path" ]; then
          echo "= $handle already present"
          return 0
        fi

        workdir="$(mktemp -d)"
        trap 'rm -rf "$workdir"' RETURN
        # The basename decides the resulting store path, so it is load-bearing
        # rather than cosmetic.
        dump="$workdir/$file"

        echo "> $handle fetching from $uri"
        if ! aws s3 cp --only-show-errors --profile "$profile" "$uri" "$dump"; then
          echo "! $handle download failed" >&2
          return 1
        fi

        # nix-store --add-fixed derives the path from whatever it is handed, so
        # a wrong dump lands at some other path and fails much later, during the
        # build that wanted it. Catch it here instead.
        actual="$(nix hash file --type sha256 --sri "$dump")"
        if [ "$actual" != "$hash" ]; then
          echo "! $handle hash mismatch (expected $hash, got $actual)" >&2
          return 1
        fi

        nix-store --add-fixed sha256 "$dump" >/dev/null
        echo "+ $handle added as $store_path"
      }

      if [ "''${1:-}" = "--fetch-one" ]; then
        fetch_one "$2"
        exit $?
      fi

      handles=()
      case "''${1:-}" in
        ""|-h|--help)
          usage
          exit 0
          ;;
        --list)
          jq -r 'to_entries[] | "\(.key)\t\(.value.fileName)\t\(.value.storePath)"' "$manifest" |
            while IFS=$'\t' read -r handle file store_path; do
              if [ -e "$store_path" ]; then state=present; else state=missing; fi
              printf '%-24s %-28s %s\n' "$handle" "$file" "$state"
            done
          exit 0
          ;;
        --sets)
          jq -r '[.[].sets[]] | unique[]' "$manifest"
          exit 0
          ;;
        --all)
          mapfile -t handles < <(jq -r 'keys[]' "$manifest")
          ;;
        --set)
          if [ -z "''${2:-}" ]; then
            echo "--set needs a set name" >&2
            exit 2
          fi
          mapfile -t handles < <(jq -r --arg s "$2" \
            'to_entries[] | select(.value.sets | index($s)) | .key' "$manifest")
          if [ ''${#handles[@]} -eq 0 ]; then
            echo "No ROMs declared in set '$2'. See: fetch-rom --sets" >&2
            exit 2
          fi
          ;;
        -*)
          usage >&2
          exit 2
          ;;
        *)
          for handle in "$@"; do
            if [ "$(jq -r --arg h "$handle" 'has($h)' "$manifest")" != "true" ]; then
              echo "Unknown ROM '$handle'. See: fetch-rom --list" >&2
              exit 2
            fi
          done
          handles=("$@")
          ;;
      esac

      # One failed dump should not abandon the rest, so failures are collected
      # and reported at the end rather than aborting the run.
      if printf '%s\n' "''${handles[@]}" |
        xargs -r -P "$jobs" -n1 "$0" --fetch-one; then
        echo "Done: ''${#handles[@]} ROM(s) processed."
      else
        echo "Some ROMs failed; rerun to retry only those still missing." >&2
        exit 1
      fi
    '';
  };

  # ROM declarations live under ./roms, organised as <company>/<console>.nix,
  # because a single flat map covering everything would swamp this file. Each
  # file is an ordinary NixOS module setting modules.desktop.gaming.roms; the
  # module system merges the attrsets, so a new file needs no edit here.
  #
  # The walk recurses, so the layout is a convention rather than a constraint —
  # nest further where a console warrants it. Non-.nix files are skipped, which
  # is what keeps the directories' READMEs out.
  collectRomFiles = dir: concatLists (mapAttrsToList (entry: kind:
    let path = dir + "/${entry}";
    in if kind == "directory" then collectRomFiles path
    else if kind == "regular" && hasSuffix ".nix" entry then [ path ]
    else [ ]
  ) (builtins.readDir dir));

  romModules = collectRomFiles ./roms;

  # The binaural 7.1 filter-chain, as a PipeWire context module. Shared by
  # the desktop sink and the Remote Play one, which differ only in names and
  # where the stereo output goes.
  binauralChain = { sinkName, outputName, description, captureExtra ? { }, playbackExtra ? { } }:
    let
      bs = cfg.pipewire.binauralSurround;
      # Sink channel order. The index within this list is also the mixer
      # input number each spatializer feeds, so the two must stay in step.
      channels = [ "FL" "FR" "FC" "LFE" "RL" "RR" "SL" "SR" ];
      spatializer = ch: {
        type = "sofa";
        label = "spatializer";
        name = "sp${ch}";
        config = {
          filename = toString bs.hrirFile;
        };
        control = {
          "Azimuth" = bs.angles.${ch};
          "Elevation" = 0;
          "Radius" = 1;
        };
      };
      # Every spatializer emits a stereo pair; the two mixers sum all eight
      # pairs back down to one binaural stereo output.
      linksFor = mixer: side:
        lib.imap1 (i: ch: {
          output = "sp${ch}:Out ${side}";
          input = "${mixer}:In ${toString i}";
        }) channels;
      # Compensation EQ, one identical chain per output channel, hung off the
      # mixer. Empty list leaves the mixers as the outputs.
      eq = bs.compensationEq;
      eqName = side: i: "eq${side}${toString i}";
      eqNodes = side:
        lib.imap1 (i: filt: {
          type = "builtin";
          label = filt.type;
          name = eqName side i;
          control = {
            "Freq" = filt.freq;
            "Q" = filt.q;
            "Gain" = filt.gain;
          };
        }) eq;
      # Link mixer -> first filter -> ... -> last filter.
      eqLinks = side:
        lib.imap1 (i: _: {
          output = if i == 1 then "mix${side}:Out" else "${eqName side (i - 1)}:Out";
          input = "${eqName side i}:In";
        }) eq;
      eqOutput = side:
        if eq == [ ] then "mix${side}:Out" else "${eqName side (builtins.length eq)}:Out";
      # Makeup gain after the EQ, which mostly cuts.
      gained = bs.outputGain != 1.0;
      gainNodes = lib.optionals gained (map (side: {
        type = "builtin";
        label = "linear";
        name = "gain${side}";
        control = { "Mult" = bs.outputGain; "Add" = 0.0; };
      }) [ "L" "R" ]);
      gainLinks = lib.optionals gained (map (side: {
        output = eqOutput side;
        input = "gain${side}:In";
      }) [ "L" "R" ]);
      outputFor = side: if gained then "gain${side}:Out" else eqOutput side;
    in {
      name = "libpipewire-module-filter-chain";
      flags = [ "nofail" ];
      args = {
        "node.description" = description;
        "media.name" = description;
        "filter.graph" = {
          nodes = (map spatializer channels) ++ [
            { type = "builtin"; label = "mixer"; name = "mixL"; }
            { type = "builtin"; label = "mixer"; name = "mixR"; }
          ] ++ (eqNodes "L") ++ (eqNodes "R") ++ gainNodes;
          links = (linksFor "mixL" "L") ++ (linksFor "mixR" "R")
            ++ (eqLinks "L") ++ (eqLinks "R") ++ gainLinks;
          inputs = map (ch: "sp${ch}:In") channels;
          outputs = [ (outputFor "L") (outputFor "R") ];
        };
        "capture.props" = {
          "node.name" = sinkName;
          "media.class" = "Audio/Sink";
          "audio.channels" = builtins.length channels;
          "audio.position" = channels;
        } // captureExtra;
        "playback.props" = {
          "node.name" = outputName;
          "node.passive" = true;
          "audio.channels" = 2;
          "audio.position" = [ "FL" "FR" ];
          # Never remix the binaural pair: it is already the final stereo
          # image, and a channelmix pass on top would undo the HRTF.
          "stream.dont-remix" = true;
        } // playbackExtra;
      };
    };

  # A standalone PipeWire client config (`pipewire -c <file>`) that runs the
  # given modules for as long as the process lives.
  standalonePipewireConf = name: modules: pkgs.writeText name (builtins.toJSON {
    "context.properties" = { "log.level" = 0; };
    "context.spa-libs" = {
      "audio.convert.*" = "audioconvert/libspa-audioconvert";
      "support.*" = "support/libspa-support";
    };
    "context.modules" = [
      { name = "libpipewire-module-rt"; args = { }; flags = [ "ifexists" "nofail" ]; }
      { name = "libpipewire-module-protocol-native"; }
      { name = "libpipewire-module-client-node"; }
      { name = "libpipewire-module-adapter"; }
    ] ++ modules;
  });

  # Steam's Remote Play sink is a null sink with no channel positions
  # (aux0,aux1), so a surround stream played into it keeps FL/FR by index and
  # loses centre, LFE and surrounds: dialogue on the centre channel vanished
  # from FH6 (2026-09-25). These sinks sit in front of it with real positions.
  # Each output is pinned to Steam's sink and never falls back elsewhere.
  # dont-move makes WirePlumber ignore a target written to the default
  # metadata: EasyEffects moves every app stream into itself that way, and
  # took these outputs too, so the client got silence and the stream's audio
  # looped back through the sink (2026-10-07).
  steamStreamSink = "steam-streaming-playback";
  remotePlayOutput = {
    "target.object" = steamStreamSink;
    "node.dont-fallback" = true;
    "node.dont-move" = true;
  };
  remotePlayStereoConf = standalonePipewireConf "remote-play-stereo.conf" [{
    name = "libpipewire-module-loopback";
    args = {
      "node.description" = "Remote Play stereo";
      "capture.props" = {
        "node.name" = "remote-play-stereo";
        "media.class" = "Audio/Sink";
        "audio.position" = [ "FL" "FR" ];
      };
      "playback.props" = {
        "node.name" = "remote-play-stereo-out";
        "audio.position" = [ "FL" "FR" ];
        "stream.dont-remix" = true;
      } // remotePlayOutput;
    };
  }];
  remotePlayBinauralConf = standalonePipewireConf "remote-play-binaural.conf" [
    (binauralChain {
      sinkName = "remote-play-binaural";
      outputName = "remote-play-binaural-out";
      description = "Remote Play binaural 7.1";
      playbackExtra = remotePlayOutput;
    })
  ];

  # GameMode's [custom] start/end hooks. gamemoded reads gamemode.ini with
  # inih, whose lines stop at 200 bytes, so a hook written inline (two store
  # paths plus arguments) lost its tail: the end hook ended in an unclosed
  # quote, sh failed on it, and nix-daemon's cap was never released. Each
  # hook is one store path here, well under the limit.
  # Through nix-daemon-cap, which shares the cap with the SteamVR session
  # watcher (modules/vr) and sets it with --runtime. A plain set-property
  # writes /etc/systemd/system.control, which outranks the unit's drop-ins,
  # so the old `CPUQuota=` at the end removed the host's declared cap for
  # good.
  nixDaemonQuota = config.systemd.services.nix-daemon.serviceConfig.CPUQuota or "";
  gamemodeStartHook = pkgs.writeShellScript "gamemode-start-hook" ''
    ${pkgs.libnotify}/bin/notify-send 'GameMode started' || true
    exec ${lib.getExe pkgs.nix-daemon-cap} hold gamemode 80% ${lib.escapeShellArg nixDaemonQuota}
  '';
  gamemodeEndHook = pkgs.writeShellScript "gamemode-end-hook" ''
    ${pkgs.libnotify}/bin/notify-send 'GameMode ended' || true
    exec ${lib.getExe pkgs.nix-daemon-cap} release gamemode ${lib.escapeShellArg nixDaemonQuota}
  '';

  # gamemoded is a user service, and switch-to-configuration does not
  # restart user services, so after a switch that rebuilds GameMode the old
  # daemon keeps calling `pkexec <old store path>/libexec/cpugovctl`. The
  # polkit policy now names only the new store path, so pkexec falls back to
  # org.freedesktop.policykit.exec and asks for the admin password at every
  # game start and end. This runs from system.userActivationScripts (as the
  # user, on every switch) and restarts a daemon whose binary is not the
  # current one. Mid-game it waits for the game to end first, so the game
  # keeps its GameMode session.
  gamemodePackage = config.programs.gamemode.package;
  gamemodeRestartStale = pkgs.writeShellApplication {
    name = "gamemode-restart-stale";
    runtimeInputs = [ pkgs.systemd pkgs.coreutils pkgs.gnugrep gamemodePackage ];
    text = ''
      want=${lib.escapeShellArg "${gamemodePackage}/bin/gamemoded"}

      pid=$(systemctl --user show --property=MainPID --value gamemoded.service 2>/dev/null || true)
      if [ -z "$pid" ] || [ "$pid" = 0 ]; then
        exit 0 # not running; the next start uses the current unit
      fi
      # gamemoded holds CAP_SYS_NICE, so it is not dumpable and
      # /proc/<pid>/exe is unreadable; argv[0] is the store path the
      # security wrapper exec'd.
      have=$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | head -n 1 || true)
      if [ -z "$have" ] || [ "$have" = "$want" ]; then
        exit 0
      fi

      if gamemoded -s 2>/dev/null | grep -q 'is active'; then
        echo "gamemode-restart-stale: gamemoded is from an old build ($have) and a game is running; restarting it once the game ends" >&2
        systemd-run --user --collect --quiet --unit=gamemoded-restart-after-game \
          --property=Type=oneshot -- sh -c \
          'while gamemoded -s 2>/dev/null | grep -q "is active"; do sleep 30; done; systemctl --user restart gamemoded.service' \
          || echo "gamemode-restart-stale: could not queue the restart; run: systemctl --user restart gamemoded" >&2
        exit 0
      fi

      echo "gamemode-restart-stale: restarting gamemoded from an old build ($have)" >&2
      systemctl --user restart gamemoded.service \
        || echo "gamemode-restart-stale: restart failed; run: systemctl --user restart gamemoded" >&2
    '';
  };
in
{
  imports = [
    inputs.lsfg-vk-flake.nixosModules.default
    inputs.stylix.nixosModules.stylix
    ./craft-apps.nix
    ./flicker-free-boot.nix
  ] ++ romModules;

  options.modules.desktop = {
    enable = mkEnableOption "desktop environment configuration";

    wallpaper = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "Wallpaper image path for stylix theming.";
    };

    rustBuildCache.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Enable the home-manager rust-build-cache module (sccache, slimmer dev
        profiles, periodic cargo-sweep) for every user. Only takes effect on
        hosts that use home-manager.
      '';
    };

    antigravityCli.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Install Google's Antigravity CLI (`agy`, the Gemini CLI replacement)
        for the delegation skill's Gemini delegate. Sign in once with `agy`.
      '';
    };

    logitech.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Install Solaar and its udev rules (hardware.logitech.wireless) so
        Logitech Lightspeed/Unifying mice can be inspected and configured,
        e.g. the report rate, without root. Without the rules the hidraw
        nodes are root-only and `solaar show` finds no device.
      '';
    };

    power = {
      hibernateDelaySec = mkOption {
        type = types.str;
        default = "2h";
        description = ''
          Time to wait after suspend before hibernating when using suspend-then-hibernate.
          This establishes a balance between speed (stay in suspend for quick resume)
          and safety (hibernate to prevent data loss if battery dies).

          Examples: "30m" (30 minutes), "2h" (2 hours), "4h" (4 hours)
          Default: "2h" - good balance for most laptops
        '';
      };

      suspendEstimationSec = mkOption {
        type = types.int;
        default = 3600;
        description = ''
          Fallback time in seconds for estimating when to hibernate if battery detection fails.
          Only used when suspend-then-hibernate is active and battery monitoring is unavailable.
          Default: 3600 (1 hour)
        '';
      };

      lowBattery = {
        enable = mkOption {
          type = types.bool;
          default = config.boot.resumeDevice != "";
          defaultText = lib.literalExpression ''config.boot.resumeDevice != ""'';
          description = ''
            Set UPower's critical-battery action and thresholds explicitly
            instead of taking UPower's defaults (HybridSleep at 2%, which
            leaves little time to write the hibernation image). Defaults to on
            wherever a resume device is set, since both HybridSleep and
            Hibernate need one. Set to false on a host that must keep another
            module's UPower settings.
          '';
        };

        action = mkOption {
          type = types.enum [ "HybridSleep" "Hibernate" ];
          default = "HybridSleep";
          description = ''
            UPower's CriticalPowerAction. HybridSleep writes the hibernation
            image and then suspends to RAM, so the machine sleeps for as long
            as the battery lasts and resumes from the image if it dies.
            Hibernate powers off after writing the image.
          '';
        };

        percentageAction = mkOption {
          type = types.ints.between 3 50;
          default = 5;
          description = ''
            Battery percentage at which the action runs. UPower needs
            low > critical > action, so critical is set 5 points above this and
            low 15 points above it.
          '';
        };
      };

      handleLidSwitch = mkOption {
        type = types.enum [ "ignore" "poweroff" "reboot" "halt" "suspend" "hibernate" "hybrid-sleep" "suspend-then-hibernate" "lock" ];
        default = "suspend-then-hibernate";
        description = ''
          Action to take when laptop lid is closed.
          - suspend: Fast, uses RAM (battery drain if left too long)
          - hibernate: Slow to enter/exit, saves to disk (no battery drain, safe)
          - suspend-then-hibernate: Suspends first, then hibernates after HibernateDelaySec
          - lock: Just lock the screen
          Default: "suspend-then-hibernate" for best balance
        '';
      };

      handleLidSwitchExternalPower = mkOption {
        type = types.enum [ "ignore" "poweroff" "reboot" "halt" "suspend" "hibernate" "hybrid-sleep" "suspend-then-hibernate" "lock" ];
        default = "lock";
        description = ''
          Action to take when laptop lid is closed while on external power.
          Default: "lock" - don't suspend when plugged in (useful for docked setups)
        '';
      };

      handleLidSwitchDocked = mkOption {
        type = types.enum [ "ignore" "poweroff" "reboot" "halt" "suspend" "hibernate" "hybrid-sleep" "suspend-then-hibernate" "lock" ];
        default = "ignore";
        description = ''
          Action to take when laptop lid is closed while docked (external display connected).
          Default: "ignore" - allow using laptop closed with external display
        '';
      };

      cleanWifiOnSuspend = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Cleanly disconnect WiFi before suspend/hibernate and reconnect after resume.
          Prevents slow reconnection caused by stale AP sessions after resume.
        '';
      };
    };

    autoBrightness = {
      enable = mkOption {
        type = types.bool;
        default = false;
        description = "Enable wluma ALS-based automatic brightness adjustment.";
      };

      alsDevicePath = mkOption {
        type = types.str;
        default = "/sys/bus/iio/devices/iio:device0";
        description = "Path to the ambient light sensor IIO device.";
      };

      backlightPath = mkOption {
        type = types.str;
        default = "/sys/class/backlight/amdgpu_bl2";
        description = "Path to the backlight device.";
      };

      outputName = mkOption {
        type = types.str;
        default = "eDP-1";
        description = "Wayland output name for the internal display.";
      };
    };

    pipewire = {
      quantum = mkOption {
        type = types.int;
        default = 512;
        description = "PipeWire default quantum size for audio latency configuration";
      };

      minQuantum = mkOption {
        type = types.nullOr types.int;
        default = 256;
        description = "PipeWire minimum quantum size. If null, uses quantum value for fixed quantum.";
      };

      maxQuantum = mkOption {
        type = types.nullOr types.int;
        default = 4096;
        description = "PipeWire maximum quantum size. If null, uses quantum value for fixed quantum.";
      };

      allowedSampleRates = mkOption {
        type = types.listOf types.int;
        default = [44100 48000];
        description = ''
          List of allowed sample rates for PipeWire audio devices.
          Common rates: 44100 (CD quality), 48000 (professional), 88200, 96000 (high-res).

          Note: Higher sample rates (88200, 96000) require larger quantum values for stability,
          especially with Bluetooth devices. For 96kHz Bluetooth, use quantum >= 1024.

          Default: [44100 48000] for best compatibility and stability.
        '';
      };

      resampleQuality = mkOption {
        type = types.int;
        default = 4;
        description = ''
          PipeWire resample quality (0-15):
          - 0-3: speex-fixed (low quality, fast)
          - 4-7: speex (medium quality, balanced)
          - 8-14: soxr (high quality, slower)
          - 15: soxr-vhq (very high quality, slowest)

          Default is 4 (speex-fixed-3) for balanced quality/performance.
        '';
      };

      suspendTimeoutSeconds = mkOption {
        type = types.int;
        default = 5;
        description = ''
          Seconds of idle time before suspending audio nodes for power saving.
          Set to 0 to disable suspend-on-idle.
          Default is 5 seconds.
        '';
      };

      alsaHeadroom = mkOption {
        type = types.int;
        default = 1024;
        description = ''
          ALSA headroom in samples to prevent audio clipping.
          Larger values provide more protection against clipping but add latency.
          Default is 1024 samples (~21ms at 48kHz).
        '';
      };

      forceStereoCards = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "~alsa_card.pci-0000_c4_00.6" ];
        description = ''
          List of WirePlumber `device.name` patterns (with leading `~` for regex)
          for ALSA cards that should be pinned to an analog-stereo profile.
          Use when a card keeps re-selecting a surround profile that you don't want
          (extra channels increase per-frame audio bandwidth and cause underruns
          under CPU pressure). The first profile matching `output:analog-stereo`
          is selected at device monitor time.
        '';
      };

      channelPositions = mkOption {
        type = types.attrsOf (types.listOf types.str);
        default = { };
        example = {
          "~alsa_output.usb-Focusrite_Scarlett_2i2.*pro-output-0" = [ "FL" "FR" ];
        };
        description = ''
          Map of WirePlumber node.name patterns (leading `~` for regex) to the
          channel positions their ALSA node should advertise.

          The Pro Audio profile deliberately exposes no channel positions — its
          channels come out as AUX0, AUX1, ... because it targets DAWs, which
          want raw channels with no mixing. PipeWire itself down-mixes into an
          AUX sink correctly, but clients that pick their own speaker layout
          (game engines via FAudio/FMOD/OpenAL) see a device with no front-left
          or front-right and negotiate nonsense layouts — e.g. quad on a
          two-channel interface, which folds rear cues onto the front pair and
          destroys positional audio.

          Stamping real positions makes such a device look like an ordinary
          stereo sink to every client while keeping the Pro Audio profile.
          Only useful for interfaces whose card offers no analog-stereo profile
          (`forceStereoCards` handles the ones that do).
        '';
      };

      usbAudioStability = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Give USB audio interfaces larger, more resilient buffers than the
          aggressive low-latency settings used for internal/wired ALSA.

          USB audio is isochronous and far more sensitive to bus jitter —
          especially when the interface sits behind a hub, dock or USB switch
          shared with other devices. The generic low-latency rule pushes every
          ALSA node to `minQuantum`-sized periods, which a contended USB bus
          cannot refill in time → xruns → crackle/dropouts. When enabled, a
          dedicated WirePlumber rule matches only `alsa_*.usb-*` nodes (both
          playback and capture, since the capture node is often the graph
          driver) and pins the larger `usbPeriodSize`/`usbPeriodNum`/`usbHeadroom`
          values below. Internal and wired audio keep their low latency.
        '';
      };

      usbPeriodSize = mkOption {
        type = types.ints.positive;
        default = 1024;
        description = ''
          ALSA period size (frames) for USB audio nodes when
          `usbAudioStability` is enabled. ~21ms at 48kHz. Raise to 2048 if a
          USB interface behind a hub/switch still crackles.
        '';
      };

      usbPeriodNum = mkOption {
        type = types.ints.positive;
        default = 2;
        description = ''
          Number of ALSA periods to buffer for USB audio nodes when
          `usbAudioStability` is enabled. Keep at 2 (double-buffering): the
          total ALSA buffer is `usbPeriodSize * usbPeriodNum`, and when the
          interface runs as a graph *follower* PipeWire resyncs continuously
          if that buffer sits far above its delay target (~`usbPeriodSize +
          usbHeadroom`) — which silences output. Raise only alongside headroom.
        '';
      };

      usbHeadroom = mkOption {
        type = types.ints.unsigned;
        default = 1024;
        description = ''
          ALSA headroom (frames) for USB audio nodes when `usbAudioStability`
          is enabled. Absorbs scheduling/bus jitter. Keep roughly
          `usbHeadroom + usbPeriodSize` >= total buffer
          (`usbPeriodSize * usbPeriodNum`) to avoid follower resync storms.
        '';
      };

      remotePlaySinks = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Install PipeWire configs for sinks that feed Steam Remote Play's
          stream sink with real channel positions, for a streaming tool to run
          while a stream is live: /etc/steam-remote-play/stereo.conf (a
          plain downmix) and, with binauralSurround enabled, binaural.conf
          (the same HRTF as the desktop sink). Steam's own sink has none, so
          surround played straight into it keeps only the front pair.
        '';
      };

      binauralSurround = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Expose a virtual 7.1 sink that is binauralised to stereo with an
            HRTF convolution, for listening on headphones.

            Game engines pick their output layout from what the device
            advertises. On a two-channel interface they fold surround down
            themselves, and that fold routinely discards the rear bus — a
            source directly behind the player becomes near-inaudible. Offering
            a 7.1 sink makes the engine render discrete surround instead, and
            the SOFA spatializer below turns each speaker position into a real
            binaural cue rather than a flat downmix.

            Costs one convolution per channel; negligible on a desktop CPU.
          '';
        };

        hrirFile = mkOption {
          type = types.path;
          default = "${pkgs.libmysofa}/share/libmysofa/MIT_KEMAR_normal_pinna.sofa";
          defaultText = literalExpression ''"''${pkgs.libmysofa}/share/libmysofa/MIT_KEMAR_normal_pinna.sofa"'';
          description = ''
            SOFA file holding the head-related impulse responses. The default
            is the MIT KEMAR dummy-head set shipped with libmysofa. HRIRs are
            not personalised, so front/back and left/right imaging accuracy
            varies between listeners; `default.sofa` in the same directory is
            the alternative to try.
          '';
        };

        outputNode = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "alsa_output.usb-Focusrite_Scarlett_2i2_4th_Gen_S2R68MK3712AC3-00.pro-output-0";
          description = ''
            `node.name` of the sink the binaural output is fed into. Pin this
            to the physical output. Leaving it null lets the node follow the
            default sink, which loops if this sink is itself made the default
            (directly, or via an effects sink such as EasyEffects that follows
            the default in turn).
          '';
        };

        sinkName = mkOption {
          type = types.str;
          default = "effect_input.binaural71";
          description = "`node.name` of the virtual 7.1 sink.";
        };

        makeDefault = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Rank this sink above the hardware outputs so it is chosen as the
            default, which is what makes games see 7.1 without a per-game
            `PULSE_SINK` override. Everything else gets binauralised through
            the front pair too, colouring music and video — that is inherent
            to routing all output through an HRTF, not a fault.

            Only affects automatic selection. A sink previously chosen by hand
            is recorded in WirePlumber's `default-nodes` state and still wins;
            pick this one once in the audio settings to clear that.
          '';
        };

        description = mkOption {
          type = types.str;
          default = "Binaural Surround 7.1";
          description = "Human-readable name shown in audio device pickers.";
        };

        outputGain = mkOption {
          type = types.float;
          default = 1.0;
          example = 2.24;
          description = ''
            Linear makeup gain applied after the compensation EQ (2.24 is
            +7 dB). A fitted EQ is mostly cuts, so the chain ends up quieter
            than the unprocessed signal; this brings it back. Linear rather
            than dB because Nix has no power function to convert. Too much
            clips at the output device, since nothing limits the chain.
          '';
        };

        compensationEq = mkOption {
          type = types.listOf (types.submodule {
            options = {
              type = mkOption {
                type = types.enum [ "bq_lowshelf" "bq_peaking" "bq_highshelf" ];
                description = "Biquad filter type.";
              };
              freq = mkOption {
                type = types.int;
                description = "Centre (peaking) or corner (shelf) frequency in Hz.";
              };
              q = mkOption {
                type = types.float;
                default = 1.0;
                description = "Filter Q.";
              };
              gain = mkOption {
                type = types.float;
                description = "Gain in dB. Negative cuts.";
              };
            };
          });
          default = binauralSurroundDefaults.compensationEq;
          description = ''
            Biquad filters applied to the binaural output, in order, to undo the
            HRIR's own colouration.

            An HRIR carries the dummy head's pinna and ear-canal response. On
            headphones that response is applied a second time by your own ears,
            so the raw chain has a large presence-region peak — measured here at
            +19 dB around 2.5 kHz with the bass 6 dB down, which sounds harsh
            and thin. Real virtual-surround products fix this with a headphone
            compensation stage; this is that stage.

            The values are specific to the HRIR, the headphones and the output
            device, so they must be measured rather than copied. Method: play a
            fixed noise file into a dedicated null sink, one channel at a time,
            capture its monitor, and compare each channel's spectrum linearly
            against the source. Fit the bank to the inverse of the average, then
            iterate with damping until the residual stops falling. Never FFT a
            time-domain magnitude such as `sqrt(L^2+R^2)` — it is not a spectrum
            and will invent a plausible, wrong answer.
          '';
        };

        angles = mkOption {
          type = types.attrsOf types.int;
          default = binauralSurroundDefaults.angles;
          description = ''
            Azimuth in degrees for each of the eight speaker positions.
            Measured counter-clockwise from straight ahead, so 90 is hard left
            and 270 is hard right. LFE is non-directional and conventionally
            sits at 0.
          '';
        };
      };
    };

    niriVirtualOutputs = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Build niri from the fork with the rebased QaidVoid `feat/virtual`
        work (the niri-virtual flake input), adding
        `niri msg create-virtual-output` and a `virtual` output kind.
        Off by default: this patches the compositor that runs the login
        session, and must only be flipped on after nested validation
        (see docs/superpowers/specs/2026-08-25-niri-virtual-output-streaming-design.md
        §5b). Flip back to false to instantly revert to unpatched upstream
        niri if a rebase or the patched build goes bad.
      '';
    };

    gaming = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable gaming packages and configurations (Steam, GameMode, etc.)";
      };

      gpuVendor = mkOption {
        type = types.enum [ "amd" "nvidia" "intel" "auto" ];
        default = "auto";
        description = ''
          Primary GPU vendor for gaming optimizations.
          Set to "auto" to auto-detect, or specify "amd", "nvidia", or "intel" for vendor-specific optimizations.
        '';
      };

      cpuTopology = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = ''
          Override Wine CPU topology detection in format "physical:logical".
          Examples: "8:16" for 8 cores/16 threads, "6:12" for 6 cores/12 threads.
          Set to null to let Wine auto-detect.
        '';
      };

      enableDxvkStateCache = mkOption {
        type = types.bool;
        default = true;
        description = "Enable DXVK state cache for faster shader compilation";
      };

      enableVkd3dShaderCache = mkOption {
        type = types.bool;
        default = true;
        description = "Enable VKD3D-Proton shader cache for D3D12 games";
      };

      dxvkHud = mkOption {
        type = types.str;
        default = "0";
        description = ''
          DXVK HUD overlay settings.
          "0" = disabled, "fps" = show FPS, "compiler" = show shader compilation, "full" = all info.
        '';
      };

      enableLargeAddressAware = mkOption {
        type = types.bool;
        default = true;
        description = "Enable large address aware for 32-bit Windows games (allows >2GB RAM usage)";
      };

      enableZelda64Recomp = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Install zelda64recomp, the native Majora's Mask port produced by
          static recompilation.

          Off by default because the build is not self-contained: nixpkgs
          recompiles the game code into the binary, so a US rev1 dump must
          already be in the Nix store or the build fails outright. Declare
          the dump under `roms` with hash
          sha256-77E2WzrjYmBFFMD5oaLRH13IaIulvmYKN96/XjvkPys= and file name
          mm.us.rev1.rom.z64, run `fetch-rom` for it, and only then enable
          this and rebuild.

          Leaving it false keeps hosts buildable in CI, where no ROM exists.
        '';
      };

      roms = mkOption {
        default = { };
        example = literalExpression ''
          {
            majoras-mask = {
              fileName = "mm.us.rev1.rom.z64";
              hash = "sha256-77E2WzrjYmBFFMD5oaLRH13IaIulvmYKN96/XjvkPys=";
              s3Uri = "s3://my-bucket/roms/mm.us.rev1.rom.z64";
            };
          }
        '';
        description = ''
          Cartridge dumps kept in your own S3 bucket, keyed by a short handle.

          Each entry gets a Nix store GC root, so a dump survives
          nix-collect-garbage even though nothing in the system closure
          references it — packages built by static recompilation bake the game
          data in rather than pointing at the file.

          Declaring a ROM here does not fetch it. Run `fetch-rom <handle>` (or
          `fetch-rom --all`) to download and verify one. That has to happen
          before the rebuild that enables a package needing it, since such a
          package cannot build without its ROM already in the store.
        '';
        type = types.attrsOf (types.submodule ({ name, ... }: {
          options = {
            fileName = mkOption {
              type = types.str;
              default = name;
              description = ''
                Name the dump takes in the Nix store. Must match what the
                consuming package's requireFile asks for: the store path is
                derived from name and hash together, so a mismatch produces a
                path nothing looks for.
              '';
            };

            hash = mkOption {
              type = types.str;
              example = "sha256-77E2WzrjYmBFFMD5oaLRH13IaIulvmYKN96/XjvkPys=";
              description = "SRI hash of the dump, as the consuming package expects it.";
            };

            s3Uri = mkOption {
              type = types.str;
              example = "s3://my-bucket/roms/mm.us.rev1.rom.z64";
              description = "S3 URI to fetch the dump from.";
            };

            sets = mkOption {
              type = types.listOf types.str;
              default = [ ];
              example = [ "n64" "recomp" ];
              description = ''
                Groups this ROM belongs to, fetchable in bulk with
                `fetch-rom --set <name>`. Membership is declared per ROM so
                adding a cartridge needs one entry, not two.
              '';
            };
          };
        }));
      };

      romsAwsProfile = mkOption {
        type = types.str;
        default = "default";
        description = ''
          AWS profile `fetch-rom` authenticates with. Overridable per run via
          AWS_PROFILE.
        '';
      };

      steamExtraFlags = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "-pipewire" ];
        description = ''
          Extra flags passed to the Steam client on every launch, injected by
          the `steam` shim so that CLI launches, the desktop entry and
          steam:// handoffs all receive them.

          Wayland hosts need "-pipewire" for Remote Play screen capture; Steam
          does not detect Wayland and enable the PipeWire capture path on its
          own. Empty by default because the flags carry costs —
          "-cef-disable-gpu-compositing" in particular disables GPU
          acceleration in the Steam UI, and is only wanted where the XWayland
          CEF race actually appears.
        '';
      };

      steamFhsProfile = mkOption {
        type = types.lines;
        readOnly = true;
        default = ''
          export LD_LIBRARY_PATH=/run/opengl-driver/lib:${pkgs.libglvnd}/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
        '';
        description = ''
          Shell snippet for the Steam FHS environment's `extraProfile`. Steam
          preloads gameoverlayrenderer.so into every game launch; it needs
          libGL.so.1 with only $ORIGIN as RUNPATH, so nix-built processes in
          the launch chain (the steam-command-runner gamescope shim) abort
          before main with "libGL.so.1: cannot open shared object file" (exit
          127) unless libGL is on LD_LIBRARY_PATH. The driver directory only
          has libGL.so.1 with some drivers (not Mesa, which ships just
          libGLX_mesa), so libglvnd's own directory is listed after it.

          Applied to `programs.steam.package` by default. A host that
          overrides the package must pass this as `extraProfile` itself.
        '';
      };

      steamFhsArgs = mkOption {
        type = types.raw;
        readOnly = true;
        default = steamFhsArgs;
        description = ''
          Function from a package set to the arguments `steam.override` needs
          for Steam's FHS sandbox: the capability-tolerant bubblewrap,
          `--cap-add ALL`, `BWRAP` for pressure-vessel and `steamFhsProfile`.
          Applied to `programs.steam.package` by default. A host that
          overrides the package passes this through, so it keeps one
          definition:

              steamPkgs.steam.override (steamFhsArgs steamPkgs // { ... })
        '';
      };

      shaderCacheBasePath = mkOption {
        type = types.str;
        default = "\${HOME}/.cache";
        description = ''
          Base directory for shader caches (DXVK, VKD3D, etc.).
          Default: "\${HOME}/.cache" (stored in user home directory)

          For better performance on expendable storage, you can set this to a mount
          with aggressive options like barrier=0 and data=writeback, since shader
          caches can be safely rebuilt if corrupted.
        '';
      };

      gpuDevice = mkOption {
        type = types.int;
        default = 0;
        description = ''
          DRM device number for the primary gaming GPU (/sys/class/drm/cardN).
          - 0: Usually integrated GPU or primary GPU
          - 1: Usually discrete GPU on laptops with hybrid graphics
          Check /sys/class/drm/ to identify your GPU device number.
        '';
      };

      protonRunners = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Replace the nix-pinned Proton-GE with a launch-time updater.

            A `steam` wrapper (placed at higher PATH priority than the Steam
            package via `lib.hiPrio`, so both the CLI and the desktop launcher
            route through it) downloads the latest release of each configured
            runner into Steam's compatibilitytools.d in parallel, blocks until
            every download finishes, then execs the real Steam. Steam does not
            re-scan compat tools after launch, so the update must complete
            first.

            The updater is idempotent: it queries each repo's latest release
            tag and skips the download when the installed tag already matches.
            Failures are non-fatal — the previously installed runner is kept
            and Steam still launches.

            Only takes effect when `gaming.enable` is also true. When enabled,
            the nix-pinned `proton-ge-bin` is dropped from
            `programs.steam.extraCompatPackages` (the updater owns Proton-GE).

            Note: hosts that autostart Steam by full store path (e.g. the Steam
            Deck's jovian Gaming Mode service) bypass the PATH wrapper; only
            launches that resolve `steam` via PATH are intercepted.
          '';
        };

        runners = mkOption {
          default = [
            {
              name = "GE-Proton";
              repo = "GloriousEggroll/proton-ge-custom";
              assetRegex = "\\.tar\\.gz$";
            }
            {
              name = "proton-cachyos";
              repo = "CachyOS/proton-cachyos";
              # Generic x86_64 build. The release also ships a `_v3.tar.xz`
              # (x86-64-v3 optimised) and an `arm64.tar.xz`; this regex matches
              # only the baseline x86_64 asset. For a v3-capable CPU swap to
              # "-x86_64_v3\\.tar\\.xz$"; on aarch64 use "-arm64\\.tar\\.xz$".
              assetRegex = "-x86_64\\.tar\\.xz$";
            }
          ];
          description = ''
            Proton runners to keep up to date. Each is fetched from the named
            GitHub repo's latest release; `assetRegex` (an Oniguruma regex,
            matched against asset file names) must select exactly one release
            asset to download and install.
          '';
          type = types.listOf (types.submodule {
            options = {
              name = mkOption {
                type = types.str;
                description = ''
                  Stable identifier for this runner, used as the on-disk update
                  marker name. Independent of the extracted directory name.
                '';
              };
              repo = mkOption {
                type = types.str;
                description = "GitHub owner/repo publishing the runner releases.";
              };
              assetRegex = mkOption {
                type = types.str;
                description = ''
                  Regex matching exactly one asset name in the latest release.
                  The first match (by GitHub's asset order) is downloaded.

                  Each runner is serialized to the updater as a
                  pipe-delimited `name|repo|assetRegex` record, so this value
                  must not contain a literal `|` or a newline — regex
                  alternation cannot be expressed here. To match one of
                  several asset shapes, anchor a single pattern (a character
                  class like `[.](tgz)$` works) or add a separate runner entry
                  per shape.
                '';
              };
            };
          });
        };
      };
    };

    lsfg = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Lossless Scaling Frame Generation support";
      };
    };

    cosmic = {
      enable = mkOption {
        type = types.bool;
        default = false;
        description = "Enable COSMIC desktop environment";
      };
    };

    printing = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable printing support with CUPS and HP printer drivers";
      };
    };

    network = {
      cakeMode = mkOption {
        type = types.enum [ "diffserv4" "besteffort" "plain" ];
        default = "diffserv4";
        description = ''
          CAKE qdisc scheduling mode applied on interface bring-up.
          - "diffserv4": DSCP-based 4-tin prioritisation (voice > video > best-effort > bulk).
            Good for laptops where latency-sensitive traffic (calls) must coexist with bulk downloads.
          - "besteffort": Single-tin per-flow fairness without priority classification.
            Good for desktops where maximum bulk throughput is preferred.
          - "plain": Bare CAKE with no extra keyword — equivalent to besteffort but explicitly minimal.
        '';
      };
    };

    wifi = {
      optimizeForLowLatency = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Optimize WiFi settings for low latency use cases (gaming, VoIP, real-time communication).
          This disables power save, enables aggressive roaming, and prefers 5GHz/6GHz bands.
        '';
      };

      roamThreshold = mkOption {
        type = types.int;
        default = -70;
        description = ''
          RSSI threshold (in dBm) for roaming on 2.4GHz networks.
          Lower values (e.g., -80) = more aggressive roaming.
          Higher values (e.g., -60) = less aggressive roaming.
          Range: -100 to 1
        '';
      };

      roamThreshold5G = mkOption {
        type = types.int;
        default = -76;
        description = ''
          RSSI threshold (in dBm) for roaming on 5GHz networks.
          Lower values (e.g., -85) = more aggressive roaming.
          Higher values (e.g., -70) = less aggressive roaming.
          Range: -100 to 1
        '';
      };

      bandModifier5GHz = mkOption {
        type = types.float;
        default = 1.0;
        description = ''
          Modifier for 5GHz band preference in network ranking.
          Values > 1.0 prefer 5GHz over 2.4GHz (e.g., 1.5 gives 50% bonus).
          Values < 1.0 penalize 5GHz.
          Set to 0.0 to disable 5GHz entirely.
        '';
      };

      bandModifier6GHz = mkOption {
        type = types.float;
        default = 1.0;
        description = ''
          Modifier for 6GHz band preference in network ranking.
          Values > 1.0 prefer 6GHz (e.g., 1.5 gives 50% bonus).
          Set to 0.0 to disable 6GHz entirely.
        '';
      };
    };

    bluetooth = {
      optimizeForLowLatency = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Optimize Bluetooth settings for low latency use cases (gaming, VoIP, real-time communication).
          This enables fast connectable mode, optimizes connection intervals, and configures
          high-quality audio codecs.
        '';
      };

      enableFastConnectable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Enable Fast Connectable mode for adapters that support it.
          Allows other devices to connect faster at the cost of increased power consumption.
          Requires kernel 4.1+. Default: true.
        '';
      };

      reconnectAttempts = mkOption {
        type = types.int;
        default = 7;
        description = ''
          Number of attempts to reconnect after a link is lost.
          Set to 0 to disable reconnection feature.
          Default: 7.
        '';
      };

      reconnectIntervals = mkOption {
        type = types.listOf types.int;
        default = [ 1 2 4 8 16 32 64 ];
        description = ''
          Intervals in seconds between reconnection attempts.
          If reconnectAttempts is larger than this list, the last interval is repeated.
          Default: [ 1 2 4 8 16 32 64 ] (exponential backoff).
        '';
      };

      audioCodecPriority = mkOption {
        type = types.listOf types.str;
        default = [ "ldac" "aptx_hd" "aptx" "aac" "sbc_xq" "sbc" ];
        description = ''
          Priority order for Bluetooth audio codecs.
          Higher quality codecs should be listed first.
          Available codecs: ldac, aptx_hd, aptx, aac, sbc_xq, sbc, faststream, lc3.
          Default: [ "ldac" "aptx_hd" "aptx" "aac" "sbc_xq" "sbc" ].
        '';
      };

      ldacQuality = mkOption {
        type = types.enum [ "auto" "hq" "sq" "mq" ];
        default = "auto";
        description = ''
          LDAC codec quality setting:
          - auto: Automatic quality selection based on connection quality
          - hq: High Quality (990 kbps, best quality, highest latency)
          - sq: Standard Quality (660 kbps, balanced)
          - mq: Mobile Quality (330 kbps, lower latency)
          Default: auto.
        '';
      };

      defaultSampleRate = mkOption {
        type = types.int;
        default = 48000;
        description = ''
          Default sample rate for Bluetooth audio in Hz.
          Common values: 44100, 48000, 96000.
          Higher values may improve quality but increase latency.
          Default: 48000.
        '';
      };
    };
  };

  config = mkIf cfg.enable {
    modules.kernelTuning.profiles = [ "hardened-workstation" "desktop" ];

    home-manager = mkIf (config ? home-manager) {
      sharedModules =
        optionals cfg.rustBuildCache.enable [
          inputs.self.homeModules.rust-build-cache
          { modules.rustBuildCache.enable = mkDefault true; }
        ]
        ++ optionals cfg.antigravityCli.enable [
          inputs.self.homeModules.antigravity-cli
          { modules.antigravityCli.enable = mkDefault true; }
        ];
    };

    assertions = [
      {
        assertion = config.hardware.graphics.package.stdenv.cc.libc.version == pkgs.stdenv.cc.libc.version;
        message = ''
          hardware.graphics.package is built against glibc ${config.hardware.graphics.package.stdenv.cc.libc.version}, but the system's is ${pkgs.stdenv.cc.libc.version}.
          Every system-built GUI process (niri, cage, electron apps) dlopen()s it,
          and a lower-glibc process cannot load a higher-glibc mesa.
        '';
      }
      {
        assertion = cfg.pipewire.minQuantum == null || cfg.pipewire.minQuantum <= cfg.pipewire.quantum;
        message = "modules.desktop.pipewire.minQuantum (${toString cfg.pipewire.minQuantum}) must be <= quantum (${toString cfg.pipewire.quantum})";
      }
      {
        assertion = cfg.pipewire.maxQuantum == null || cfg.pipewire.maxQuantum >= cfg.pipewire.quantum;
        message = "modules.desktop.pipewire.maxQuantum (${toString cfg.pipewire.maxQuantum}) must be >= quantum (${toString cfg.pipewire.quantum})";
      }
      {
        assertion = cfg.wifi.roamThreshold >= -100 && cfg.wifi.roamThreshold <= 1;
        message = "modules.desktop.wifi.roamThreshold (${toString cfg.wifi.roamThreshold}) must be between -100 and 1 dBm";
      }
      {
        assertion = cfg.wifi.roamThreshold5G >= -100 && cfg.wifi.roamThreshold5G <= 1;
        message = "modules.desktop.wifi.roamThreshold5G (${toString cfg.wifi.roamThreshold5G}) must be between -100 and 1 dBm";
      }
    ];

    # Desktop and gaming kernel tuning lives in the modules.kernelTuning
    # "desktop" and "gaming" profiles (hosts add "gaming" themselves). Only
    # the zram-dependent value stays here.
    boot.kernel.sysctl = mkMerge [
      {
        # CAKE qdisc for per-flow fairness and DSCP-based traffic prioritisation
        "net.core.default_qdisc" = "cake";
      }
      (mkIf (cfg.gaming.enable && config.zramSwap.enable) {
        # zram swap is cheaper than refaulting file cache, so reclaim anon pages
        # first. 900 beats the base mkDefault (100); a host mkForce still wins.
        "vm.swappiness" = lib.mkOverride 900 150;
      })
    ];

    # Load ntsync kernel module for Wine/Proton NT synchronization primitives
    boot.kernelModules = (optionals cfg.gaming.enable [ "ntsync" ])
      ++ [ "sch_cake" ];

    # v4l2loopback lives in modules/virtual-cameras now, which also ships the
    # PipeWire -> loopback feeders that make the devices actually produce
    # frames. Two unfed loopbacks here were dead weight.

    # Cleanly disconnect WiFi before suspend to avoid stale AP sessions on resume
    powerManagement = mkIf cfg.power.cleanWifiOnSuspend {
      powerDownCommands = ''
        ${pkgs.networkmanager}/bin/nmcli networking off
      '';
      resumeCommands = ''
        ${pkgs.networkmanager}/bin/nmcli networking on
      '';
    };

    # soteria is the DE-agnostic polkit agent this module installs for the
    # wlroots/niri sessions. Plasma ships its own (polkit-kde-agent) and wins
    # the race, leaving soteria to die on
    #
    #   org.freedesktop.PolicyKit1.Error.Failed: An authentication agent
    #   already exists for the given subject
    #
    # and then hit its start limit. Skip it inside Plasma. Negative match for
    # the same reason as the home-manager side (see
    # home/programs/linux-only/session-gate.nix): Plasma exports the variable
    # early and reliably, whereas niri imports it in a way that races
    # graphical-session.target, so an unset value must still start the agent.
    systemd.user.services.polkit-soteria.unitConfig.ConditionEnvironment =
      "!XDG_CURRENT_DESKTOP=KDE";

    # Desktop-specific suspend and hibernate configuration
    systemd.sleep.settings.Sleep = {
      # Desktop/laptop specific hibernate timing
      # Delay before hibernating when using suspend-then-hibernate mode
      HibernateDelaySec = cfg.power.hibernateDelaySec;

      # Fallback estimation if battery monitoring unavailable
      SuspendEstimationSec = toString cfg.power.suspendEstimationSec;
    };

    # GameMode's end hook used to write `CPUQuota=` here, persistently,
    # which overrode nix-daemon's declared cap from then on. It now sets the
    # quota with --runtime; this clears the file the old hook left behind.
    # An activation script runs before switch-to-configuration reloads
    # systemd, so the declared cap is back from this switch on. Not behind
    # gaming.enable: a host that turns gaming off still has the stale file.
    system.activationScripts.gamemodeStaleNixDaemonQuota = ''
      rm -f /etc/systemd/system.control/nix-daemon.service.d/50-CPUQuota.conf
    '';

    # nix-daemon-cap's holder directory. GameMode's hooks run as the user, so
    # the gamemode group may write it (sticky, so no one removes another's
    # holder). Not world-writable: the root-run SteamVR watcher applies the
    # lowest quota held, so anyone who can add a holder sets nix-daemon's cap.
    # modules/vr declares the same entry for root alone.
    systemd.tmpfiles.settings."10-nix-daemon-cap"."/run/nix-daemon-cap".d = mkIf cfg.gaming.enable {
      mode = "1770";
      user = "root";
      group = "gamemode";
    };

    # Create shader cache directories automatically
    systemd.tmpfiles.rules = mkIf cfg.gaming.enable ([
      "d ${cfg.gaming.shaderCacheBasePath} 0755 - - -"
      "d ${cfg.gaming.shaderCacheBasePath}/dxvk 0755 - - -"
      "d ${cfg.gaming.shaderCacheBasePath}/vkd3d 0755 - - -"
      "d ${cfg.gaming.shaderCacheBasePath}/nvidia 0755 - - -"
      "d ${cfg.gaming.shaderCacheBasePath}/steam 0755 - - -"
    ]
    # Any symlink under /nix/var/nix/gcroots is a GC root, so this keeps every
    # declared dump alive declaratively. None are reachable from the system
    # closure — recompiled binaries bake the game data in rather than
    # referencing the path — so without roots here the next nixpkgs bump would
    # rebuild a recomp package and fail on a ROM the GC had already collected.
    # Roots for dumps not fetched yet are dangling symlinks, which is harmless.
    ++ (mapAttrsToList
      (_: rom: "L+ /nix/var/nix/gcroots/${rom.fileName} - - - - ${romStorePath rom}")
      cfg.gaming.roms));

    services.logind = {
      settings = {
        Login = {
          # Lid switch behavior configuration for laptops
          HandleLidSwitch = cfg.power.handleLidSwitch;
          HandleLidSwitchExternalPower = cfg.power.handleLidSwitchExternalPower;
          HandleLidSwitchDocked = cfg.power.handleLidSwitchDocked;

          # Reduce time before considering idle for better responsiveness
          IdleAction = "ignore";
          IdleActionSec = "30min";

          # Handle power key press (short press = suspend-then-hibernate, long press = poweroff)
          HandlePowerKey = "suspend-then-hibernate";
          HandlePowerKeyLongPress = "poweroff";

          # Handle suspend key
          HandleSuspendKey = "suspend";

          # Handle hibernate key
          HandleHibernateKey = "hibernate";
        };
      };
    };

    environment = {
      # pathsToLink = [ "/share/wallpapers" ]; # TODO: re-enable after wallpapers relocated from LFS
      systemPackages = with pkgs; [
        # unstable.winboat
        bluetooth-connect
        deepfilternet
        dmidecode
        file-roller
        hicolor-icon-theme
        # vainfo for debugging VA-API; match the unstable libva/mesa stack
        # in hardware.graphics so it reports the same driver ABI.
        unstable.libva-utils
        lock-session
        millisecond
        nethogs

        oxker
        pciutils
        playerctl
        popsicle
        portaudio
        posting
        powertop
        unstable.signal-desktop
        shortwave
        suspendScripts
        television
        # cobang's python-zbar dep: nixpkgs' derivation pname "python-zbar"
        # doesn't match the built wheel's dist-info name "zbar", so
        # pythonMetadataCheckPhase always fails on python3.14. Disable it.
        (unstable.cobang.override {
          python3Packages = unstable.python3Packages.overrideScope (
            _final: prev: {
              python-zbar = prev.python-zbar.overrideAttrs (_: {
                dontCheckPythonMetadata = true;
              });
            }
          );
        })
        unstable.devenv
        unstable.github-copilot-cli
        unstable.mission-center
        unstable.nvtop
        unstable.opencode
        unstable.teamtype
        unzip
        # wallpapers # TODO: re-enable after wallpapers relocated from LFS
        wleave

        (python3.withPackages (python-pkgs: [
          python-pkgs.boto3
          python-pkgs.pandas
          python-pkgs.requests
          python-pkgs.sounddevice
          python-pkgs.soundfile
        ]))
      ]
      # x86_64-only extras — jellycli is marked broken on aarch64 in
      # nixpkgs, zoom-us upstream has no aarch64 build. Gate so this
      # module is reusable on Asahi.
      ++ (optionals pkgs.stdenv.hostPlatform.isx86_64 (with pkgs; [
        unstable.jellycli
        zoom-us
      ]))
      ++ (optionals cfg.antigravityCli.enable [ pkgs.unstable.antigravity-cli ])
      ++ (optionals cfg.gaming.enable (with pkgs; [
        boilr
        gamemode
        mangohud
        scopebuddy
        steamtinkerlaunch
        unstable.goverlay
        stable.heroic-unwrapped
        unstable.protonplus
        unstable.scx.full
        unstable.umu-launcher
      ]))
      # Native Majora's Mask port (static recompilation, RT64 renderer). Kept
      # out of the block above because the build needs a ROM dump already in
      # the store — see the enableZelda64Recomp option description.
      ++ (optionals (cfg.gaming.enable && cfg.gaming.enableZelda64Recomp) [
        pkgs.unstable.zelda64recomp
      ])
      # Deliberately not gated on the packages that consume these ROMs: a dump
      # has to reach the store before the rebuild that enables its package, so
      # the fetcher must already be on PATH by then.
      ++ (optionals (cfg.gaming.enable && cfg.gaming.roms != { }) [
        fetchRom
      ])
      ++ (optionals cfg.lsfg.enable [
        pkgs.lsfg-vk-ui
      ])
      ++ (optionals cfg.printing.enable [
        pkgs.hplipWithPlugin
      ])
      # `steam` shim that updates Proton runners before launch. hiPrio so it
      # shadows the Steam package's own bin/steam in the system profile.
      ++ (optionals protonRunnersActive [
        (lib.hiPrio steamWithRunnerUpdate)
      ]);

      variables = mkMerge [
        {
          # NIXOS_OZONE_WL = "1";
          ZK_NOTEBOOK_DIR = "\${HOME}/git/zettelkasten";

          AMD_VULKAN_ICD = "RADV";
          # ENABLE_GAMESCOPE_WSI = "1";                 # Enable Gamescope WSI layer
          RADV_BUILD_ID_OVERRIDE = "0";               # Disable build ID for shader cache
          RADV_PERFTEST = "sam,dccmsaa,nircache,nggc";
          mesa_glthread = "true";                     # Enable Mesa GL threading
          vblank_mode = "0";                          # Disable VSync at driver level

          # ntsync - NT synchronization primitives for improved Wine/Proton performance
          # Requires kernel 6.10+ with CONFIG_NTSYNC=y and /dev/ntsync device
          WINEFSYNC = "1";                            # Enable ntsync for Wine/Proton
        }
        (mkIf cfg.gaming.enable {
          # Esync/Fsync optimizations (work alongside ntsync)
          WINEESYNC = "1";                            # Enable esync as fallback
          PROTON_NO_ESYNC = "0";                      # Ensure esync is not disabled
          PROTON_NO_FSYNC = "0";                      # Ensure fsync is not disabled
        })
        (mkIf (cfg.gaming.enable && cfg.gaming.enableDxvkStateCache) {
          # DXVK optimizations for Vulkan-based D3D9/10/11 translation
          DXVK_HUD = cfg.gaming.dxvkHud;
          DXVK_STATE_CACHE_PATH = "${cfg.gaming.shaderCacheBasePath}/dxvk";
          DXVK_LOG_LEVEL = "warn";
        })
        (mkIf (cfg.gaming.enable && cfg.gaming.enableVkd3dShaderCache) {
          # VKD3D-Proton optimizations for D3D12 -> Vulkan translation
          VKD3D_CONFIG = "dxr11,dxr";                 # Enable DXR (DirectX Raytracing)
          VKD3D_SHADER_CACHE_PATH = "${cfg.gaming.shaderCacheBasePath}/vkd3d";
        })
        (mkIf (cfg.gaming.enable && cfg.gaming.cpuTopology != null) {
          # Override Wine CPU topology detection
          WINE_CPU_TOPOLOGY = cfg.gaming.cpuTopology;
        })
        (mkIf (cfg.gaming.enable && cfg.gaming.enableLargeAddressAware) {
          # Enable large address aware for 32-bit games
          PROTON_FORCE_LARGE_ADDRESS_AWARE = "1";
        })
        (mkIf (cfg.gaming.enable && cfg.gaming.gpuVendor == "amd") {
          # AMD-specific optimizations
          PROTON_ENABLE_NVAPI = "0";                  # Disable NVIDIA API
          PROTON_HIDE_NVIDIA_GPU = "1";               # Hide NVIDIA GPU detection
        })
        (mkIf (cfg.gaming.enable && cfg.gaming.gpuVendor == "nvidia") {
          # NVIDIA-specific optimizations
          PROTON_ENABLE_NVAPI = "1";                  # Enable NVIDIA API
          __GL_SHADER_DISK_CACHE = "1";               # Enable NVIDIA shader cache
          __GL_SHADER_DISK_CACHE_PATH = "${cfg.gaming.shaderCacheBasePath}/nvidia";
        })
        (mkIf cfg.lsfg.enable {
          LSFG_DLL_PATH = "\${HOME}/.local/share/Steam/steamapps/common/Lossless\ Scaling/Lossless.dll";
        })
      ];
    };

    nixpkgs.overlays = mkMerge [
      (mkIf cfg.logitech.enable [ outputs.overlays.solaar-pro-x3-superstrike ])
      (mkIf cfg.rustBuildCache.enable [ outputs.overlays.sccache-rust-basedirs ])
      [ outputs.overlays.deepfilternet-latency-ratchet ]
      [ outputs.overlays.easyeffects-dpdfnet ]
    ];

    hardware = {
      ksm.enable = true;

      logitech.wireless.enable = mkIf cfg.logitech.enable true;

      bluetooth.settings = mkMerge [
        # Base Bluetooth settings - always enabled when desktop module is active
        {
          General = {
            ControllerMode = "dual";  # Both BR/EDR and LE
            FastConnectable = cfg.bluetooth.enableFastConnectable;
            JustWorksRepairing = "always";  # Allow re-pairing without user confirmation
            MultiProfile = "multiple";  # Support multiple profiles and devices
          };

          Policy = {
            ReconnectAttempts = cfg.bluetooth.reconnectAttempts;
            ReconnectIntervals = builtins.concatStringsSep "," (map toString cfg.bluetooth.reconnectIntervals);
            AutoEnable = true;  # Auto-enable Bluetooth adapters
          };
        }

        # Low-latency optimizations for gaming, VoIP, and real-time communication
        (mkIf cfg.bluetooth.optimizeForLowLatency {
          General = {
            # Reduce discoverable timeout for security
            DiscoverableTimeout = 120;  # 2 minutes instead of default 3
          };

          LE = {
            # Optimize Low Energy connection parameters for lower latency
            MinConnectionInterval = 6;   # 7.5ms (6 * 1.25ms)
            MaxConnectionInterval = 12;  # 15ms (12 * 1.25ms)
            ConnectionLatency = 0;       # No latency tolerance
            ConnectionSupervisionTimeout = 200;  # 2 seconds
          };

          GATT = {
            # Optimize GATT for better performance
            Cache = "always";  # Enable attribute caching
            ExchangeMTU = 517;  # Maximum MTU for better throughput
          };
        })
      ];

      graphics = {
        enable = true;
        # Unstable Mesa for better RDNA 4 support, built on the system glibc.
        package = mesaOnSystemLibc pkgs.callPackage;

        # VA-API hardware video acceleration.
        # mesa's radeonsi VAAPI driver exports a versioned
        # __vaDriverInit_<libva major.minor> symbol (1.23 for mesa 26.x), so the
        # libva runtime must be at least that new or VAAPI silently disappears
        # (e.g. OBS shows no hardware encoders). The system's libva is 2.23
        # (1.23) and is the one mesa is built against above.
        extraPackages = with pkgs; [
          libva
          libva-utils
          libva-vdpau-driver
        ];
      }
      # 32-bit graphics stack is x86-only; pkgsi686Linux throws on
      # aarch64. Gate so this module can be reused on Asahi hosts.
      // (lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 {
        package32 = mesaOnSystemLibc pkgs.pkgsi686Linux.callPackage;
        extraPackages32 = with pkgs.pkgsi686Linux; [
          libva
          libva-vdpau-driver
        ];
      });
    };

    # GameMode runs gpuclockctl/cpugovctl through pkexec. Its polkit rule only
    # skips the password for the gamemode group; outside it every game start
    # and end pops an "Authentication Required" dialog and the GPU tweak fails.
    users.users.${username}.extraGroups = mkIf cfg.gaming.enable [ "gamemode" ];

    # Restart a gamemoded left running from before this switch; see
    # gamemodeRestartStale.
    system.userActivationScripts.gamemodeRestartStale = mkIf cfg.gaming.enable ''
      if [ "$(id -un)" = ${lib.escapeShellArg username} ]; then
        ${lib.getExe gamemodeRestartStale} || true
      fi
    '';

    programs = {
      zsh.enable = true;

      # AppImages link against the generic /lib64 loader, which NixOS lacks.
      # binfmt routes `./Foo.AppImage` through appimage-run's FHS env, so
      # downloaded AppImages start directly instead of failing with stub-ld.
      appimage = {
        enable = true;
        binfmt = true;
      };

      # Solaar GUI for Logitech receivers (was hardware.logitech.wireless.enableGraphical).
      solaar.enable = mkIf cfg.logitech.enable true;

      gamemode = mkIf cfg.gaming.enable {
        enable = true;
        settings = mkMerge [
          {
            general = {
              reaper_freq = 5;
              defaultgov = "powersave";
              desiredgov = "performance";
              igpu_desiredgov = "powersave";
              igpu_power_threshold = "0.3";
              softrealtime = "auto";
              renice = 10;
              ioprio = 0;
              inhibit_screensaver = 1;
              disable_splitlock = 1;
            };

            cpu = {
              pin_cores = "yes";
            };

            custom = {
              # Throttle nix-daemon to 80% CPU when gaming, restore when done.
              # See gamemodeStartHook for why these are script paths.
              start = "${gamemodeStartHook}";
              end = "${gamemodeEndHook}";
            };
          }

          (mkIf (cfg.gaming.gpuVendor == "amd") {
            gpu = {
              apply_gpu_optimisations = "accept-responsibility";
              gpu_device = cfg.gaming.gpuDevice;
              amd_performance_level = "high";
            };
          })

          (mkIf (cfg.gaming.gpuVendor == "nvidia") {
            gpu = {
              apply_gpu_optimisations = "accept-responsibility";
              gpu_device = cfg.gaming.gpuDevice;
              nv_powermizer_mode = 1;
            };
          })
        ];
      };

      steam = mkIf cfg.gaming.enable {
        enable = true;
        package = mkDefault (pkgs.steam.override (steamFhsArgs pkgs));
        # allowedTCPPorts/allowedUDPPorts are global, so this covers LAN and
        # tailnet alike. Auto-discovery is LAN broadcast only and doesn't
        # cross Tailscale — add tailnet hosts by IP/MagicDNS name manually in
        # the Steam Link app.
        remotePlay.openFirewall = true;
        dedicatedServer.openFirewall = true;

        # Steam Input mouse emulation (e.g. Steam Controller trackpad-as-mouse)
        # synthesizes input via the X11 XTEST path, which only reaches XWayland
        # surfaces — never native Wayland clients. extest preloads an
        # XTEST->uinput shim so emulated mouse works on Wayland compositors.
        # Requires the user in the "input" group to open /dev/uinput.
        extest.enable = true;
        # Steam Controller (2026) firmware updater dynamically loads
        # libhidapi-hidraw / libhidapi-libusb but Valve does not bundle them
        # yet, so the update fails with "Failed to update Steam Controller
        # firmware" inside the pressure-vessel sandbox. Workaround per
        # NixOS/nixpkgs#518150 — drop once Valve ships the fix upstream.
        extraPackages = with pkgs; [ hidapi ];
        # Proton-GE compat tool. Normally pulled from nixpkgs-unstable (25.11
        # lags a version or two behind). When the launch-time runner updater
        # (gaming.protonRunners) is active it owns Proton-GE imperatively, so
        # the nix-pinned package is dropped to avoid a duplicate stale entry.
        # Listed under Steam → Settings → Compatibility per game once active.
        extraCompatPackages =
          optionals (!protonRunnersActive) [ pkgs.unstable.proton-ge-bin ];
      };
    };

    networking = {
      # CAKE qdisc for per-flow fairness, applied on interface bring-up.
      # Mode is configurable via modules.desktop.network.cakeMode.
      networkmanager.dispatcherScripts = let
        cakeArgs = if cfg.network.cakeMode == "plain" then "" else " ${cfg.network.cakeMode}";
      in [
        {
          source = pkgs.writeText "cake-qdisc" ''
            if [ "$2" = "up" ]; then
              ${pkgs.iproute2}/bin/tc qdisc replace dev "$1" root cake${cakeArgs}
            fi
          '';
          type = "basic";
        }
      ];

      wireless.iwd.settings = mkMerge [
        # Base iwd settings - always enabled when desktop module is active
        {
          General = {
            EnableNetworkConfiguration = true;
          };

          DriverQuirks = {
            DefaultInterface = true;
          };

          Scan = {
            DisablePeriodicScan = false;
          };
        }

        # Low-latency optimizations for gaming, VoIP, and real-time communication
        (mkIf cfg.wifi.optimizeForLowLatency {
          General = {
            # More aggressive roaming for better connection quality
            RoamThreshold = cfg.wifi.roamThreshold;
            RoamThreshold5G = cfg.wifi.roamThreshold5G;
          };

          DriverQuirks = {
            # Disable power save to reduce latency
            PowerSaveDisable = "*";
          };

          Rank = {
            # Prefer 5GHz and 6GHz bands for lower latency
            BandModifier5GHz = cfg.wifi.bandModifier5GHz;
            BandModifier6GHz = cfg.wifi.bandModifier6GHz;
          };
        })
      ];
    };

    security = {
      polkit = {
        enable = true;
        extraConfig = ''
          polkit.addRule(function(action, subject) {
            if (
              subject.isInGroup("wheel") && (
                action.id == "org.freedesktop.login1.reboot" ||
                action.id == "org.freedesktop.login1.reboot-multiple-sessions" ||
                action.id == "org.freedesktop.login1.power-off" ||
                action.id == "org.freedesktop.login1.power-off-multiple-sessions" ||
                action.id == "org.freedesktop.login1.suspend" ||
                action.id == "org.freedesktop.login1.suspend-multiple-sessions" ||
                action.id == "org.freedesktop.login1.hibernate" ||
                action.id == "org.freedesktop.login1.hibernate-multiple-sessions"
              )
            ) {
              return polkit.Result.YES;
            }
          });
        '';
      };

      rtkit = {
        enable = true;
        args = [
          "--our-realtime-priority=89"
          "--max-realtime-priority=88"
        ];
      };

      # Direct RT privileges for audio group - bypasses RTKit for more reliable RT scheduling
      pam.loginLimits = [
        { domain = "@audio"; type = "-"; item = "rtprio"; value = "95"; }
        { domain = "@audio"; type = "-"; item = "nice"; value = "-20"; }
        { domain = "@audio"; type = "-"; item = "memlock"; value = "unlimited"; }
      ];

      soteria = {
        enable = true;
      };
    };

    services = {
      ananicy = {
        enable = mkDefault true;
        package = pkgs.ananicy-cpp;
        rulesProvider = pkgs.ananicy-rules-cachyos;

        # Custom rules for compilers and build tools to prevent stuttering during compilation
        extraRules = [
          # C/C++ compilers
          { name = "cc1"; type = "BG_CPUIO"; }
          { name = "cc1plus"; type = "BG_CPUIO"; }
          { name = "gcc"; type = "BG_CPUIO"; }
          { name = "g++"; type = "BG_CPUIO"; }
          { name = "clang"; type = "BG_CPUIO"; }
          { name = "clang++"; type = "BG_CPUIO"; }
          { name = "cpp"; type = "BG_CPUIO"; }

          # Rust
          { name = "rustc"; type = "BG_CPUIO"; }
          { name = "cargo"; type = "BG_CPUIO"; }
          { name = ".cargo-wrapped"; type = "BG_CPUIO"; }
          { name = "rust-analyzer"; type = "BG_CPUIO"; }
          { name = "rustfmt"; type = "BG_CPUIO"; }
          { name = "clippy-driver"; type = "BG_CPUIO"; }

          # Linkers
          { name = "ld"; type = "BG_CPUIO"; }
          { name = "ld.lld"; type = "BG_CPUIO"; }
          { name = "ld.gold"; type = "BG_CPUIO"; }
          { name = "ld.bfd"; type = "BG_CPUIO"; }
          { name = "lld"; type = "BG_CPUIO"; }
          { name = "mold"; type = "BG_CPUIO"; }
          { name = "collect2"; type = "BG_CPUIO"; }

          # Build tools
          { name = "make"; type = "BG_CPUIO"; }
          { name = "gmake"; type = "BG_CPUIO"; }
          { name = "ninja"; type = "BG_CPUIO"; }
          { name = "cmake"; type = "BG_CPUIO"; }
          { name = "meson"; type = "BG_CPUIO"; }

          # Assemblers and other tools
          { name = "as"; type = "BG_CPUIO"; }
          { name = "ar"; type = "BG_CPUIO"; }
          { name = "ranlib"; type = "BG_CPUIO"; }
          { name = "strip"; type = "BG_CPUIO"; }
          { name = "objcopy"; type = "BG_CPUIO"; }
          { name = "objdump"; type = "BG_CPUIO"; }

          # Go
          { name = "go"; type = "BG_CPUIO"; }
          { name = "gofmt"; type = "BG_CPUIO"; }

          # Other compilers/interpreters used in builds
          { name = "ghc"; type = "BG_CPUIO"; }
          { name = "javac"; type = "BG_CPUIO"; }
          { name = "kotlinc"; type = "BG_CPUIO"; }
          { name = "scalac"; type = "BG_CPUIO"; }
          { name = "zig"; type = "BG_CPUIO"; }

          # Nix daemon - keep builds deprioritized
          { name = "nix-daemon"; type = "BG_CPUIO"; }
          { name = "nix-build"; type = "BG_CPUIO"; }
          { name = "nix"; type = "BG_CPUIO"; }

          # Communication apps — real-time audio/video calls need low latency
          { name = "signal-desktop"; nice = -7; ioclass = "best-effort"; ionice = 0; latency_nice = -7; }
          { name = ".signal-desktop-wrapped"; nice = -7; ioclass = "best-effort"; ionice = 0; latency_nice = -7; }

          # Browsers — WebRTC calls (Element Call, etc.) run in-process
          { name = "firefox"; nice = -7; ioclass = "best-effort"; ionice = 0; latency_nice = -7; }
          { name = "firefox-bin"; nice = -7; ioclass = "best-effort"; ionice = 0; latency_nice = -7; }
          { name = ".firefox-wrapped"; nice = -7; ioclass = "best-effort"; ionice = 0; latency_nice = -7; }
          { name = "zen"; nice = -7; ioclass = "best-effort"; ionice = 0; latency_nice = -7; }
          { name = "zen-bin"; nice = -7; ioclass = "best-effort"; ionice = 0; latency_nice = -7; }
          { name = ".zen-wrapped"; nice = -7; ioclass = "best-effort"; ionice = 0; latency_nice = -7; }
          { name = "chromium"; nice = -7; ioclass = "best-effort"; ionice = 0; latency_nice = -7; }
          { name = "chrome"; nice = -7; ioclass = "best-effort"; ionice = 0; latency_nice = -7; }

          # Games and Wine/Proton - high priority
          { name = "wine-preloader"; nice = -5; ioclass = "realtime"; }
          { name = "wine64-preloader"; nice = -5; ioclass = "realtime"; }
          { name = "wineserver"; nice = -10; ioclass = "realtime"; }
          { name = "proton"; nice = -5; ioclass = "realtime"; }
          { name = "pressure-vessel"; nice = -5; }
          { name = "reaper"; nice = -5; }
          { name = "gamescope"; nice = -15; ioclass = "realtime"; }
          { name = "gamescope-wl"; nice = -15; ioclass = "realtime"; }
          { name = "steam"; nice = -5; }

          # VR runtime — latency-sensitive compositor-level processes
          { name = "wivrn-server"; nice = -15; ioclass = "realtime"; }
          { name = "monado-service"; nice = -15; ioclass = "realtime"; }
          { name = "wivrn-dashboard"; nice = -5; }

          # Compositor - high priority but not RT FIFO, as child processes
          # inherit SCHED_FIFO and browsers crash with SIGXCPU
          { name = "niri"; nice = -20; ioclass = "realtime"; }
        ];
      };

      cachix-watch-store = {
        cacheName = "ajenkins-public";
        cachixTokenFile = "${config.modules.base.impermanencePersistencePath}/cachix/authToken";
        compressionLevel = 5;
        enable = false;
        jobs = 4;
      };

      colord = {
        enable = mkDefault true;
      };

      desktopManager.cosmic = mkIf cfg.cosmic.enable {
        enable = true;
      };

      gvfs = {
        enable = mkDefault true;
      };

      tumbler = {
        enable = mkDefault true;
      };

      udisks2 = {
        enable = mkDefault true;
      };

      lsfg-vk = {
        enable = cfg.lsfg.enable;
        package = pkgs.lsfg-vk-ui;
      };

      pulseaudio = {
        enable = false;
      };

      pipewire = {
        alsa.enable = true;
        alsa.support32Bit = true;
        enable = true;
        # No jack.enable: it is deprecated (global LD_LIBRARY_PATH impurity).
        # JACK clients run through `pw-jack` from pipewire.jack instead; the
        # only one in this repo is Audacity (home/home-common.nix).
        pulse.enable = true;

        audio = {
          enable = true;
        };

        extraConfig = {
          pipewire = {
            "10-mlock" = {
              "context.properties" = {
                "mem.mlock-all" = true;
              };
            };
            "10-clock-rate" = {
              "context.properties" = {
                "default.clock.allowed-rates" = cfg.pipewire.allowedSampleRates;
              };
            };
            "99-quantum" = let
              quantum = cfg.pipewire.quantum;
              minQuantum = if cfg.pipewire.minQuantum != null then cfg.pipewire.minQuantum else quantum;
              maxQuantum = if cfg.pipewire.maxQuantum != null then cfg.pipewire.maxQuantum else quantum;
              quantumStr = builtins.toString quantum;
              minQuantumStr = builtins.toString minQuantum;
              maxQuantumStr = builtins.toString maxQuantum;
            in {
              "context.properties" = {
                "default.clock.quantum" = quantum;
                "default.clock.min-quantum" = minQuantum;
                "default.clock.max-quantum" = maxQuantum;
              };
              "pulse.properties" = {
                "pulse.min.req" = "${minQuantumStr}/48000";
                "pulse.default.req" = "${quantumStr}/48000";
                "pulse.max.req" = "${maxQuantumStr}/48000";
                "pulse.min.quantum" = "${minQuantumStr}/48000";
                "pulse.max.quantum" = "${maxQuantumStr}/48000";
              };
              "stream.properties" = {
                "node.latency" = "${quantumStr}/48000";
                "resample.quality" = cfg.pipewire.resampleQuality;
              };
            };
            "10-alsa-headroom" = {
              "context.properties" = {
                "api.alsa.headroom" = cfg.pipewire.alsaHeadroom;
              };
            };
          } // (lib.optionalAttrs cfg.pipewire.binauralSurround.enable (
            let
              bs = cfg.pipewire.binauralSurround;
            in {
              "99-binaural-surround" = {
                "context.modules" = [
                  (binauralChain {
                    sinkName = bs.sinkName;
                    outputName = "effect_output.binaural71";
                    description = bs.description;
                    captureExtra = lib.optionalAttrs bs.makeDefault {
                      # Above the ~1000 that ALSA sinks score, so automatic
                      # default selection lands here.
                      "priority.session" = 2000;
                    };
                    playbackExtra = lib.optionalAttrs (bs.outputNode != null) {
                        # `node.target` alone is only a hint — session policy
                        # re-targets it freely, and when this sink is the
                        # default that lands the output on whichever effects
                        # sink is chained in front of it, feeding the graph
                        # back into itself and suspending the hardware.
                        # `target.object` pins the link to the Scarlett
                        # specifically, which session policy keeps honouring
                        # on every relink -- including the first one. Not
                        # `node.dont-reconnect`: that also blocks the first
                        # link attempt, which always loses the race against
                        # WirePlumber's ALSA monitor (this module loads inside
                        # PipeWire core, before WirePlumber has even connected
                        # and created the Scarlett's node), so target
                        # resolution fails, dont-reconnect forbids retrying,
                        # and module-filter-chain tears the whole node down
                        # within about a second of creating it. Confirmed via
                        # `PIPEWIRE_DEBUG=3` on ali-desktop, 2026-09-14: "error:
                        # target not found" followed immediately by node
                        # destroy, every single boot.
                        "node.target" = bs.outputNode;
                        "target.object" = bs.outputNode;
                    };
                  })
                ];
              };
            }
          ));

          pipewire-pulse = {
            "10-mlock" = {
              "context.properties" = {
                "mem.mlock-all" = true;
              };
            };
          };
        };

        wireplumber = {
          enable = true;

          configPackages = let
            quantum = cfg.pipewire.quantum;
            minQuantum = if cfg.pipewire.minQuantum != null then cfg.pipewire.minQuantum else quantum;
          in [
            # Bluetooth codec configuration
            (pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/51-bluez-config.conf" ''
              monitor.bluez.properties = {
                bluez5.roles = [ a2dp_sink a2dp_source bap_sink bap_source hsp_hs hsp_ag hfp_hf hfp_ag ]
                bluez5.codecs = [ ${builtins.concatStringsSep " " cfg.bluetooth.audioCodecPriority} ]
                bluez5.default.rate = ${toString cfg.bluetooth.defaultSampleRate}
                bluez5.default.channels = 2
                bluez5.a2dp.ldac.quality = "${cfg.bluetooth.ldacQuality}"
                bluez5.enable-sbc-xq = true
                bluez5.enable-msbc = true
                bluez5.enable-hw-volume = true
                bluez5.hw-volume = [ hfp_hf hsp_hs a2dp_sink ]
              }

              monitor.bluez.rules = [
                {
                  matches = [
                    {
                      device.name = "~bluez_card.*"
                    }
                  ]
                  actions = {
                    update-props = {
                      api.bluez5.auto-connect = [ hfp_hf hsp_hs a2dp_sink ]
                      bluez5.auto-connect = true
                    }
                  }
                }
              ]
            '')
            # Written for every value: WirePlumber reads 0 as "never suspend",
            # and with no rule at all it falls back to its own 5 s default.
            (pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/51-suspend-on-idle.conf" ''
              monitor.alsa.rules = [
                {
                  matches = [
                    {
                      node.name = "~alsa_output.*"
                    }
                    {
                      node.name = "~alsa_input.*"
                    }
                  ]
                  actions = {
                    update-props = {
                      session.suspend-timeout-seconds = ${toString cfg.pipewire.suspendTimeoutSeconds}
                    }
                  }
                }
              ]
            '')
          ] ++ [
            # Per-device quantum/latency rules for optimal performance
            (pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/52-device-latency.conf" ''
              # Low-latency settings for wired ALSA audio devices
              monitor.alsa.rules = [
                {
                  matches = [
                    { node.name = "~alsa_output.*" }
                  ]
                  actions = {
                    update-props = {
                      # Aggressively seek lower quantum for wired audio
                      api.alsa.period-size = ${toString minQuantum}
                      api.alsa.headroom = ${toString cfg.pipewire.alsaHeadroom}
                      node.latency = "${toString minQuantum}/48000"
                    }
                  }
                }
              ]

              # Higher latency for Bluetooth to prevent dropouts
              monitor.bluez.rules = [
                {
                  matches = [
                    { node.name = "~bluez_output.*" }
                    { node.name = "~bluez_input.*" }
                  ]
                  actions = {
                    update-props = {
                      # Use higher quantum for Bluetooth stability
                      node.latency = "${toString quantum}/48000"
                      api.bluez5.a2dp.ldac.quality = "${cfg.bluetooth.ldacQuality}"
                    }
                  }
                }
              ]
            '')
          ] ++ (optionals (cfg.pipewire.forceStereoCards != [ ]) [
            (pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/53-force-stereo.conf" ''
              monitor.alsa.rules = [
                ${builtins.concatStringsSep "\n" (map (cardName: ''
                  {
                    matches = [
                      {
                        device.name = "${cardName}"
                      }
                    ]
                    actions = {
                      update-props = {
                        api.alsa.use-acp = true
                        device.profile = "output:analog-stereo+input:analog-stereo"
                      }
                    }
                  }
                '') cfg.pipewire.forceStereoCards)}
              ]
            '')
          ]) ++ (optionals (cfg.pipewire.channelPositions != { }) [
            # Give nodes that come up with positionless AUX channels (Pro Audio
            # profile) a real speaker layout, so clients that select their own
            # output layout see a plain stereo sink instead of an unmappable
            # device. Sorts after 54- so it wins over the generic USB rules.
            (pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/55-channel-positions.conf" ''
              monitor.alsa.rules = [
                ${builtins.concatStringsSep "\n" (lib.mapAttrsToList (nodeName: positions: ''
                  {
                    matches = [
                      {
                        node.name = "${nodeName}"
                      }
                    ]
                    actions = {
                      update-props = {
                        audio.position = [ ${builtins.concatStringsSep " " positions} ]
                      }
                    }
                  }
                '') cfg.pipewire.channelPositions)}
              ]
            '')
          ]) ++ (optionals cfg.pipewire.usbAudioStability [
            # USB audio interfaces want larger, more resilient buffers than the
            # aggressive low-latency settings in 52-device-latency.conf. USB is
            # isochronous and sensitive to bus jitter — doubly so behind a hub,
            # dock or USB switch shared with other devices. This file sorts after
            # 52- so its props win for USB nodes. It matches both output and input
            # (the capture node is frequently the graph driver), leaving internal
            # and wired ALSA at their low-latency settings.
            (pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/54-usb-audio-latency.conf" ''
              monitor.alsa.rules = [
                {
                  matches = [
                    # NOTE: no backslash escapes in these patterns. The SPA-JSON
                    # parser rejects "\." as an invalid string escape and then
                    # discards the whole section ("section 'monitor.alsa.rules'
                    # has no value"), silently disabling every rule in this file.
                    # An unescaped "." is a regex any-char, which is harmless here.
                    { node.name = "~alsa_output.usb-.*" }
                    { node.name = "~alsa_input.usb-.*" }
                  ]
                  actions = {
                    update-props = {
                      # Timer-based scheduling (NOT IRQ/period-based). USB audio
                      # behind a hub/dock/switch cannot guarantee period-interrupt
                      # delivery; in IRQ mode (disable-tsched=true) a single late
                      # interrupt underruns the stream, and the device cannot
                      # recover -> permanent XRUN -> the graph loses its driver ->
                      # total silence, and apps (e.g. browser video) stall waiting
                      # on a working audio stream. Timer mode wakes PipeWire on its
                      # own clock, independent of USB IRQ timing.
                      api.alsa.disable-tsched = false
                      api.alsa.period-size = ${toString cfg.pipewire.usbPeriodSize}
                      api.alsa.period-num = ${toString cfg.pipewire.usbPeriodNum}
                      api.alsa.headroom = ${toString cfg.pipewire.usbHeadroom}
                      node.latency = "${toString cfg.pipewire.usbPeriodSize}/48000"
                    }
                  }
                }
              ]
            '')
          ]);
        };
      };

      power-profiles-daemon = {
        enable = mkDefault true;
      };

      upower = {
        enable = true;
      } // lib.optionalAttrs cfg.power.lowBattery.enable {
        criticalPowerAction = cfg.power.lowBattery.action;
        percentageAction = cfg.power.lowBattery.percentageAction;
        percentageCritical = cfg.power.lowBattery.percentageAction + 5;
        percentageLow = cfg.power.lowBattery.percentageAction + 15;
      };

      printing = mkIf cfg.printing.enable {
        enable = true;
        listenAddresses = [ "127.0.0.1:631" ];
      };

      # NixOS 26.11 replaced services.scx with scx_loader. Auto mode carries
      # the flags services.scx.extraArgs used to; modules.powerManagement
      # switches them at runtime through scxctl.
      scx-loader = {
        enable = mkDefault true;
        config = {
          default_sched = mkDefault "scx_lavd";
          default_mode = mkDefault "Auto";
          scheds.scx_lavd.auto_mode = mkDefault [ "--performance" ];
        };
      };

      tlp = {
        enable = false;

        settings = {
        };
      };

      udev = {
        enable = true;

        extraRules = ''
          # AMD GPU performance - let gamemode handle performance levels
          ACTION=="add", SUBSYSTEM=="pci", DRIVER=="amdgpu", ATTR{power_dpm_force_performance_level}="auto"

          # ntsync device permissions for Wine/Proton performance
          KERNEL=="ntsync", MODE="0666"
        '';
      };

      xserver = {
        videoDrivers = [
          "fbdev"
          "modesetting"
        ];
        xkb = {
          layout = "us";
          variant = "";
        };
      };
    };

    fonts = {
      packages = with pkgs; [
        dejavu_fonts
        nerd-fonts.fira-code
        nerd-fonts.hack
        nerd-fonts.jetbrains-mono
        nerd-fonts.noto
        noto-fonts
        noto-fonts-cjk-sans
        noto-fonts-color-emoji
        recursive
        twemoji-color-font
      ];

      fontconfig = {
        localConf = ''
          <?xml version="1.0"?>
          <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
          <fontconfig>
            <!-- Default system-ui fonts -->
            <match target="pattern">
              <test name="family">
                <string>system-ui</string>
              </test>
              <edit name="family" mode="prepend" binding="strong">
                <string>sans-serif</string>
              </edit>
            </match>

            <!-- Default sans-serif fonts-->
            <match target="pattern">
              <test name="family">
                <string>sans-serif</string>
              </test>
              <edit name="family" mode="prepend" binding="strong">
                <string>Noto Sans CJK SC</string>
                <string>Noto Sans</string>
                <string>Twemoji</string>
              </edit>
            </match>

            <!-- Default serif fonts-->
            <match target="pattern">
              <test name="family">
                <string>serif</string>
              </test>
              <edit name="family" mode="prepend" binding="strong">
                <string>Noto Serif CJK SC</string>
                <string>Noto Serif</string>
                <string>Twemoji</string>
              </edit>
            </match>

            <!-- Default monospace fonts-->
            <match target="pattern">
              <test name="family">
                <string>monospace</string>
              </test>
              <edit name="family" mode="prepend" binding="strong">
                <string>Noto Sans Mono CJK SC</string>
                <string>Symbols Nerd Font</string>
                <string>Noto Sans Symbols 2</string>
                <string>Twemoji</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                <string>zh-HK</string>
              </test>
              <test name="family">
                <string>Noto Sans CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <string>Noto Sans CJK HK</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                <string>zh-HK</string>
              </test>
              <test name="family">
                <string>Noto Serif CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <!-- not have HK -->
                <string>Noto Serif CJK TC</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                <string>zh-HK</string>
              </test>
              <test name="family">
                <string>Noto Sans Mono CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <string>Noto Sans Mono CJK HK</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                <string>zh-TW</string>
              </test>
              <test name="family">
                <string>Noto Sans CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <string>Noto Sans CJK TC</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                <string>zh-TW</string>
              </test>
              <test name="family">
                <string>Noto Serif CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <string>Noto Serif CJK TC</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                <string>zh-TW</string>
              </test>
              <test name="family">
                <string>Noto Sans Mono CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <string>Noto Sans Mono CJK TC</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                <string>ja</string>
              </test>
              <test name="family">
                <string>Noto Sans CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <string>Noto Sans CJK JP</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                  <string>ja</string>
              </test>
              <test name="family">
                <string>Noto Serif CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <string>Noto Serif CJK JP</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                <string>ja</string>
              </test>
              <test name="family">
                <string>Noto Sans Mono CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <string>Noto Sans Mono CJK JP</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                <string>ko</string>
              </test>
              <test name="family">
                <string>Noto Sans CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <string>Noto Sans CJK KR</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                <string>ko</string>
              </test>
              <test name="family">
                <string>Noto Serif CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <string>Noto Serif CJK KR</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang">
                <string>ko</string>
              </test>
              <test name="family">
                <string>Noto Sans Mono CJK SC</string>
              </test>
              <edit name="family" binding="strong">
                <string>Noto Sans Mono CJK KR</string>
              </edit>
            </match>

            <!-- Replace monospace fonts -->
            <match target="pattern">
              <test name="family" compare="contains">
                <string>Source Code</string>
              </test>
              <edit name="family" binding="strong">
                <string>Iosevka Term</string>
              </edit>
            </match>
            <match target="pattern">
              <test name="lang" compare="contains">
                <string>en</string>
              </test>
              <test name="family" compare="contains">
                <string>Noto Sans CJK</string>
              </test>
              <edit name="family" mode="prepend" binding="strong">
                <string>Noto Sans</string>
              </edit>
            </match>

            <match target="pattern">
              <test name="lang" compare="contains">
                <string>en</string>
              </test>
              <test name="family" compare="contains">
                <string>Noto Serif CJK</string>
              </test>
              <edit name="family" mode="prepend" binding="strong">
                <string>Noto Serif</string>
              </edit>
            </match>
          </fontconfig>
        '';
      };
    };

    stylix = {
        base16Scheme = "${pkgs.base16-schemes}/share/themes/gruvbox-dark-medium.yaml";
        enable = true;
        image = lib.mkIf (cfg.wallpaper != null) cfg.wallpaper;
        polarity = "dark";

        cursor = {
          package = pkgs.material-cursors;
          name = "material_light_cursors";
          size = 30;
        };

        fonts = {
          serif = {
            package = pkgs.noto-fonts;
            name = "Noto Serif";
          };

          sansSerif = {
            package = pkgs.noto-fonts;
            name = "Noto Sans";
          };

          monospace = {
            package = pkgs.nerd-fonts.fira-code;
            name = "FiraCode Nerd Font Mono";
          };

          emoji = {
            package = pkgs.noto-fonts-color-emoji;
            name = "Noto Color Emoji";
          };
        };

        homeManagerIntegration = {
          followSystem = true;
        };

        opacity = {
          desktop = 0.0;
          terminal = 0.9;
        };

        targets = {
          nixvim = {
            transparentBackground = {
              main = true;
              signColumn = true;
            };
          };

          qt = {
            enable = false;
          };
        };
      };

    programs.dconf.enable = true;

    xdg.portal = {
      enable = true;
      wlr.enable = true;
      xdgOpenUsePortal = true;

      extraPortals = mkDefault (with pkgs; [
        xdg-desktop-portal-gtk
        xdg-desktop-portal-gnome
      ] ++ lib.optionals cfg.cosmic.enable [
        xdg-desktop-portal-cosmic
      ]);

      config = mkDefault {
        common = {
          default = [ "gtk" ];
          "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
        };

        niri = {
          default = [ "gtk" ];
          "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
        };
      };
    };

    # Only show COSMIC initial setup inside COSMIC sessions
    # Not under /etc/pipewire: the PipeWire module installs that directory as
    # one store path, which nothing else can add files to.
    environment.etc."steam-remote-play/stereo.conf" = mkIf cfg.pipewire.remotePlaySinks {
      source = remotePlayStereoConf;
    };
    environment.etc."steam-remote-play/binaural.conf" =
      mkIf (cfg.pipewire.remotePlaySinks && cfg.pipewire.binauralSurround.enable) {
        source = remotePlayBinauralConf;
      };

    environment.etc."xdg/autostart/com.system76.CosmicInitialSetup.desktop" = mkIf cfg.cosmic.enable {
      text = ''
        [Desktop Entry]
        Type=Application
        Name=COSMIC Initial Setup
        Exec=cosmic-initial-setup
        NoDisplay=true
        Terminal=false
        OnlyShowIn=COSMIC;
      '';
    };

    # Persist desktop-specific state directories on impermanence systems
    environment.persistence.${config.modules.base.impermanencePersistencePath}.directories =
      lib.mkIf config.modules.base.enableImpermanence ([
        "/etc/lact"
        "/var/lib/bluetooth"
        "/var/lib/flatpak"
        "/var/lib/power-profiles-daemon"
        {
          directory = "/var/lib/colord";
          user = "colord";
          group = "colord";
          mode = "u=rwx,g=rx,o=";
        }
      ]);

    # Give nix-daemon lower CPU weight so games always win CPU contention
    systemd.services.nix-daemon.serviceConfig = {
      CPUWeight = 50;        # Default is 100, lower means less priority
      IOWeight = 50;         # Lower IO priority as well
      CPUSchedulingPolicy = mkDefault "batch";  # Batch scheduling for throughput, not latency
      Nice = 10;             # Positive nice = lower priority
    };

  };
}
