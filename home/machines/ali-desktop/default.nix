{ config, lib, osConfig, pkgs, inputs, ... }: {
  imports = [
    ./audio-mode
    ./easyeffects
    ./pipewire-camera-bridges
    ./vr-games.nix
    ../../programs/linux-only/obs-desktop-audio
    ../../programs/linux-only/steam-command-runner
    ../../programs/linux-only/sunshine-wrappers
    ../../programs/linux-only/steam-stream-mode
    ../../programs/linux-only/uhk-keymaps
    # Disabled location-based audio settings (desktop doesn't move)
    # ./location-detection
    # ./audio-context
  ];

  custom.noctalia.settings = {
    # The 5120x1440 DP-2 monitor has no backlight; it dims over DDC/CI.
    brightness.enable_ddcutil = true;

    # Login box placed in the Settings menu for DP-2.
    lockscreen_widgets = {
      enabled = false;
      schema_version = 2;
      widget_order = [ "lockscreen-login-box@DP-2" ];
      grid = {
        cell_size = 16;
        major_interval = 4;
        visible = true;
      };
      widget."lockscreen-login-box@DP-2" = {
        type = "login_box";
        output = "DP-2";
        box_height = 196.0;
        box_width = 810.0;
        cx = 2560.0;
        cy = 1317.0;
        placement_height = 1440.0;
        placement_width = 5120.0;
        rotation = 0.0;
        settings = {
          center_password_text = false;
          layout = "regular";
          show_caps_lock = true;
          show_keyboard_layout = true;
          show_login_button = true;
          show_media = true;
          show_password_reveal = true;
          show_session_buttons = true;
          show_unlock_hint = true;
          show_weather = true;
        };
      };
    };
  };

  modules.vr.enableOpenSourceVR = true;
  # The quality and fast profiles take nearly all 16 GiB of VRAM.
  modules.vr.session.stopLocalLlm = true;
  modules.vr.steamvrSettings = {
    driver_vrlink = {
      # SteamVR's own default is false for both -- re-enabled here because
      # this host wants them on. A beta build (25664061) segfaulted vrserver
      # within ~5-9s whenever both were on at once with no HMD connected yet
      # (coredump: null-pointer call inside driver_vrlink.so); Valve has
      # since rolled that build back off the beta branch, and the current
      # build (confirmed 2026-10-02) runs both enabled without crashing.
      enableEncryption = true;
      enableQoS = true;
      # Default is false; this host wants the image sharpened.
      useSharpening = true;
    };
    steamvr = {
      # Lets SteamVR run with no HMD attached -- this host runs it that way
      # often (Steam Frame streaming, WiVRn as the alternate OpenXR runtime).
      allowDisplayLockedMode = true;
      # Async reprojection on (SteamVR's default). It was off from when it
      # didn't work on Linux; vrcompositor-launcher has had cap_sys_nice
      # (steamvr-setcap) for the high-priority queue it needs since, and
      # SteamVR's Linux async support has been reworked. Set back to true
      # if frame timing or stability gets worse.
      disableAsync = false;
      mirrorViewDisplayMode = 0;
      showMirrorView = true;
      showAdvancedSettings = true;
    };
    userinterface.StatusAlwaysOnTop = true;
  };
  # 16 GiB RX 9070 XT: one model at a time, loaded on demand. A q8_0 KV
  # cache doubles each context for the VRAM f16 took, at the same speed
  # (measured 2026-09-25, VRAM total / shared memory / generation):
  #   small,   32k q8_0: 8.5 GiB / 287 MiB / 71 tok/s (Qwen3.5-9B; Qwen3-8B
  #            before it took 9.8 GiB / 544 MiB / 81 tok/s)
  #   small with MTP (draft length 2), 32k q8_0, measured 2026-10-18: 7.9 GiB
  #            of its own (10.6 GiB total on a desktop idling at 2.7 GiB) / 127 tok/s
  #   quality,  8k f16: 15.9 GiB / 499 MiB / 34 tok/s; 16k q8_0: 16.0 GiB / 516 MiB / 34 tok/s
  #   quality, 24k q8_0 fits with 54 MiB spare; 32k spills to system RAM
  #   (shared 1.2 GiB) and drops to 23 tok/s.
  #   fast,    32k q8_0: 14.7 GiB / 278 MiB / 127 tok/s
  # fast is a mixture-of-experts model: 35B parameters, 3B used per token,
  # so it runs faster than small and did better on every task it was given
  # (home/skills/delegation/delegate-to-local.md). small is the one that
  # fits beside a game.
  # vramMiB is each profile's own use, rounded up to 100 MiB: its total less
  # the ~1.1 GiB the desktop uses. Quality measured 14,910 MiB and fast
  # 13,868 MiB (sysfs mem_info_vram_used, loaded and after a request, less
  # the idle desktop's ~1,140 MiB, 2026-09-25). The switch fit check's
  # estimate put them at 16.7 and 15.8 GiB and refused both on an idle
  # desktop. The check adds no margin to a measured value, and an idle
  # desktop leaves about 15,170 MiB free, so both only load with nothing
  # else on the GPU.
  modules.delegateToLocal.profiles = let
    q8Cache = [ "--flash-attn" "on" "--cache-type-k" "q8_0" "--cache-type-v" "q8_0" ];
    # The Qwen3.5 and 3.6 cards' coding and agent settings (vendor-reported);
    # llama-server's defaults are temp 0.8, top-k 40, min-p 0.05. The 3.8 card
    # asks for temp 1.0 instead, so `quality` builds its own.
    sampling = temp: [ "--temp" temp "--top-p" "0.95" "--top-k" "20" "--min-p" "0" ];
    codingSampling = sampling "0.6";
  in {
    fast = {
      model = pkgs.llama-models.qwen3-6-35b-a3b-ud-iq3-s.modelFile;
      launchArgs = [ "--gpu-layers" "999" "--ctx-size" "32768" "--jinja" ] ++ codingSampling ++ q8Cache;
      vramMiB = 13900;
      description = "Qwen3.6-35B-A3B UD-IQ3_S (MoE), ~12.7 GiB, 127 tok/s: new files, edits and review fixes from a spec";
    };
    small = {
      model = pkgs.llama-models.qwen3-5-9b-mtp-q6-k.modelFile;
      # Draft length 2 to 4 all gave 125 to 130 tok/s and 5 gave 114; 2 had
      # the highest acceptance (83%) and the least wasted draft work.
      launchArgs = [ "--gpu-layers" "999" "--ctx-size" "32768" "--jinja" "--spec-type" "draft-mtp" "--spec-draft-n-max" "2" ] ++ codingSampling ++ q8Cache;
      # Measured 2026-10-18: 10,818 MiB loaded after a request less 2,775 idle.
      vramMiB = 8100;
      description = "Qwen3.5-9B Q6_K with MTP speculative decoding, ~7.2 GiB, 127 tok/s: small edits and lookups; fits beside a game";
    };
    quality = {
      model = pkgs.llama-models.qwen3-8-27b-ud-q3-k-xl.modelFile;
      launchArgs = [ "--gpu-layers" "999" "--ctx-size" "16384" "--jinja" ] ++ sampling "1.0" ++ q8Cache;
      # Measured 2026-10-08 on build 11429: 12.71 GiB loaded less the idle
      # desktop, plus ~22 MiB after a request, rounded up. The Qwen3.6-27B
      # this replaced needed 15,000 and was refused on an ordinary desktop.
      vramMiB = 13100;
      # Thinking mode stays on, so replies are long: 37 tok/s decode, and
      # the benchmark's agent tasks took 20 to 160 s (median 45 s).
      description = "Qwen3.8-27B UD-Q3_K_XL, ~12.2 GiB, 37 tok/s: reading code, harder reasoning; thinking on, so replies take a minute or more";
    };
  };
  modules.subnauticaVR = {
    enable = true;
    # Subnautica lives on the secondary Steam library on this host, not the
    # module's ~/.local/share/Steam default — confirmed via appmanifest_264710.acf
    # and the steam-command-runner shim log showing the real launched exe path.
    steamLibraryPath = "/media/steam-games-1/SteamLibrary";
  };
  modules.beatsaber = {
    enable = true;
    # Beat Saber (appid 620980) lives in the secondary library folder, not
    # the default ~/.local/share/Steam (that one holds a different library,
    # see modules.vr.steamLibraryRoots below -- two libraries on the same
    # drive). Overrides the module default entirely, so list both.
    steamLibraryRoots = [
      "${config.home.homeDirectory}/.local/share/Steam"
      "/media/steam-games-1/SteamLibrary"
    ];
  };
  # Lands unstuff PRs labelled queue:ready through one batched CI run
  # (decision git/0004). The checkout below is used only by the train.
  modules.mergeTrain.repos.unstuff = {
    repo = "alisonjenkins/unstuff";
    worktree = "${config.home.homeDirectory}/git/merge-trains/unstuff";
    sshAuthSock = "${config.home.homeDirectory}/.1password/agent.sock";
  };

  # Photon lands PRs labelled queue:ready the same way, replacing its own
  # one-PR-at-a-time queue. requiredChecks stays empty, so every check a PR
  # reports counts. full ci runs on the train PR and is the check that matters
  # there, so the train waits for it by name.
  modules.mergeTrain.repos.photon = {
    repo = "alisonjenkins/photon";
    worktree = "${config.home.homeDirectory}/git/merge-trains/photon";
    trainMustRun = [ "full ci" ];
    sshAuthSock = "${config.home.homeDirectory}/.1password/agent.sock";
    # Runs on the module's 2-minute default. Runs cannot overlap: the service
    # is a oneshot, so a timer tick while a train is still waiting on CI
    # starts nothing, and the script's run lock covers a manual start.
  };

  modules.helldivers2Mods = {
    enable = true;
    # Helldivers 2 lives in the same secondary library as Beat Saber (see
    # helldivers2-frame-generation memory: bin/helldivers2.exe under
    # /media/steam-games-1/SteamLibrary/steamapps/common/Helldivers 2).
    steamLibraryRoots = [
      "${config.home.homeDirectory}/.local/share/Steam"
      "/media/steam-games-1/SteamLibrary"
    ];
  };

  # Remote Play captures a whole output and Steam only ever asks the portal
  # for monitors, so on the 5120x1440 ultrawide a Deck received about 1280x360
  # of content inside its 800-line frame, showing whatever was on screen. The
  # niri virtual output declared in custom.niri.virtualOutputs is turned on and
  # resized for the client, and the game is moved onto it, leaving DP-2 alone.
  custom.steamStreamMode = {
    enable = true;
    # niriPackage is set from the host config, where the patched package the
    # session actually runs is in scope — `niri msg` has to match the running
    # compositor, and virtual output support is a patch rather than upstream.
    # Taken from the output's own declaration so the watcher cannot resize it
    # to a shape the output was not declared with.
    defaultWidth = config.custom.niri.virtualOutputs.steam.width;
    defaultHeight = config.custom.niri.virtualOutputs.steam.height;
    refresh = config.custom.niri.virtualOutputs.steam.refresh;
    # The MacBook streams to headphones; everything else gets a plain
    # downmix until its speakers or headphones are known.
    audio.clients."ali-mba" = "binaural";
  };

  home.packages = [
    pkgs.nbt-studio
    # Both are in the runner's vr.preCommand below; here for use by hand.
    pkgs.steamvr-ready
    pkgs.vcache-run
    # Provides uhk-switch-keymap, used by the pre_launch/post_exit hooks
    # below. The gamescope shim below is symlinked separately by name
    # rather than exposed via this package, so this doesn't duplicate it.
    inputs.steam-command-runner.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];

  programs.obs-studio.declarative = {
    # obs-start-stream / obs-stop-stream drive OBS through obs-do, which
    # talks to obs-websocket on its default port.
    websocket.settings = {
      server_enabled = true;
      server_port = 4455;
      auth_required = true;
    };

    profiles.Untitled = {
      basic = {
        Output.Mode = "Advanced";
        AdvOut.Encoder = "ffmpeg_vaapi_tex";
      };
      streamEncoder = {
        # The Raphael iGPU, not the RX 9070 (pci-0000:03:00.0-render).
        vaapi_device = "/dev/dri/by-path/pci-0000:1a:00.0-render";
        rate_control = "VBR";
        bitrate = 10000;
        maxrate = 12000;
        keyint_sec = 2;
      };
      service = {
        type = "rtmp_custom";
        settings.server = "rtmp://stream.redwood-guild.com:1935/app";
      };
    };

    # device_id is camera-fanout slot 5's fixed node name (1080p60 raw);
    # OBS's PipeWire camera source cannot use the camera's MJPEG.
    sceneCollections.Untitled.sources."Webcam source" = {
      id = "pipewire-camera-source";
      settings.device_id = "${osConfig.modules.virtual-cameras.nodeNamePrefix}5";
    };

    # The default "Desktop Audio" slot records the whole default sink; capture
    # only streams that steamCommandRunner.innerEnv tags as obs-game.
    sceneCollections.Untitled.audioSlots.DesktopAudioDevice1 = {
      name = "Game Audio";
      id = "pipewire-audio-capture-application";
      settings.TargetName = "obs-game";
    };

    # Whole-desktop recording without voice chat. The audio is the sink
    # custom.obsDesktopAudio fills, which is where the exclusions live.
    sceneCollections.Untitled.scenes.Desktop = [
      {
        name = "Desktop screen";
        id = "pipewire-screen-capture-source";
      }
      {
        name = "Desktop audio";
        id = "pulse_output_capture";
        audio = true;
        settings.device_id = "${config.custom.obsDesktopAudio.sink}.monitor";
      }
    ];
  };

  # Rules match properties read off live streams with pw-dump. Game Audio is
  # a global OBS slot that records in every scene, so the game is excluded
  # here or it would be mixed in twice. A browser tab shares its process's
  # binary and app name, so Element Call is matched on the tab title instead.
  custom.obsDesktopAudio = {
    enable = true;
    exclude = [
      { "application.process.binary" = "Discord"; }
      { "application.name" = "^ringrtc$"; }
      { "node.name" = "^obs-game$"; }
      { "media.name" = "^Element Call"; }
    ];
  };

  # obs-gamecapture LD_PRELOADs obs-vkcapture's Vulkan/GL hook so OBS's Game
  # Capture source can find any game launched through steam-command-runner,
  # without adding it per-game as a Steam launch option.
  programs.steamCommandRunner = {
    enable = true;
    preCommand = "obs-gamecapture gamemoderun";
    # Not gamemoderun: its GPU level "high" would replace the VR session's
    # LACT profile, which needs "manual" (docs/adr/0081).
    vr.preCommand = "${lib.getExe pkgs.steamvr-ready} obs-gamecapture ${lib.getExe pkgs.vcache-run}";
    defaultProton = "DW-Proton Latest";
    shimDebug = true;
    innerEnv = {
      MANGOHUD = "1";
      # Names the game's audio stream for OBS's app audio capture. libpulse
      # applies the override to the context, so Proton's winepulse inherits it
      # and node.name becomes obs-game (docs/adr/0053).
      PULSE_PROP_OVERRIDE = "application.name=obs-game";
    };
    gamescopeArgs = "-w 2560 -h 1440 -W 2560 -H 1440 -b --rt --hdr-enabled --hdr-debug-force-support --force-grab-cursor -F fsr -r 120";
    # Almost every launch here goes through gamescope, so the module default
    # of skipping preCommand under gamescope would silently drop the
    # obs-gamecapture wrap for nearly all games.
    gamescopeSkipPreCommand = false;

    # Follows the active game with the matching UHK keymap: HD2's stratagem
    # macros while it's running, back to the daily-driver QWERTY keymap on
    # exit. uhk-switch-keymap auto-discovers the connected UHK, so this
    # doesn't need a device id.
    games."553850" = {
      hooks.pre_launch.command = "uhk-switch-keymap HD2";
      hooks.post_exit.command = "uhk-switch-keymap QWR";
      # HD2's Stingray engine takes no resolution argument, so a streamed
      # launch rewrites its saved resolution to the client's for the run and
      # puts it back on exit (runner ADR 0011).
      stream_resolution_rules = [{
        file = "{prefix}/drive_c/users/steamuser/AppData/Roaming/Arrowhead/Helldivers2/user_settings.config";
        pattern = "(?m)^(\\s*(?:screen|render)_resolution = \\[\\s*)\\d+(\\s+)\\d+";
        replacement = "\${1}{width}\${2}{height}";
      }];
    };

    # Road Rash (1995 DirectDraw, DW-Proton) needs gamescope even while
    # streaming. Launched directly on the streamed output it asks for an
    # exclusive fullscreen mode at the whole X screen's size (5120x1440),
    # niri tiles it back to the output's size, and it draws only black
    # (seen live from a Steam Frame, 2026-11-29: three streamed launches
    # black, the same game through gamescope on DP-2 drawing its menu).
    # gamescope fakes the mode change, and the shim still sizes it to the
    # stream target. Steam then captures the desktop rather than the game
    # window (steam-command-runner ADR 0007), which suits a 2D game.
    games."2448570".stream_bypass_gamescope = false;

    # Forza Horizon 6: ForzaTech takes no resolution argument either, and
    # left at its saved 1024x768 it drew a small corner of the streamed
    # output. Same rewrite-and-restore as HD2, on its UserConfigSelections.
    games."2483190".stream_resolution_rules = [{
      file = "{prefix}/drive_c/users/steamuser/AppData/Local/ForzaHorizon6/LocalStorage_Shared/ForzaUserConfigSelections/UserConfigSelections";
      pattern = "(<ResolutionWidth value=\")\\d+(\"/>\\s*<ResolutionHeight value=\")\\d+";
      replacement = "\${1}{width}\${2}{height}";
    }];

    # Subnautica (264710): syncs the subnautica-vr-mods payload (see
    # modules.subnauticaVR above) before every launch. hooks.pre_launch
    # waits for the sync to finish (steam-command-runner's own `wait = true`
    # default) before continuing — not for it to succeed; a failed hook is
    # logged and the launch proceeds regardless, so a sync failure needs
    # checking for in the runner's own log, not assumed caught here.
    # gamescope_enabled = false: hooks only fire via the gamescope-shim
    # launch path (src/shim/gamescope.rs), which always execs the real
    # gamescope binary once Steam's routed the launch through it —
    # gamescope_enabled only gates whether the configured gamescopeArgs
    # (HD2's ultrawide/HDR/FSR tuning) get applied, not whether gamescope
    # runs at all. So this still wraps Subnautica in a bare, argument-less
    # gamescope rather than skipping it — harmless here, since SteamVR's own
    # OpenVR compositor renders straight to the headset, bypassing gamescope
    # entirely; gamescope only ever sees the flatscreen mirror window.
    games."264710" = {
      gamescope_enabled = false;
      hooks.pre_launch.command = "subnautica-vr-mod-sync";
      # SubmersedVR checks the active XR runtime at startup and refuses to
      # initialize (silently, past a log line) on anything it doesn't
      # recognize as SteamVR — a Quest 2 heads on this as an Oculus runtime
      # without this flag, per upstream's README. Confirmed live: BepInEx's
      # own log showed "SubmersedVR only supports SteamVR!" until this was
      # added.
      game_args = "-vrmode openvr";
      # subnautica-vr-mod-sync's own WINEDLLOVERRIDES export only applies
      # when it execs the game itself; a pre_launch hook doesn't exec
      # anything, so the override has to be set here instead. Composed
      # from the global env the same way the script composes its own
      # runtime WINEDLLOVERRIDES, so a global override set above isn't
      # silently clobbered by this per-game one.
      env.WINEDLLOVERRIDES =
        let
          globalOverride = config.programs.steamCommandRunner.env.WINEDLLOVERRIDES or "";
        in
        "winhttp=n,b" + lib.optionalString (globalOverride != "") ";${globalOverride}";
    };
  };

  programs.uhkKeymaps.enable = true;

  # The module above writes the runner's config; this puts the runner itself
  # where Steam's launch chain will find it. It intercepts `gamescope` to
  # apply per-game arguments while keeping the Steam overlay and stop button
  # working, and only does so under the name `gamescope` from ~/.local/bin,
  # which precedes the system profile in PATH — installing it via
  # home.packages would expose it under its own name and never be reached.
  # Previously a symlink to a debug build inside a working tree, so every
  # game's launch chain depended on an unpinned binary.
  home.file.".local/bin/gamescope".source =
    "${inputs.steam-command-runner.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/steam-command-runner";
}
