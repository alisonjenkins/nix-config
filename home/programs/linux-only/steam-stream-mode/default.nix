{ config, lib, pkgs, ... }:
let
  cfg = config.custom.steamStreamMode;

  raw = pkgs.writers.writePython3Bin "stream-mode"
    {
      flakeIgnore = [ "E501" ];
      # Holds the idle inhibitor on the session bus while a stream runs.
      libraries = [ pkgs.python3Packages.jeepney ];
    }
    (builtins.readFile ./stream_mode.py);

  stream-mode = pkgs.runCommand "stream-mode"
    {
      nativeBuildInputs = [ pkgs.makeWrapper ];
      meta.mainProgram = "stream-mode";
    } ''
    mkdir -p $out/bin
    makeWrapper ${raw}/bin/stream-mode $out/bin/stream-mode \
      --set-default STREAM_MODE_NIRI ${lib.getExe cfg.niriPackage} \
      --set-default STREAM_MODE_XPROP ${lib.getExe pkgs.xprop} \
      --set-default STREAM_MODE_GRIM ${lib.getExe pkgs.grim} \
      --set-default STREAM_MODE_PIPEWIRE ${lib.getExe' pkgs.pipewire "pipewire"} \
      --set-default STREAM_MODE_PACTL ${lib.getExe' pkgs.pulseaudio "pactl"} \
      --set-default STREAM_MODE_DEFAULT_AUDIO ${cfg.audio.default} \
      --set-default STREAM_MODE_CLIENT_AUDIO ${lib.escapeShellArg (builtins.toJSON cfg.audio.clients)}
  '';
in
{
  options.custom.steamStreamMode = {
    enable = lib.mkEnableOption ''
      a virtual output sized to the Steam Remote Play client.

      Remote Play captures a whole output and asks the portal for MONITOR
      sources only — its picker has no "Window" tab, while other clients'
      pickers on the same portal do — so no window-scoped source can reach it
      and an ultrawide is letterboxed into a fraction of the client's frame.

      Instead a niri virtual output — declared in the compositor's config, not
      created here — is sized to the client and enabled when it connects, the
      streamed game is moved onto it and fullscreened, and it is turned off
      again once streaming has been idle. It is never removed: Steam remembers
      its capture source and resolves it when a session starts, so an output
      that came and went left that request failing. The physical display is
      never reconfigured.

      Requires niri patched with virtual output support
      (modules.desktop.niriVirtualOutputs)
    '';

    niriPackage = lib.mkOption {
      type = lib.types.package;
      default = pkgs.niri;
      defaultText = lib.literalExpression "pkgs.niri";
      description = ''
        Fallback niri package for `niri msg`, used only when the running
        compositor's own binary cannot be found. stream-mode prefers that
        binary because the IPC is versioned with the build, and a switch
        without a re-login leaves a newer CLI on PATH than the session runs.
      '';
    };

    defaultWidth = lib.mkOption {
      type = lib.types.int;
      default = 1280;
      description = ''
        Width used for a client whose resolution has not been learned yet.
        The client reports its own size and resolution limit while streaming;
        the output follows those once they settle, and they are remembered
        for its next connect. 1280x800 is the Steam Deck's panel.
      '';
    };

    defaultHeight = lib.mkOption {
      type = lib.types.int;
      default = 800;
      description = "Height used until a client's resolution is learned.";
    };

    vrDefaultWidth = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1920;
      description = ''
        Width for a Steam Link VR stream (a Quest, the Steam Frame) whose
        headset has nothing learned. A headset never reports its size to
        Steam, so defaultWidth, the Deck's panel, would put a 16:10 picture
        on the headset's 16:9 virtual screen.
      '';
    };

    vrDefaultHeight = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1080;
      description = "Height for a VR stream with nothing learned; see vrDefaultWidth.";
    };

    refresh = lib.mkOption {
      type = lib.types.int;
      default = 60;
      description = ''
        Refresh rate for a client whose frame rate is not known yet. Each
        stream runs the output at the frame rate the client asks for, and
        remembers it for that client's next connect.
      '';
    };

    stageTimeout = lib.mkOption {
      type = lib.types.int;
      default = 300;
      description = ''
        Seconds to keep looking for a game's window after Steam reports its
        pid. Generous because the gap is a real wait rather than a race:
        Proton prefix setup, shader compilation and launchers routinely take
        minutes before anything is mapped.
      '';
    };

    removeAfter = lib.mkOption {
      type = lib.types.int;
      default = 120;
      description = ''
        Seconds of no streaming before the virtual output is removed. Long
        enough that a reconnect is not mistaken for the session ending —
        removing it mid-reconnect would drop the capture source the client
        remembers.
      '';
    };

    targetFile = lib.mkOption {
      type = lib.types.str;
      default = "%h/.local/state/stream-mode/target";
      description = ''
        Where the active streaming target is published while a client is
        streaming. Read by the steam-command-runner gamescope shim, which has
        to know the client's resolution at launch — gamescope fixes its render
        size from -W/-H when it starts. %t is the runtime directory, so a
        stale target cannot outlive the session — except that it must live
        under $HOME rather than the runtime directory, because Steam's
        steamwebhelper runs in a pressure-vessel container that mounts a
        filtered /run/user/<uid> and cannot see anything written there. The
        watcher withdraws the file when streaming ends, which is what keeps a
        stale one from outliving a session now.
      '';
    };

    audio = {
      default = lib.mkOption {
        type = lib.types.enum [ "stereo" "binaural" ];
        default = "stereo";
        description = ''
          How game audio reaches a streaming client. Steam's own sink has no
          channel positions and keeps only the first two channels of a
          surround stream, so a positioned sink runs in front of it for the
          length of the stream: "stereo" is a plain downmix, "binaural" the
          desktop's HRTF chain, for headphones. Needs the configs from
          modules.desktop.pipewire.remotePlaySinks; without them Steam's sink
          is left as it is. Clients report only their channel count, never
          headphones or speakers, so this cannot be detected.
        '';
      };

      clients = lib.mkOption {
        type = lib.types.attrsOf (lib.types.enum [ "stereo" "binaural" ]);
        default = { };
        example = { "ali-mba" = "binaural"; };
        description = ''
          Per-client audio mode, by the name Steam logs in "Streaming started
          to <name>". Clients not listed use audio.default.
        '';
      };
    };

    logPath = lib.mkOption {
      type = lib.types.str;
      default = "%h/.local/share/Steam/logs/streaming_log.txt";
      description = "Steam's host-side streaming log (systemd specifiers).";
    };

    connectionsLogPath = lib.mkOption {
      type = lib.types.str;
      default = "%h/.local/share/Steam/logs/remote_connections.txt";
      description = ''
        Steam's remote connection log. Client connections are logged here
        before streaming negotiates, which is the only hook early enough to
        have the output in place when Steam picks its capture source.
      '';
    };
  };

  config = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (lib.mkMerge [
    # The command is useful by hand even where the watcher is not wanted, so
    # it is installed whenever the module is imported.
    { home.packages = [ stream-mode ]; }

    (lib.mkIf cfg.enable {
    systemd.user.services.steam-stream-mode = {
      Unit = {
        Description = "Virtual output for the Steam Remote Play client";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
      };

      Service = {
        # The log need not exist yet: the watcher waits for it rather than
        # failing, so a session that has never streamed still starts cleanly.
        Environment = [
          "STREAM_MODE_LOG=${cfg.logPath}"
          "STREAM_MODE_CONNECTIONS_LOG=${cfg.connectionsLogPath}"
          "STREAM_MODE_DEFAULT_WIDTH=${toString cfg.defaultWidth}"
          "STREAM_MODE_DEFAULT_HEIGHT=${toString cfg.defaultHeight}"
          "STREAM_MODE_DEFAULT_REFRESH=${toString cfg.refresh}"
          "STREAM_MODE_VR_DEFAULT_WIDTH=${toString cfg.vrDefaultWidth}"
          "STREAM_MODE_VR_DEFAULT_HEIGHT=${toString cfg.vrDefaultHeight}"
          "STREAM_MODE_REMOVE_AFTER=${toString cfg.removeAfter}"
          "STREAM_MODE_STAGE_TIMEOUT=${toString cfg.stageTimeout}"
          "STREAM_MODE_TARGET_FILE=${cfg.targetFile}"
        ];
        ExecStart = "${lib.getExe stream-mode} watch";
        Restart = "on-failure";
        RestartSec = 5;
      };

      Install.WantedBy = [ "graphical-session.target" ];
    };
    })
  ]);
}
