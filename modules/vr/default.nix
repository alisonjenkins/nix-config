{ config, lib, pkgs, ... }:
let
  cfg = config.modules.vr;

  steamGlob = import ../../lib/steam-glob-candidates.nix { inherit lib; };

  pactl = "${pkgs.pulseaudio}/bin/pactl";
  pw-link = "${pkgs.pipewire}/bin/pw-link";

  # Space-delimited "output-port input-port" pairs, one per line, matching
  # the format services.audio-usb-reconnect-heal uses for the same purpose.
  extraRelinkList = lib.concatMapStringsSep "\n" (l: "${l.output} ${l.input}") cfg.extraRelinkPorts;

  # Script that watches PipeWire for wivrn.sink appearing/disappearing.
  # On connect: links the audio sink's monitor to wivrn.sink so audio plays
  #             on both local output and VR headset, and switches default
  #             source to headset mic.
  #             Prefers easyeffects_sink if available, otherwise uses default sink.
  # On disconnect: removes links, restores default source.
  wivrnAudioScript = pkgs.writeShellScript "wivrn-audio-monitor" ''
    LINKED=false
    AUDIO_SINK=""

    has_wivrn_sink() {
      ${pactl} list short sinks 2>/dev/null | grep -q 'wivrn\.sink'
    }

    has_wivrn_source() {
      ${pactl} list short sources 2>/dev/null | grep -q 'wivrn\.source'
    }

    # Find the best sink to link: prefer easyeffects_sink, fall back to default
    find_audio_sink() {
      if ${pw-link} -o 2>/dev/null | grep -q '^easyeffects_sink:monitor_'; then
        echo "easyeffects_sink"
      else
        ${pactl} get-default-sink 2>/dev/null
      fi
    }

    cleanup() {
      if $LINKED && [ -n "$AUDIO_SINK" ]; then
        ${pw-link} -d "$AUDIO_SINK:monitor_FL" "wivrn.sink:playback_FL" 2>/dev/null || true
        ${pw-link} -d "$AUDIO_SINK:monitor_FR" "wivrn.sink:playback_FR" 2>/dev/null || true
        LINKED=false
      fi
      local alsa_source
      alsa_source="$(${pactl} list short sources 2>/dev/null | grep -m1 'alsa_input\.' | cut -f2)" || true
      if [ -n "''${alsa_source:-}" ]; then
        ${pactl} set-default-source "$alsa_source" 2>/dev/null || true
      fi
    }

    trap cleanup EXIT

    # WiVRn sink/source appearing or disappearing churns PipeWire nodes fast
    # enough to race WirePlumber's own policy linker, which can drop an
    # unrelated dont-reconnect-pinned link elsewhere in the graph (seen
    # 2026-09-20: an EasyEffects filter chain's input link died this way,
    # killing all desktop audio, and nothing else was watching for it).
    # pw-link is a no-op when the link already exists, so this is safe to
    # run after every WiVRn sink/source appear/disappear.
    reassert_extra_links() {
      # Terminator and payload must stay flush left: this function is nested
      # inside the outer script, whose least-indented line sets this whole
      # multi-line string's dedent amount to 0, so anything indented here
      # would survive Nix's dedent and break heredoc termination.
      while read -r out_port in_port; do
        [ -n "$out_port" ] || continue
        ${pw-link} "$out_port" "$in_port" 2>/dev/null || true
      done <<'EXTRALINKS'
${extraRelinkList}
EXTRALINKS
    }

    setup_vr_audio() {
      AUDIO_SINK="$(find_audio_sink)"
      if [ -z "$AUDIO_SINK" ]; then
        echo "No audio sink found, skipping link setup"
        return
      fi
      echo "Linking $AUDIO_SINK monitor -> wivrn.sink"
      ${pw-link} "$AUDIO_SINK:monitor_FL" "wivrn.sink:playback_FL" 2>/dev/null || true
      ${pw-link} "$AUDIO_SINK:monitor_FR" "wivrn.sink:playback_FR" 2>/dev/null || true
      LINKED=true
      echo "Links created"

      if has_wivrn_source; then
        ${pactl} set-default-source wivrn.source 2>/dev/null || true
        echo "Set wivrn.source as default microphone"
      fi
    }

    teardown_vr_audio() {
      if $LINKED && [ -n "$AUDIO_SINK" ]; then
        ${pw-link} -d "$AUDIO_SINK:monitor_FL" "wivrn.sink:playback_FL" 2>/dev/null || true
        ${pw-link} -d "$AUDIO_SINK:monitor_FR" "wivrn.sink:playback_FR" 2>/dev/null || true
        LINKED=false
        AUDIO_SINK=""
        echo "Links removed"
      fi
      local alsa_source
      alsa_source="$(${pactl} list short sources 2>/dev/null | grep -m1 'alsa_input\.' | cut -f2)" || true
      if [ -n "''${alsa_source:-}" ]; then
        ${pactl} set-default-source "$alsa_source" 2>/dev/null || true
      fi
    }

    # Check if wivrn.sink already exists at startup
    if has_wivrn_sink; then
      echo "WiVRn sink already present, setting up audio"
      sleep 1
      setup_vr_audio
    fi

    # Read events from pactl subscribe using process substitution
    # so the while loop runs in the main shell (preserving LINKED state)
    while read -r line; do
      case "$line" in
        *"'new'"*sink*)
          if has_wivrn_sink && ! $LINKED; then
            echo "WiVRn sink appeared"
            sleep 1
            setup_vr_audio
          fi
          reassert_extra_links
          ;;
        *"'remove'"*sink*)
          if $LINKED && ! has_wivrn_sink; then
            echo "WiVRn sink disappeared"
            teardown_vr_audio
          fi
          reassert_extra_links
          ;;
        *"'new'"*source*)
          if has_wivrn_source; then
            echo "WiVRn source appeared — switching default mic"
            ${pactl} set-default-source wivrn.source 2>/dev/null || true
          fi
          reassert_extra_links
          ;;
        *"'remove'"*source*)
          if ! has_wivrn_source; then
            alsa_source="$(${pactl} list short sources 2>/dev/null | grep -m1 'alsa_input\.' | cut -f2)" || true
            if [ -n "''${alsa_source:-}" ]; then
              echo "WiVRn source disappeared — restoring default mic"
              ${pactl} set-default-source "$alsa_source" 2>/dev/null || true
            fi
          fi
          reassert_extra_links
          ;;
      esac
    done < <(${pactl} subscribe 2>/dev/null)
  '';

  steamLinkAudioLinks = lib.concatMapStringsSep "\n" (l: "${l.output} ${l.input}") cfg.steamLinkAudio.links;

  steamLinkAudioScript = pkgs.writeShellApplication {
    name = "steam-link-audio";
    runtimeInputs = [ pkgs.pulseaudio pkgs.pipewire pkgs.gnugrep pkgs.coreutils ];
    text = ''
      SINK=${lib.escapeShellArg cfg.steamLinkAudio.sink}

      has_sink() {
        pactl list short sinks 2>/dev/null | cut -f2 | grep -qxF "$SINK"
      }

      link_pairs() {
        local label=$1 failed=0 err
        while read -r out_port in_port; do
          [ -n "$out_port" ] || continue
          if err="$(pw-link "$out_port" "$in_port" 2>&1)"; then
            echo "event=link state=created set=$label out=$out_port in=$in_port"
          elif [[ "$err" != *"File exists"* ]]; then
            echo "event=link state=failed set=$label out=$out_port in=$in_port error=''${err//$'\n'/ }" >&2
            failed=$((failed + 1))
          fi
        done
        [ "$failed" -eq 0 ] || echo "event=link state=missing set=$label count=$failed" >&2
      }

      reassert() {
        if has_sink; then
          link_pairs headset <<'LINKS'
      ${steamLinkAudioLinks}
      LINKS
        fi
        link_pairs extra <<'EXTRALINKS'
      ${extraRelinkList}
      EXTRALINKS
      }

      echo "event=start sink=$SINK"
      reassert
      while read -r line; do
        case "$line" in
          *"'new'"*sink*|*"'remove'"*sink*)
            # The sink's ports register just after the node itself.
            sleep 1
            reassert
            ;;
        esac
      done < <(pactl subscribe 2>/dev/null)
      echo "event=exit reason=pactl_subscribe_ended" >&2
      exit 1
    '';
  };
in
{
  options.modules.vr = {
    enable = lib.mkEnableOption "VR support";
    frameControl.enable = lib.mkEnableOption ''
      Frame Control (pkgs/frame-control), which manages and sideloads to a
      Steam Frame over SSH, and its framedrop:// handler, so "Install with
      FrameDrop" links (FrameDrop itself is Windows-only) open in it
    '';
    framePort.enable = lib.mkEnableOption ''
      FramePort (pkgs/frameport), which copies Meta Quest games off a Quest
      over adb, converts them to OpenXR and installs them on a Steam Frame.
      Also adds adb and a uaccess udev rule for Meta Quest headsets (USB
      vendor 2833) so the logged-in user can reach a Quest without root
    '';
    session.nixDaemonCpuQuota = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "80%";
      description = ''
        CPUQuota to put on nix-daemon for as long as a SteamVR session runs,
        so builds don't take CPU from the game and the stream encoder.
        GameMode does the same for games launched through `gamemoderun`, but
        VR games aren't, so it never fires for them. Set at runtime and put
        back to nix-daemon's declared CPUQuota when the session ends. null
        leaves nix-daemon alone.
      '';
    };
    session.gpuProfile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "VR";
      description = ''
        A LACT profile (services.lact.settings.profiles) to hold for as long
        as a SteamVR session runs, such as one with AMD's VR power profile
        mode. Held over lactd's socket, so LACT goes back to its previous
        profile when the session ends or the hold is lost. null holds none.
      '';
    };
    frameDongle.disablePowerSave = lib.mkEnableOption ''
      turning Wi-Fi power saving off on the Steam Frame's USB dongle
      (rtw89_8852cu, kernel 7.2+). Covers 802.11 power save (iw and
      NetworkManager), rtw89_core low-power mode (disable_ps_mode=Y), USB
      autosuspend on 28de:2432, and rtw89 inactive power save (disable_dm bit
      0x20) when debugfs is mounted
    '';
    frameDongle.preserveMacAddress = lib.mkEnableOption ''
      keeping the permanent MAC address on the Steam Frame's USB dongle
      (rtw89_8852cu) during scans and connections. NetworkManager's default
      scan MAC randomisation takes the interface down and up on every scan
      cycle, holding rtnl_lock for 10-15 s during rtw89 USB re-init
    '';
    enableOpenSourceVR = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable open source VR stack (Envision + WiVRn)";
    };
    enableEnvision = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable Envision GUI for managing OpenXR/Monado (large closure, not required for WiVRn)";
    };
    scale = lib.mkOption {
      type = lib.types.float;
      default = 0.8;
      description = "Foveated rendering scale (lower = less GPU load, reduced peripheral clarity)";
    };
    bitrate = lib.mkOption {
      type = lib.types.int;
      default = 50000000;
      description = "Streaming bitrate in bits per second";
    };
    codec = lib.mkOption {
      type = lib.types.enum [ "h264" "h265" "av1" ];
      default = "h265";
      description = "Video codec for streaming (av1 is more efficient but requires RDNA 3+)";
    };
    encoders = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
      default = [
        {
          encoder = "vaapi";
          codec = "h265";
          width = 1.0;
          height = 0.5;
          offset_x = 0.0;
          offset_y = 0.0;
        }
        {
          encoder = "vaapi";
          codec = "h265";
          width = 1.0;
          height = 0.5;
          offset_x = 0.0;
          offset_y = 0.5;
        }
      ];
      description = "Encoder configuration (split into slices for parallel encoding)";
    };
    extraRelinkPorts = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule {
        options = {
          output = lib.mkOption {
            type = lib.types.str;
            description = "Source port, as `node:port`.";
          };
          input = lib.mkOption {
            type = lib.types.str;
            description = "Destination port, as `node:port`.";
          };
        };
      });
      default = [];
      description = ''
        PipeWire port links to reassert (idempotent `pw-link`, no-op if
        already present) whenever the WiVRn audio monitor sees a WiVRn
        sink or source appear or disappear. WiVRn's headset connect/
        disconnect churns nodes fast enough to race WirePlumber's policy
        linker and drop an unrelated link elsewhere in the graph.
      '';
    };
    steamLibraryRoots = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "/home/*/.local/share/Steam" ];
      description = ''
        Glob roots to search for a SteamVR install
        (`steamapps/common/SteamVR`), used to grant `vrcompositor-launcher`
        `cap_sys_nice` so SteamVR's own setup step is a no-op. Extend per
        host with any additional Steam library folder (e.g. a second drive)
        Steam is configured to install into.
      '';
    };
    steamLinkAudio = {
      sink = lib.mkOption {
        type = lib.types.str;
        default = "vrlink-sink";
        description = "PipeWire node name of the sink Steam Link VR creates for the headset.";
      };
      links = lib.mkOption {
        type = lib.types.listOf (lib.types.submodule {
          options = {
            output = lib.mkOption {
              type = lib.types.str;
              description = "Source port, as `node:port`.";
            };
            input = lib.mkOption {
              type = lib.types.str;
              description = "Destination port, as `node:port`.";
            };
          };
        });
        default = [ ];
        example = [{
          output = "effect_output.binaural71:output_FL";
          input = "vrlink-sink:playback_FL";
        }];
        description = ''
          PipeWire port links made whenever the Steam Link VR sink appears,
          for audio that never follows the default sink there. A stream
          pinned to one node (`node.dont-reconnect`, as Element Call's
          surround stream is) stays on it when the default moves to the
          headset, and `pactl move-sink-input` refuses to move it. The links
          go with the sink when the headset disconnects. extraRelinkPorts is
          reasserted on the same events.
        '';
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      environment.systemPackages = [
        pkgs.unstable.bs-manager
        pkgs.unstable.wayvr
        pkgs.xr-video-player
      ];

      # SteamVR's own bin/vrsetup.sh checks vrcompositor-launcher for
      # cap_sys_nice (needed for async reprojection) and, if missing, shows
      # "SteamVR requires superuser access to finish setup" and runs
      # `pkexec setcap CAP_SYS_NICE=eip`. That fails every time here (no
      # polkit agent answers pkexec from inside Steam's pressure-vessel
      # relaunch), so SteamVR reports "setup is incomplete" and Steam Link
      # from the Quest sees SteamVR as not installed properly.
      #
      # Pre-granting the capability outside the sandbox makes vrsetup.sh's
      # own getcap check pass and skip pkexec entirely. Using `+ep` rather
      # than Valve's own `=eip` is deliberate: the inheritable flag in `eip`
      # is what triggers a known vrcompositor crash/graphics-reset bug
      # (nixpkgs#92798, ValveSoftware/SteamVR-for-Linux#440), and `ep` alone
      # still reads as "has cap_sys_nice" to vrsetup.sh's substring check.
      systemd.services.steamvr-setcap = {
        description = "Grant SteamVR's vrcompositor-launcher cap_sys_nice";
        # No RemainAfterExit: a systemd.path trigger issues a plain `start`,
        # which is a no-op on an already-active(exited) unit, so re-running
        # after a Steam update needs this unit back to inactive once done.
        serviceConfig.Type = "oneshot";
        script = ''
          # Expands steamLibraryRoots into a `launchers` array, handling a
          # root containing a space (e.g. "/media/Steam Games/Steam") as one
          # token -- see lib/steam-glob-candidates.nix for how.
          # saveRestoreNullglob = false: this oneshot owns its own shell and
          # exits right after, unlike beatsaber's inlined activation snippet.
          ${steamGlob.expandGlobCandidates {
            patterns = map (
              root: "${root}/steamapps/common/SteamVR/bin/linux64/vrcompositor-launcher"
            ) cfg.steamLibraryRoots;
            outputVar = "launchers";
            saveRestoreNullglob = false;
          }}
          for launcher in "''${launchers[@]}"; do
            [ -e "$launcher" ] || continue
            # Checks for the `ep` flags specifically, not just the capability
            # name: a plain `grep cap_sys_nice` also matches Valve's own
            # `cap_sys_nice+eip`, which would leave the crash-prone
            # inheritable bit in place instead of correcting it to `ep`.
            if ! ${pkgs.libcap}/bin/getcap "$launcher" | ${pkgs.gnugrep}/bin/grep -qE 'cap_sys_nice[+=]ep($|[[:space:],])'; then
              ${pkgs.libcap}/bin/setcap cap_sys_nice+ep "$launcher"
            fi

            # Lets the Steam Link VR driver (driver_vrlink.so) use OpenSSL.
            # It dlopen()s the unversioned "libcrypto.so", but vrserver runs
            # inside the Steam Linux Runtime (sniper) container, which only
            # ships libcrypto.so.1.1. The lookup fails and stream encryption
            # falls back to soft AES (~25 MB/s instead of ~1600 MB/s).
            # bin/linux64 is first on vrserver's LD_LIBRARY_PATH; the target
            # is a path inside the container, so it dangles on the host.
            # Never replaces a real file Valve might ship there later.
            crypto="$(dirname "$launcher")/libcrypto.so"
            crypto_target=/usr/lib/x86_64-linux-gnu/libcrypto.so.1.1
            if [ ! -e "$crypto" ] || [ -L "$crypto" ]; then
              if [ "$(readlink "$crypto")" != "$crypto_target" ]; then
                ln -sfn "$crypto_target" "$crypto"
              fi
            fi
          done

          # Clears vrserver's IPC shared-memory segment when it's orphaned
          # (e.g. by a `kill -9`/SIGKILL of Steam instead of a clean exit):
          # a stale segment blocks the next vrserver from attaching and
          # SteamVR surfaces "encountered a critical error" with no other
          # sign of what's wrong. Guarded on no vrserver process existing,
          # since this timer also fires while a VR session is legitimately
          # running.
          if ! ${pkgs.procps}/bin/pgrep -x vrserver >/dev/null; then
            for shm in /dev/shm/u*-ValveIPCSharedObj-SteamVR; do
              # -f: only a regular file, not a directory or other non-file
              # match a less-trusted actor could plant in world-writable
              # /dev/shm -- rm -f still errors (and fails the oneshot) on
              # a directory, so the type check has to happen first.
              [ -f "$shm" ] || continue
              rm -f "$shm"
            done
          fi
        '';
        wantedBy = [ "multi-user.target" ];
      };

      # Re-runs the grant periodically, so a Steam update that replaces
      # vrcompositor-launcher (and drops the capability along with it) gets
      # picked back up without waiting for a reboot. Deliberately a timer,
      # not a systemd.path PathExistsGlob watch: that's level-triggered, and
      # with the service's RemainAfterExit dropped above (needed so a path
      # trigger's plain `start` actually re-executes it) it re-fires the
      # instant the service goes back to inactive and the file still exists
      # -- a tight self-retrigger loop that hits systemd's default
      # StartLimitBurst (5 starts/10s) and fails permanently. A cheap,
      # idempotent check every few minutes has no such failure mode.
      systemd.timers.steamvr-setcap = {
        description = "Periodically re-apply SteamVR's vrcompositor-launcher cap_sys_nice";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "2min";
          OnUnitActiveSec = "10min";
        };
      };
    })

    (lib.mkIf (cfg.enable && cfg.steamLinkAudio.links != [ ]) {
      systemd.user.services.steam-link-audio = {
        description = "Link extra audio into the Steam Link VR headset sink";
        wantedBy = [ "graphical-session.target" ];
        after = [ "pipewire.service" "wireplumber.service" ];
        bindsTo = [ "pipewire.service" ];
        serviceConfig = {
          ExecStart = lib.getExe steamLinkAudioScript;
          Restart = "on-failure";
          RestartSec = 5;
        };
      };
    })

    (lib.mkIf (cfg.enable && cfg.enableOpenSourceVR) {
    programs = lib.mkIf cfg.enableEnvision {
      envision = {
        enable = true;
        openFirewall = true;
      };
    };

    # User service that monitors for WiVRn sink and manages audio routing
    systemd.user.services.wivrn-audio = {
      description = "WiVRn audio routing (combine-sink + mic switching)";
      wantedBy = [ "graphical-session.target" ];
      after = [ "pipewire.service" "wireplumber.service" ];
      bindsTo = [ "pipewire.service" ];
      serviceConfig = {
        ExecStart = wivrnAudioScript;
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    services = {
      wivrn = {
        enable = true;
        openFirewall = true;
        autoStart = true;
        config = {
          enable = true;

          json = {
            scale = cfg.scale;
            bitrate = cfg.bitrate;
            encoders = cfg.encoders;
          };
        };
      };
    };
  })

  (lib.mkIf (cfg.enable && cfg.session.nixDaemonCpuQuota != null) (let
    # Through nix-daemon-cap, which GameMode's hooks use too, so whichever
    # of a game and a VR session ends first leaves the other's cap in
    # place. The declared quota comes back with the last one.
    declaredQuota = config.systemd.services.nix-daemon.serviceConfig.CPUQuota or "";
    nixDaemonCap = lib.getExe pkgs.nix-daemon-cap;
    capForSession = pkgs.writeShellScript "steamvr-session-nix-daemon" ''
      sleeper=""
      release() {
        [ -n "$sleeper" ] && kill "$sleeper" 2>/dev/null && wait "$sleeper" 2>/dev/null
        ${nixDaemonCap} release steamvr ${lib.escapeShellArg declaredQuota}
        exit 0
      }
      trap release TERM INT
      ${nixDaemonCap} hold steamvr ${lib.escapeShellArg cfg.session.nixDaemonCpuQuota} ${lib.escapeShellArg declaredQuota}
      sleep infinity &
      sleeper=$!
      wait "$sleeper"
    '';
  in {
    # Root-only unless modules.desktop's GameMode opens it to the gamemode
    # group, whose hooks share the cap.
    systemd.tmpfiles.settings."10-nix-daemon-cap"."/run/nix-daemon-cap".d = {
      mode = lib.mkDefault "0755";
      user = lib.mkDefault "root";
      group = lib.mkDefault "root";
    };

    systemd.services.steamvr-session-nix-daemon = {
      description = "Cap nix-daemon's CPU for the duration of a SteamVR session";
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "simple";
        ExecStart = "${lib.getExe pkgs.steamvr-session-watch} ${capForSession}";
        Restart = "on-failure";
        RestartSec = "2s";
      };
    };
  }))

  (lib.mkIf (cfg.enable && cfg.session.gpuProfile != null) (let
    # Asks lactd to hold the profile, then keeps the connection open. lactd
    # drops a hold when its connection closes, for whatever reason, and
    # goes back to the profile it had before. So the session's end, a
    # crash, or a restart of this service all release it, and nothing is
    # written to LACT's config (a read-only store file here).
    holdProfile = pkgs.writers.writePython3 "lact-hold-profile" { } ''
      import json
      import signal
      import socket
      import sys

      name = sys.argv[1]
      sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
      sock.connect("/run/lactd.sock")
      request = {"command": "hold_profile", "args": {"name": name}}
      sock.sendall(json.dumps(request).encode() + b"\n")
      reply = json.loads(sock.makefile().readline())
      if reply.get("status") != "ok":
          print("lact-hold-profile: could not hold {!r}: {}".format(
              name, reply.get("data")), file=sys.stderr)
          sys.exit(1)
      print("lact-hold-profile: holding {!r} (hold {})".format(
          name, reply.get("data")), file=sys.stderr)
      signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
      # Returns only when lactd closes the connection (a daemon restart),
      # which drops the hold. Exiting non-zero has the watcher take it again.
      sock.recv(1)
      print("lact-hold-profile: lactd closed the connection", file=sys.stderr)
      sys.exit(75)
    '';
  in {
    assertions = [{
      assertion = config.services.lact.enable;
      message = "modules.vr.session.gpuProfile holds a LACT profile, so it needs services.lact.enable.";
    }];

    systemd.services.steamvr-session-gpu-profile = {
      description = "Hold the ${cfg.session.gpuProfile} LACT profile for the duration of a SteamVR session";
      # lactd is After=multi-user.target, so wanting this from multi-user.target
      # as well makes an ordering cycle.
      wantedBy = [ "graphical.target" ];
      after = [ "lactd.service" ];
      serviceConfig = {
        Type = "simple";
        ExecStart = "${lib.getExe pkgs.steamvr-session-watch} ${holdProfile} ${lib.escapeShellArg cfg.session.gpuProfile}";
        Restart = "on-failure";
        RestartSec = "2s";
      };
    };
  }))

  (lib.mkIf (cfg.enable && cfg.frameControl.enable) {
    environment.systemPackages = [ pkgs.frame-control ];

    # Written to /etc/xdg/mimeapps.list, which GIO and xdg-open read after
    # the user's own file, so nothing per-user has to be seeded. The
    # [Added Associations] entry is what makes xdg-desktop-portal skip its
    # chooser for a custom scheme (see the vrmonitor note in home/modules/vr).
    xdg.mime.defaultApplications."x-scheme-handler/framedrop" = "framedrop-handler.desktop";
    xdg.mime.addedAssociations."x-scheme-handler/framedrop" = "framedrop-handler.desktop";
  })

  (lib.mkIf (cfg.enable && cfg.framePort.enable) {
    environment.systemPackages = [ pkgs.frameport pkgs.android-tools ];

    # adb to a Quest in developer mode, for pulling its APKs, OBBs and saves.
    # The uaccess tag gives the seat's user the device, as programs.adb did.
    # It has to be set before systemd's 73-seat-late.rules acts on it, so it
    # ships as a 70- rule; extraRules lands in 99-local.rules, too late.
    services.udev.packages = [
      (pkgs.writeTextFile {
        name = "meta-quest-udev-rules";
        destination = "/etc/udev/rules.d/70-meta-quest.rules";
        text = ''
          SUBSYSTEM=="usb", ATTR{idVendor}=="2833", TAG+="uaccess"
        '';
      })
    ];
  })

  (lib.mkIf (cfg.enable && cfg.frameDongle.disablePowerSave) (let
    # Bit 5 (0x20) in rtw89's debugfs disable_dm mask is RTW89_DM_IPS; the
    # disable_ps_mode module parameter only stops LPS, not inactive power save.
    frameDongleInit = pkgs.writeShellApplication {
      name = "steam-frame-dongle-init";
      runtimeInputs = [ pkgs.iw ];
      text = ''
        if [ "$#" -lt 1 ] || [ -z "$1" ]; then
          printf 'event=frame_dongle_init status=error reason=missing_iface\n' >&2
          exit 1
        fi

        iface="$1"
        sysfs_net="''${FRAME_DONGLE_SYSFS_NET:-/sys/class/net}"
        debugfs_ieee="''${FRAME_DONGLE_DEBUGFS_IEEE80211:-/sys/kernel/debug/ieee80211}"
        ips_bit=$((0x20))
        status=0

        if [ "''${FRAME_DONGLE_SKIP_IW:-0}" != "1" ]; then
          if ! iw dev "$iface" set power_save off; then
            printf 'event=frame_dongle_iw_fail iface=%q\n' "$iface" >&2
            status=1
          fi
        fi

        phy_file="$sysfs_net/$iface/phy80211/name"
        if [ ! -r "$phy_file" ]; then
          printf 'event=frame_dongle_ips_skip reason=no_phy iface=%q\n' "$iface" >&2
          exit "$status"
        fi
        phy="$(<"$phy_file")"

        dm_file="$debugfs_ieee/$phy/rtw89/disable_dm"
        if [ ! -w "$dm_file" ]; then
          printf 'event=frame_dongle_ips_skip reason=debugfs_unavailable iface=%q phy=%q path=%q\n' \
            "$iface" "$phy" "$dm_file" >&2
          exit "$status"
        fi

        first_line=""
        IFS= read -r first_line < "$dm_file" || true
        if [[ ! "$first_line" =~ 0[xX]([0-9a-fA-F]+) ]]; then
          printf 'event=frame_dongle_ips_skip reason=unexpected_format iface=%q phy=%q line=%q\n' \
            "$iface" "$phy" "$first_line" >&2
          exit "$status"
        fi
        cur=$((16#''${BASH_REMATCH[1]}))

        next=$((cur | ips_bit))
        if [ "$next" -ne "$cur" ]; then
          printf '0x%x\n' "$next" > "$dm_file"
          printf 'event=frame_dongle_ips_disabled iface=%q phy=%q prev=0x%x next=0x%x\n' \
            "$iface" "$phy" "$cur" "$next" >&2
        fi
        exit "$status"
      '';
    };
  in {
    boot.extraModprobeConfig = ''
      options rtw89_core disable_ps_mode=Y
    '';

    services.udev.extraRules = ''
      ACTION=="add|change", SUBSYSTEM=="net", DRIVERS=="rtw89_8852cu", RUN+="${frameDongleInit}/bin/steam-frame-dongle-init $name"
      ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="28de", ATTR{idProduct}=="2432", ATTR{power/control}="on"
    '';

    # NetworkManager sets power save again on every activation, and its
    # fallback when nothing is configured is "enable" (3), which would undo
    # the udev rule the moment it connects. 2 = disable.
    networking.networkmanager.settings = lib.mkIf config.networking.networkmanager.enable {
      "connection-steam-frame-dongle" = {
        match-device = "driver:rtw89_8852cu";
        "wifi.powersave" = 2;
      };
    };
  }))

  (lib.mkIf (cfg.enable && cfg.frameDongle.preserveMacAddress) {
    # Named [device-*] and [connection-*] sections take precedence over the
    # bare [device] / [connection] defaults in NetworkManager.conf(5).
    networking.networkmanager.settings = lib.mkIf config.networking.networkmanager.enable {
      "device-steam-frame-dongle" = {
        match-device = "driver:rtw89_8852cu";
        "wifi.scan-rand-mac-address" = false;
      };
      "connection-steam-frame-dongle" = {
        match-device = "driver:rtw89_8852cu";
        "wifi.cloned-mac-address" = "permanent";
      };
    };
  })
  ];
}
