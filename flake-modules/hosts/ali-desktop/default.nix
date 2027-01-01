{ inputs, self, ... }:
let
  system = "x86_64-linux";
  lib = inputs.nixpkgs.lib;
  inherit (self) outputs;
  # Narrow source scoped to patches/ only: `self + "/path"` points into the
  # single store path Nix copies for the WHOLE flake tree, so any commit
  # anywhere in the repo changes that path's hash and invalidates every
  # derivation that patches off of it (niri/bubblewrap rebuild from source on
  # every switch even when the patch itself is untouched). builtins.path
  # re-hashes just this subdirectory, so only a change under patches/
  # triggers a rebuild.
  patchesDir = builtins.path { path = self + "/patches"; name = "nix-config-patches"; };
  bluetoothMacs = {
    sonyHeadset = "88:C9:E8:06:5E:9C";
  };
  # The binaural spatializer's input and output are both pinned via
  # `node.dont-reconnect`/`target.object` (see binauralSurround below).
  # Session policy normally re-links them on its own, but as a fallback in
  # case a relink is ever missed, every known way either link can drop (see
  # services.audio-context-suspend, services.audio-usb-reconnect-heal, and
  # modules.vr.extraRelinkPorts below) shares this one list to restore.
  binauralLinks = let
    scarlettOut = "alsa_output.usb-Focusrite_Scarlett_2i2_4th_Gen_S2R68MK3712AC3-00.pro-output-0";
  in [
    {
      output = "effect_output.binaural71:output_FL";
      input = "${scarlettOut}:playback_FL";
    }
    {
      output = "effect_output.binaural71:output_FR";
      input = "${scarlettOut}:playback_FR";
    }
    # Broke 2026-09-20: WiVRn headset connect/disconnect churned nodes fast
    # enough to race WirePlumber's policy linker and drop this one instead,
    # which neither of the above services was watching for.
    {
      output = "easyeffects_sink:monitor_FL";
      input = "effect_input.binaural71:playback_FL";
    }
    {
      output = "easyeffects_sink:monitor_FR";
      input = "effect_input.binaural71:playback_FR";
    }
  ];
in {
  flake.nixosConfigurations.ali-desktop = lib.nixosSystem rec {
    specialArgs = {
      username = "ali";
      inherit inputs outputs;
    };
    modules = [
      { nixpkgs.hostPlatform = system; }

      # Custom modules via flake outputs
      self.nixosModules.ali-desktop-hardware
      self.nixosModules.desktop-1password
      self.nixosModules.desktop-aws-tools
      self.nixosModules.desktop-base
      self.nixosModules.desktop-greetd-regreet
      self.nixosModules.desktop-kde-connect
      self.nixosModules.desktop-kubernetes
      self.nixosModules.desktop-local-k8s
      self.nixosModules.desktop-media
      self.nixosModules.podman
      # Imported but never enabled: modules.desktop-wm-plasma6.enable would
      # take displayManager.defaultSession = "plasma", and niri stays the
      # default here. Its stylix qt/kvantum fix is keyed on the upstream
      # services.desktopManager.plasma6.enable instead, which this host does
      # set — but only if the module is in the list at all.
      self.nixosModules.desktop-wm-plasma6
      self.nixosModules.audio-context-suspend
      self.nixosModules.tpm-resume-rebind
      self.nixosModules.wifi-regdom-from-timezone
      self.nixosModules.audio-usb-reconnect-heal
      self.nixosModules.base
      self.nixosModules.camera-resume
      self.nixosModules.desktop
      self.nixosModules.docker
      self.nixosModules.locale
      self.nixosModules.niks3-cache-push
      self.nixosModules.claude-scratch
      self.nixosModules.nohang
      self.nixosModules.opentrack
      self.nixosModules.uresourced
      self.nixosModules.virtual-cameras
      self.nixosModules.hardware-scarlett-mixer
      self.nixosModules.hardware-aquaero-ctl
      self.nixosModules.rocm
      self.nixosModules.servers
      self.nixosModules.sunshine
      self.nixosModules.tts
      self.nixosModules.vr

      # External flake modules
      inputs.nix-flatpak.nixosModules.nix-flatpak
      inputs.nur.modules.nixos.default
      inputs.sops-nix.nixosModules.sops
      inputs.home-manager.nixosModules.home-manager

      # Home-manager configuration
      ({ config, lib, pkgs, ... }: {
        nixpkgs.overlays = [
          self.overlays._1password
          self.overlays.python-lsp-server-jedi-relax
        ];

        # Must be a single executable: home-manager word-splits
        # $HOME_MANAGER_BACKUP_COMMAND and appends the target as $1.
        home-manager.backupCommand = lib.getExe pkgs.hm-backup-file;
        home-manager.useGlobalPkgs = true;
        home-manager.useUserPackages = true;
        home-manager.users.${specialArgs.username} = {
          imports = [ self.homeModules.home-linux self.homeModules.vr self.homeModules.subnautica-vr self.homeModules.beatsaber self.homeModules.helldivers2-mods self.homeModules.delegate-to-local self.homeModules.memory-recall self.homeModules.observability-stack self.homeModules.overseer self.homeModules.printing-3d self.homeModules.merge-train self.homeModules.worktree-tidy self.homeModules.kobo-sync ];

          programs.rea.enable = true;
          modules.printing3d.enable = true;

          # Local Loki, Tempo, Prometheus and Grafana for Claude Code token spend.
          # Design: specs/007-local-observability-stack.
          modules.observabilityStack.enable = true;
          modules.overseer.enable = true;

          # Batches PRs labelled queue:ready into one tested train and
          # fast-forwards main to it (decision git/0004). Its checkout is a
          # clone used by nothing else, never ~/git/personal/nix-config.
          # flake-check and cve-scan are the PR gates of docs/update-policy.md.
          modules.mergeTrain.package = pkgs.merge-train;
          modules.mergeTrain.repos.nix-config = {
            repo = "alisonjenkins/nix-config";
            worktree = "/home/${specialArgs.username}/git/merge-trains/nix-config";
            requiredChecks = [ "flake-check" "cve-scan" ];
          };

          # rust-analyzer once grew this service to 47 GiB. The caps leave room
          # for several workspaces and end a runaway before it fills swap
          # (ADR 0086).
          systemd.user.services.lspmux.Service = {
            MemoryHigh = "14G";
            MemoryMax = "16G";
            MemorySwapMax = "4G";
          };

          # Removes landed worktrees and branches under ~/git every day (ADR 0081).
          modules.worktreeTidy.enable = true;
          # Long-lived build and mutation-test folders: they sit on commits
          # already in main, so they look finished when they are not.
          modules.worktreeTidy.keep = [
            "dev-hot"
            "mut-confirm"
            "009-0b-mutants"
            "agent-a90848c49ff8790f7"
          ];

          # Kobo Libra Colour annotations into the vault over Wi-Fi.
          # Kobo side: Cobalt setup (SSH key ~/.ssh/kobo_cobalt).
          modules.koboSync.enable = true;

          # Trial: injects matching memories and skill sections and logs scores
          # (never prompts) to ~/.local/state/memory-recall/recall.jsonl; read it with
          # `memory-recall log-summary`. Decision criteria: specs/006-embedding-memory-recall.
          modules.memoryRecall = {
            enable = true;
            memoryDir = "/home/${specialArgs.username}/.claude/projects/-home-${specialArgs.username}-git-personal-nix-config/memory";
            skills.enable = true;
            # Builds push the load average past 20 and the hooks' 3 s embed timeout
            # then blocks prompts; keyword matches beat a stopped session.
            onUnavailable = "keyword";
            # Cuts the skill listing from about 4,200 to 1,200 tokens; the full
            # descriptions come back through the skills hook (ADR 0038).
            skills.shortListing.enable = true;
            # The memory hook stays on: in past sessions Claude opened a memory file
            # for 3% of prompts and for none of 57 where one was labelled helpful, so
            # the hook is the only thing that puts a memory in front of it. The
            # catalogue stays off: MEMORY.md is the descriptive index, because its
            # lines carry facts Claude does not open the file for.
          };

          home.packages = [
            pkgs.lmstudio
            pkgs.blood-lang
            # Used by home/skills/git/worktrees.md to clean up landed branches.
            pkgs.worktree-tidy
            # Required by home/skills/delegation/scripts/switch-local-profile.sh
            # and list-local-profiles.sh (mikefarah/yq, parses profiles.toml).
            pkgs.yq-go
            # nixpkgs' plain llama-cpp is CPU-only — this GPU (RX 9070, RDNA4)
            # needs the Vulkan override to actually offload layers via
            # --n-gpu-layers. Verified live: this exact override is cached on
            # cache.nixos.org (no compile), and the resulting llama-server
            # links libggml-vulkan.so.0 + libvulkan.so.1. ROCm was considered
            # and rejected as the default here (see
            # home/skills/delegation/delegate-to-local.md and
            # docs/powerinfer-rocm-benchmark.md) — RDNA4 ROCm 7.2's HIP
            # inference has a known GPU-never-idles bug; a mitigation
            # (-DGGML_HIP_GRAPHS=OFF) was confirmed live to fix it, but
            # nixpkgs' rocmSupport override doesn't set that flag. Vulkan
            # (RADV) has no such issue here and needs no extra flags.
            #
            # From nixpkgs master, not the pinned release channel: unstable's
            # llama.cpp was b9190, whose tool-call parser drops one leading
            # space from every parameter value (fixed in b9644, llama.cpp PR
            # #24624), corrupting an edit tool's oldString and newString.
            # Master's is build 11429, the build the local-llm-setup
            # benchmark used (2026-10-08). Qwen3.8-27B also loads and answers
            # a simple prompt on b9190; it was only benchmarked on 11429. Go
            # back to pkgs.llama-cpp once the channel is past b9644.
            pkgs.llama-cpp-vulkan
          ];
          # The session's niri, which carries the virtual output patch. `niri
          # msg` must match the running compositor: the IPC is versioned with
          # it, and virtual outputs are a patch rather than an upstream
          # feature, so the unpatched package would lack the subcommand.
          custom.steamStreamMode.niriPackage = config.programs.niri.package;

          # Keeps the named workspaces on the ultrawide. The KVM switching
          # away disconnects DP-2, and without a home output niri moves every
          # workspace to whatever is left — the streaming virtual output —
          # and does not move them back when it returns.
          custom.niri.workspaceOutput = "DP-2";
          # "game" is excluded because the pin wins over everything else. The
          # streaming service moves that whole workspace to the streamed
          # output for the duration of a stream, and a pinned workspace is
          # dragged straight back: the move logged success and the workspace
          # was on DP-2 again moments later, taking the game with it and
          # leaving the client watching an empty output.
          #
          # Moving the game per window instead does not rescue it -- that was
          # tried, and the window stays on its workspace when the workspace
          # goes home. The cost of excluding it is that "game" does not return
          # to DP-2 by itself after a KVM switch; the service puts it back when
          # a stream ends, including when it finds it stranded with no
          # recorded home.
          custom.niri.workspaceOutputExclude = [ "game" ];

          # DP-2's position is pinned so the output layout is the same every
          # session. extest's Remote Play input mapping
          # (patches/extest-remote-play-relative-motion.patch) follows live
          # output geometry and stays correct if outputs move; the pin only
          # keeps the coordinates it logs predictable when debugging. Comments
          # stay out of the KDL string: KDL uses //, and a # fails the whole
          # config.
          custom.niri.extraOutputs = ''
            output "DP-2" {
                variable-refresh-rate
                position x=0 y=0
            }
          '';

          # The output Remote Play clients are given. Declared rather than
          # created on demand so it is in place before Steam resolves the
          # capture source it remembers, and so it survives a niri restart.
          # Sized for the Steam Deck to begin with; a client with a different
          # panel is served by resizing it rather than replacing it, which
          # would invalidate that remembered source.
          custom.niri.virtualOutputs.steam = {
            width = 1280;
            height = 800;
            # The OLED Deck's panel. Caps the rate the client can be sent at.
            refresh = 90;
          };

          programs.scopebuddy = {
            enable = true;
            # -O DP-2 required: scopebuddy errors "Primary display not supported!"
            # without --prefer-output on compositors with no primary-display
            # concept — niri (Smithay-based) and the wlroots ones (river/sway/
            # hyprland). niri is NOT wlroots; both just lack a primary display.
            # -b (borderless) NOT -f (fullscreen): a 2560x1440 borderless window
            # on the 5120x1440 G9 leaves the rest of the screen visible. With -f,
            # gamescope scales/centers the 2560 output across the 5120 panel and
            # --force-grab-cursor then confines the pointer to a mismatched centre
            # sub-box (gamescope #1748/#1086). -b keeps output=render=window=2560
            # so force-grab maps 1:1 and menus stay reachable.
            gamescopeArgs = "-O DP-2 -W 2560 -H 1440 -w 2560 -h 1440 -r 120 -b --force-grab-cursor";
            autoHdr = true;
            autoVrr = false;
          };

          # Frame generation as a power saver: cap the game at 60 in its own
          # settings, present 120 on the G9. lsfg-vk forces V-Sync itself, so
          # VRR stays off for these games (VRR is unsupported by the layer).
          programs.lsfg-vk = {
            enable = true;
            profiles."Helldivers 2 2x [Performance]" = {
              # Disabled: active_in emptied so the profile no longer matches
              # helldivers2.exe. Settings kept for easy re-enable.
              active_in = [ ];
              multiplier = 2;
              flow_scale = 0.75;
              performance_mode = true;
            };
          };

          # Samsung G9 (DP-2) tops out at 120Hz; caps games at 116fps so VRR
          # stays engaged instead of bouncing off the vsync ceiling.
          custom.mangohud.displayMaxRefresh = 120;
          custom.mangohud.firstVulkanLayer = true;

          # Audacity's "JACK Audio Connection Kit" host routes through
          # pipewire-jack, which needs exact buffer/quantum agreement with
          # the whole PipeWire graph -- another app causing a quantum
          # renegotiation shows up to Audacity as a false "dropout detected"
          # even with no real PipeWire xrun (confirmed: nothing in
          # `journalctl --user -u pipewire` during a reproduced dropout).
          # ALSA (via pipewire-alsa) is the more mature emulation path and
          # doesn't have this failure mode. Only Host is patched here:
          # PipeWire's ALSA plugin exposes one generic "pipewire"/"default"
          # PCM, not per-app named sources like "Easy Effects Source" (`aplay
          # -L` confirmed no such entry under ALSA), so RecordingDevice and
          # PlaybackDevice are left for Audacity's own device picker rather
          # than guessed at here.
          programs.audacity = {
            enable = true;
            audioIO.host = "ALSA";
          };

          # Forces OpenAL Soft to stereo output. Without this, OpenAL's
          # PulseAudio backend falls back to mono on the Scarlett 2i2's
          # pro-audio profile (aux0,aux1 channel map is not recognized),
          # causing crackling in Minecraft modpacks where many 3D sources
          # sum into a single channel and hit the limiter.
          programs.openal.enable = true;
        };
        home-manager.extraSpecialArgs =
          specialArgs
          // {
            hostname = "ali-desktop";
            cheapDelegate = "gemini";
            bluetoothHeadsetMac = bluetoothMacs.sonyHeadset;
            gitEmail = "1176328+alisonjenkins@users.noreply.github.com";
            gitGPGSigningKey = outputs.lib.sshKeys.primary;
            gitUserName = "Alison Jenkins";
            github_clone_ssh_host_personal = "github.com";
            github_clone_ssh_host_work = "github.com";
            primarySSHKey = "~/.ssh/id_personal.pub";
          };
      })

      # Radicle (https://radicle.dev): rad CLI and a user radicle-node.
      ({ outputs, username, ... }:
        let
          # download-server-1's seed node. The NID is the did:key form of
          # services.radicle.publicKey in download-server-1/default.nix.
          ds1Nid = "z6MkwCakXfqLii1SYN5ppGDspaaQmdfgpZJ7asvutBNP5G2o";
          ds1 = outputs.lib.homeLan.hosts.download-server-1;
        in
        {
          home-manager.users.${username} = {
            # Writes ~/.radicle/config.json read-only: change settings here,
            # not with `rad config set`. The identity in ~/.radicle/keys was
            # created as "codefairy", and rad auth needs the alias to match.
            programs.radicle = {
              enable = true;
              settings = {
                publicExplorer = "https://radicle.network/nodes/$host/$rid$path";
                # Matches the existing config: reach the network via ds1 only.
                preferredSeeds = [ ];
                node = {
                  alias = "codefairy";
                  connect = [ "${ds1Nid}@${ds1.ip}:8776" ];
                  # Seed only repos named with `rad seed`, never all of them.
                  seedingPolicy.default = "block";
                };
              };
            };
            # Off while download-server-1's node, its only peer, is off: it would
            # only retry the connection. The rad CLI and identity still work.
            services.radicle.node.enable = false;
          };
        })

      # home-storage-server-1's mergerfs pool over NFS at /media/storage.
      # Automounted on first access and unmounted after 10 idle minutes, so
      # boot never waits on hss1 and a down server only blocks the processes
      # that touch the mount. The export side, by this host's homeLan
      # address with root_squash, is in home-storage-server-1/default.nix.
      ({ outputs, username, ... }:
        let
          homeStorage = outputs.lib.homeStorage;
          hss1 = outputs.lib.homeLan.hosts.home-storage-server-1;
        in
        {
          fileSystems."/media/storage" = {
            device = "${hss1.ip}:/media/storage";
            fsType = "nfs";
            options = homeStorage.poolClientOptions ++ [
              "noauto"
              "_netdev"
              "x-systemd.automount"
              "x-systemd.idle-timeout=600"
              # Give up mounting after 30 s instead of the default 90, so a
              # file manager opening the path while hss1 is down fails fast.
              "x-systemd.mount-timeout=30"
              "x-systemd.after=network-online.target"
              "x-systemd.requires=network-online.target"
            ];
          };

          # NFS AUTH_SYS sends the client's gid list, so Alison needs the
          # same gids here as on hss1 to write where hss1 lets her (e.g.
          # Movies is radarr:movies 2775).
          users.groups = builtins.mapAttrs (_: gid: { inherit gid; }) homeStorage.aliGroups;
          users.users.${username}.extraGroups = builtins.attrNames homeStorage.aliGroups;
        })

      ({ config, pkgs, lib, outputs, username, ... }: {
        modules.niks3CachePush = {
          enable = true;
          authTokenFile = config.sops.secrets.niks3-token.path;
        };

        modules.desktop-1password.enable = true;
        modules.desktop-aws-tools.enable = true;
        modules.desktop-base.enable = true;
        modules.desktop-greetd-regreet = {
          enable = true;
          video.enable = true;
        };
        modules.desktop-kde-connect.enable = true;
        modules.desktop-kubernetes.enable = true;
        modules.desktop-local-k8s.enable = true;
        modules.desktop-media.enable = true;
        # Rootless podman for the observability stack only: no docker CLI shim or socket.
        modules.podman = {
          enable = true;
          dockerCompat = false;
          dockerSocket = false;
        };
        modules.virtual-cameras = {
          enable = true;
          source = "device";
          count = 7;
          cameraCard = "OBSBOT Tiny 2 Lite: OBSBOT Tiny";
          # Slot 1 is written by OBS, so camera-fanout skips it. Slots 5, 6 and
          # 7 are the only ones PipeWire sees; the rest default to hidden.
          # Slot 7 is the camera's own MJPEG for Photon, which decodes it.
          slots = {
            "1" = {
              fed = false;
              label = "OBS Virtual Camera";
            };
            "2".label = "Webcam - Zoom";
            "3".label = "Webcam - Spare";
            "4".label = "Webcam - opentrack";
            "5" = {
              width = 1920;
              height = 1080;
              framerate = 60;
              pipewire = true;
              label = "Webcam 1080p60 - OBS";
            };
            "6" = {
              pipewire = true;
              label = "Webcam - Browser";
            };
            "7" = {
              format = "mjpeg";
              pipewire = true;
              label = "Webcam MJPEG - Photon";
            };
          };
        };
        modules.opentrack = {
          enable = true;
          virtualCameraIndex = 4;
        };
        modules.nohang = {
          enable = true;
          enableDesktopNotifications = true;
          # The kind cluster's pods were killed instead of a 35 GiB
          # rust-analyzer (ADR 0086).
          preferLargestProcess = true;
          # Heavy parallel compiles (nix max-jobs × cores) spike memory PSI
          # while zstd reclaim fights the build for CPU — the preset's
          # full_avg10 soft threshold (40 held 30s) misreads this as OOM and
          # SIGTERMs a build job despite 125G of swap sitting mostly free.
          # Relax: higher pressure bar, longer sustain window.
          settingsOverride = {
            psi_excess_duration = "60";
            soft_threshold_max_psi = "60";
          };
        };

        # / is a 32G tmpfs; scratch files there end up filling swap (ADR 0086).
        modules.claudeScratch = {
          enable = true;
          directory = "/persistence/claude-tmp";
        };

        modules.uresourced.enable = true;
        # The Steam Frame's USB Wi-Fi dongle (rtw89_8852cu) joins the headset's
        # hidden network. On the world regdomain (no AP on this wired desktop
        # to learn the country from) every 5 GHz channel is passive-scan only
        # and 6 GHz is off; pinning GB from the timezone opens them.
        modules.wifiRegdomFromTimezone.enable = true;
        modules.base = {
          enable = true;
          enableImpermanence = true;
          bootLoader = "secure-boot";
          enableCachyOSKernel = true;
          pcr15Value = "7e6a73c51abc879e3b85cdfdd116192e4b4a1fd4ea810b180bfab548054858a4";
        };
        # max-jobs × cores = the 32 hardware threads; 8 × 16 oversubscribed 4x
        # (load ~79, CPU PSI some avg60 ~51%) and made the neotest check flake.
        nix.settings.cores = 8;
        nix.settings.max-jobs = 4;

        # SMART data for home-cluster's disk-health alerts, LAN only (the port
        # is opened on enp16s0 below). The other exporters stay off.
        modules.servers = {
          enable = true;
          openPrometheusFirewallPort = false;
          prometheus = {
            nodeExporter.enable = false;
            systemdExporter.enable = false;
            smartctlExporter.enable = true;
          };
        };
        # NVMe only: every internal disk is one, and an unplugged USB stick
        # would otherwise alert as a missing disk.
        services.prometheus.exporters.smartctl.extraFlags = [ "--smartctl.device-include=^nvme" ];

        # Adds to the profiles that modules.desktop enables.
        modules.kernelTuning.profiles = [ "gaming" ];
        modules.locale.enable = true;
        modules.docker.enable = true;
        modules.docker.enableQemuBinfmt = true;
        modules.rocm.enable = true;
        modules.tts.enable = true;

        # autoStart/capSysAdmin/openFirewall/package use modules.sunshine defaults
        modules.sunshine = {
          enable = true;

          applications = {
            env = {
              PATH = "$(PATH):$(HOME)/.local/bin";
            };
            apps = [
              {
                name = "Desktop";
                image-path = "desktop.png";
              }
              {
                name = "Steam Big Picture";
                detached = [
                  "sunshine-steam-bp"
                ];
                prep-cmd = [
                  {
                    undo = "setsid steam steam://close/bigpicture";
                  }
                ];
                image-path = "steam.png";
              }
              {
                name = "Steam Big Picture (TV 1080p)";
                detached = [
                  "sunshine-steam-bp"
                ];
                prep-cmd = [
                  {
                    do = "niri msg output DP-2 mode 1920x1080@120.000";
                    undo = "niri msg output DP-2 mode 5120x1440@119.999";
                  }
                  {
                    undo = "setsid steam steam://close/bigpicture";
                  }
                ];
                image-path = "steam.png";
                auto-detach = "true";
              }
              {
                name = "TV Desktop (1080p)";
                prep-cmd = [
                  {
                    do = "niri msg output DP-2 mode 1920x1080@120.000";
                    undo = "niri msg output DP-2 mode 5120x1440@119.999";
                  }
                ];
                image-path = "desktop.png";
              }
              {
                name = "TV Desktop (1440p)";
                prep-cmd = [
                  {
                    do = "niri msg output DP-2 mode 2560x1440@119.998";
                    undo = "niri msg output DP-2 mode 5120x1440@119.999";
                  }
                ];
                image-path = "desktop.png";
              }
              {
                name = "Gamescope 1080p";
                detached = [
                  "env ENABLE_GAMESCOPE_WSI=1 sunshine-gamescope 1080p"
                ];
                prep-cmd = [
                  {
                    undo = "pkill -f 'gamescope.*steam'";
                  }
                ];
                image-path = "steam.png";
              }
              {
                name = "Gamescope 1440p";
                detached = [
                  "env ENABLE_GAMESCOPE_WSI=1 sunshine-gamescope 1440p"
                ];
                prep-cmd = [
                  {
                    undo = "pkill -f 'gamescope.*steam'";
                  }
                ];
                image-path = "steam.png";
              }
            ];
          };
        };

        modules.vr = {
          enable = true;
          frameControl.enable = true;
          framePort.enable = true;
          frameDongle.disablePowerSave = true;
          frameDongle.preserveMacAddress = true;
          enableOpenSourceVR = true;
          codec = "av1";
          bitrate = 30000000;
          scale = 0.7;
          encoders = [
            {
              encoder = "vaapi";
              codec = "av1";
              width = 1.0;
              height = 0.25;
              offset_x = 0.0;
              offset_y = 0.0;
            }
            {
              encoder = "vaapi";
              codec = "av1";
              width = 1.0;
              height = 0.25;
              offset_x = 0.0;
              offset_y = 0.25;
            }
            {
              encoder = "vaapi";
              codec = "av1";
              width = 1.0;
              height = 0.25;
              offset_x = 0.0;
              offset_y = 0.5;
            }
            {
              encoder = "vaapi";
              codec = "av1";
              width = 1.0;
              height = 0.25;
              offset_x = 0.0;
              offset_y = 0.75;
            }
          ];
          extraRelinkPorts = binauralLinks;
          # Element Call's surround stream is pinned to the binaural chain,
          # so friends on a call are only heard in the Frame if its output
          # is also linked to the headset.
          steamLinkAudio.links = map (ch: {
            output = "effect_output.binaural71:output_${ch}";
            input = "vrlink-sink:playback_${ch}";
          }) [ "FL" "FR" ];
          # This host's SteamVR install lives on the second Steam library,
          # not ~/.local/share/Steam (see programs.steam.package below).
          steamLibraryRoots = [ "/media/steam-games-1/Steam" ];
          # GameMode does both of these for flat games, but VR games aren't
          # launched through gamemoderun. Same 80% cap GameMode uses.
          session.nixDaemonCpuQuota = "80%";
          session.gpuProfile = "VR";
        };

        modules.desktop = {
          enable = true;

          network.cakeMode = "besteffort";

          pipewire = {
            suspendTimeoutSeconds = 0;  # Never suspend audio devices — prevents crackle on resume
            alsaHeadroom = 2048;        # Extra headroom to absorb scheduling jitter under CPU load

            # The Scarlett 2i2 4th Gen's card offers only the Pro Audio profile
            # (no analog-stereo to fall back on), so its sink comes up as
            # aux0,aux1 — two channels with no speaker positions. Game engines
            # that choose their own output layout then guess: MECCHA CHAMELEON
            # negotiated quad (FL,FR,RL,RR) on a two-channel interface, folding
            # rear cues onto the front pair and killing directional hearing.
            channelPositions = {
              # No "\." escapes: SPA-JSON rejects them and drops the whole section.
              "~alsa_output.usb-Focusrite_Scarlett_2i2_4th_Gen.*pro-output-0" = [ "FL" "FR" ];
            };

            # Games render surround internally and fold it to stereo themselves
            # when the device only offers two channels — and that fold drops the
            # rear bus, so anything behind the player goes near-silent (measured
            # in HELLDIVERS 2: it negotiates full 7.1 the moment a 7.1 sink is
            # offered). This sink takes the discrete surround and binauralises
            # it instead. Pinned to the Scarlett so it cannot loop through
            # EasyEffects, which follows the default sink.
            # Positioned sinks in front of Steam's Remote Play sink, which
            # steam-stream-mode runs while a stream is live.
            remotePlaySinks = true;
            binauralSurround = {
              enable = true;
              outputNode = "alsa_output.usb-Focusrite_Scarlett_2i2_4th_Gen_S2R68MK3712AC3-00.pro-output-0";
              makeDefault = true;

              # Measured on this machine, 2026-08-14: the raw chain ran +19 dB
              # at 2.5 kHz with the bass 6 dB down (harsh and thin — the KEMAR
              # pinna resonance landing on top of the one the headphones already
              # produce). Fitted by iterating a nine-band bank against the
              # measured response until the residual stopped falling: 10.14 dB
              # rms deviation -> 2.92 dB, flat within +/-2 dB from 60 Hz to
              # 10 kHz. Mostly cuts, so the chain is quieter than bypass —
              # match levels before A/B-ing it.
              compensationEq = [
                { type = "bq_lowshelf";  freq = 100;   q = 0.7; gain = 4.4; }
                { type = "bq_peaking";   freq = 300;   q = 1.0; gain = -0.9; }
                { type = "bq_peaking";   freq = 700;   q = 1.0; gain = -1.9; }
                { type = "bq_peaking";   freq = 1400;  q = 1.2; gain = -2.2; }
                { type = "bq_peaking";   freq = 2500;  q = 1.0; gain = -18.0; }
                { type = "bq_peaking";   freq = 3800;  q = 1.4; gain = -4.9; }
                { type = "bq_peaking";   freq = 6000;  q = 1.2; gain = -2.8; }
                { type = "bq_peaking";   freq = 9000;  q = 1.2; gain = -5.4; }
                { type = "bq_highshelf"; freq = 13000; q = 0.7; gain = -9.7; }
              ];
              # Measured 2026-09-25 through the Remote Play copy of this
              # chain: 7.1 pink noise came out 7.1 dB below a plain stereo
              # downmix of the same signal (-28.9 vs -21.8 dBFS), and the Scarlett
              # at full gain was still too quiet at times. +7 dB matched it to
              # within 0.5 dB with peaks at 0.42 of full scale.
              outputGain = 2.24;
            };
          };

          # Nested (headless-backend) validation confirmed the mechanism: a
          # virtual output registers on org.gnome.Mutter.DisplayConfig and
          # ScreenCast exactly like a physical monitor, and negotiates the
          # requested resolution. See
          # docs/superpowers/specs/2026-08-25-niri-virtual-output-streaming-design.md
          # §5b for the full writeup. Flip back to false to revert to
          # unpatched upstream niri instantly if this goes bad.
          niriVirtualOutputs = true;

          gaming = {
            gpuVendor = "amd";
            cpuTopology = null;  # Let Wine auto-detect; "16:32" string was misparsed as bitmap index 32 (out of range on 32-thread host) → NULL deref in games (e.g. FH6 FHE01)
            enableDxvkStateCache = true;
            enableVkd3dShaderCache = true;
            dxvkHud = "0";  # Disable HUD for performance (use "fps" or "compiler" for debugging)
            enableLargeAddressAware = true;
            shaderCacheBasePath = "/media/storage1/.shader-cache";  # Different physical disk (nvme2n1 xfs) from game install (nvme3n1 btrfs 95% full) — avoids I/O queue contention causing texture-stream stutter
            # Steam's Wayland host capture for Remote Play is opt-in — the
            # client does not detect Wayland and enable the PipeWire capture
            # path on its own. Without this, Remote Play connects and carries
            # audio and input while the video stays black.
            steamExtraFlags = [ "-pipewire" ];
          };
        };


        services.tpm-resume-rebind.enable = true;

        services.audio-context-suspend = {
          enable = true;
          user = "ali";
          # Covers the 2026-08-21 case: this resume hook's own SUSPENDED-pcm
          # fix (cycling the Scarlett's card profile) recreates the card's
          # PipeWire nodes, which the dont-reconnect link doesn't survive.
          relinkPorts = binauralLinks;
        };

        # Covers the 2026-08-19 case: the Scarlett sits behind a USB switch
        # and briefly dropped mid-session, taking the same link with it.
        # Everything downstream still looked healthy (unmuted, RUNNING,
        # hw_ptr advancing); only the link itself was gone, and nothing
        # recreates it on its own.
        #
        # Deliberately relinks rather than restarting wireplumber: doing the
        # latter live-drops every active PipeWire stream, which is how a
        # Zoom call's mic got killed mid-session while chasing this same bug.
        services.audio-usb-reconnect-heal = {
          enable = true;
          user = "ali";
          devices = [
            {
              name = "Focusrite Scarlett 2i2 4th Gen";
              vendorId = "1235";
              productId = "8219";
            }
          ];
          expectedLinks = binauralLinks;
        };

        # S3 drops VBUS to the root hubs, so the OBSBOT re-enumerates on every
        # wake and moves /dev/videoN (video0 -> video2 on 2026-08-16). Give it
        # a fixed name, rebind its port if it fails to come back, and restart
        # the loopback feeders that died with the old node.
        services.camera-resume = {
          enable = true;
          user = "ali";
          devices = [
            {
              name = "OBSBOT Tiny 2 Lite";
              vendorId = "3564";
              productId = "fef9";
              symlink = "webcam";
              # 50 Hz mains: the camera defaults to a setting that flickers under UK lighting.
              controls.power_line_frequency = 1;
            }
          ];
          # The hub also drops on its own (no suspend), leaving the daemon
          # holding a dead device and the picture blank.
          restartUserUnits = [
            "camera-fanout.service"
          ];
        };

        # Pin the Scarlett's internal mixer matrix to unity so PipeWire is the
        # only software volume stage on the playback path. Also duplicate the
        # mic onto capture channel 2: only XLR/Line Input 1 (DSP 1) has a mic
        # connected, so capture channel 2 was reading DSP 2 -- an empty jack,
        # not the mic -- and any stereo consumer downstream (EasyEffects'
        # denoiser chain included) got real audio on the left and true
        # silence on the right. Root-caused via a stronger-model consult
        # after two failed PipeWire-level workarounds; verified against
        # /proc/asound and a raw amixer read on this exact card before
        # applying. Fixing it here, below PipeWire entirely, fixes every
        # consumer (EasyEffects, raw capture, OBS) at once.
        hardware.scarlettMixer = {
          enable = true;
          controls."PCM 02" = "DSP 1";
        };

        # ddcutil (noctalia's brightness backend for the external monitor)
        # needs i2c-dev loaded and the user in the i2c group.
        hardware.i2c.enable = true;

        # The radiator fans (fan 4 on the aquaero) follow the coolant
        # (Sensor 1) by a curve stored on the device, so no software has to
        # run for it to hold (spec 011). "check" only reports drift in the
        # journal and never writes: flip it to "apply" after the first manual
        # `aquaero-ctl plan` and `apply` have been verified on the device.
        # loggedInUserAccess lets the desktop user read the device unprivileged
        # and pass it to the Windows VM used for reverse engineering.
        hardware.aquaeroCtl = {
          enable = true;
          mode = "check";
          loggedInUserAccess = true;
          fans."4" = {
            sensor = 1;
            minPercent = 30;
            points = [
              {
                temp = 30;
                percent = 30;
              }
              {
                temp = 45;
                percent = 100;
              }
            ];
          };
        };

        boot = {
          bootspec.enableValidation = true;
          # kernelPackages = pkgs.linuxPackages-rt_latest;
          # kernelPackages = pkgs.linuxPackages_latest;
          # kernelPackages = pkgs.linuxPackages_lqx;
          # kernelPackages = pkgs.linuxPackages_xanmod;
          kernelPackages = pkgs.cachyosKernels.linuxPackages-cachyos-latest-lto-zen4;

          kernelParams = [
            # AMD GPU optimized for RDNA 4 (GFX1201) - BIOS 3.50 + LQX kernel
            # Check overrides against `modinfo -p amdgpu`: docs/adr/0024-amdgpu-kernel-parameters.md
            "amdgpu.gpu_recovery=1"            # Enable GPU recovery
            "amdgpu.dc=1"                      # Enable Display Core (DC)
            "amdgpu.dpm=1"                     # Enable Dynamic Power Management

            # Performance optimizations (stability issues resolved with BIOS/kernel fix)
            "amdgpu.vm_fragment_size=9"        # Use 2MB page fragments (optimal for RDNA)

            # FH6 hang mitigations (GFX12/RDNA4 CPFW pipe-reset gap — see memory/forza-horizon-6-linux.md)
            "amdgpu.lockup_timeout=20000"      # 20s ring timeout (default 2s) — long llama.cpp Vulkan dispatches don't trip DeviceLost
            "amdgpu.runpm=0"                   # Disable PCIe runtime PM — stops GPU wedging under load

            # Allow PCI bridge window reallocation when devices appear after initial scan
            "pci=realloc"

            # Plymouth starts on simpledrm, then amdgpu replaces it mid-boot (visible flicker).
            # Without simpledrm, Plymouth waits for amdgpu, which is already in the initrd.
            "initcall_blacklist=simpledrm_platform_driver_init"

            # Off by default in this kernel, which loses the log of a panic.
            "efi_pstore.pstore_disable=0"
          ];

          loader = {
            grub = {
              memtest86.enable = true;
            };
          };
        };

        environment = {
          pathsToLink = [ "/share/zsh" ];

          # Persist the rootful Docker data root across reboots (impermanence tmpfs
          # root) so kind clusters and pulled images survive. Merged with the base
          # module's persistence directory list.
          persistence."/persistence".directories = [
            {
              directory = "/var/lib/docker";
              user = "root";
              group = "root";
              mode = "0710";
            }
            {
              directory = "/var/lib/clamav";
              user = "clamav";
              group = "clamav";
              mode = "0755";
            }
            # Panic logs that systemd-pstore moves out of EFI variables.
            "/var/lib/systemd/pstore"
          ];

          etc = {
            "crypttab".text = ''
              # <name>       <device>                                     <password>              <options>
              home1          UUID=ee7395ed-e76a-4179-8e92-42e35250e98d    /etc/luks/home.key
              home2          UUID=1ac3af7c-5af5-4972-b4b6-0245cc072a65    /etc/luks/home.key
            '';
          };

          systemPackages = with pkgs; [
            # deadd-notification-center
            alsa-scarlett-gui
            amdgpu_top
            unstable.antigravity-ide
            blender
            cifs-utils
            cpu-x
            drawio
            # Wayland build: this host's default session is niri, and the plain
            # `freecad` attr is the X11/XWayland one.
            freecad-wayland
            freeplane
            gcc
            geekbench
            handbrake
            i2pd
            inkscape
            innoextract
            unstable.lact
            libaacs
            lsscsi
            master.yt-dlp
            meshlab
            mkvtoolnix
            moonlight-qt
            openrct2
            # The stable `openscad` attr is the 2021.01 release; -unstable is the
            # maintained snapshot and the one every current tutorial assumes.
            openscad-unstable
            openttd
            openttd-ttf
            # Second slicer alongside QIDI Studio: same Bambu Studio lineage, but
            # it carries the calibration suite (flow, pressure advance, tolerance
            # towers) that QIDI's fork drops. From unstable for the newer QIDI
            # printer profiles.
            unstable.orca-slicer
            docker
            protontricks
            proton-vpn
            qbittorrent
            qemu_full
            # Slicer for the QIDI Max4 (Bambu Studio fork). From unstable: the
            # pinned nixpkgs still has 2.05.02.50, which predates the Max4 and
            # its QIDI Box multi-colour unit, so it ships no profile for them.
            unstable.qidi-studio
            radeontop
            rio
            s-tui
            stable.ananicy-cpp
            stress
            sunshine
            sweethome3d
            sweethome3d-furniture-editor
            sweethome3d-textures-editor
            sysbench
            tiny4linux
            unixtools.xxd
            # No FFmpeg override needed: nixpkgs now takes ffmpeg_8 directly
            # instead of the generic `ffmpeg` argument, so it no longer follows
            # unstable's default (9.0) that makemkv's libffabi cannot compile
            # against. Overriding `ffmpeg` here is an eval error now.
            unstable.makemkv
            unstable.uhk-agent
            unzip
            upscayl
            webcamoid
            wireguard-tools
            xd
            xdotool
            xprop
            xwininfo
            yad
            zk
          ];

          variables = {
            PATH = [ "\${HOME}/.local/bin" "\${HOME}/.config/rofi/scripts" ];
          };
        };

        hardware = {
          cpu = {
            amd = {
              updateMicrocode = true;
            };
          };

          # Modern mesa (nixos-unstable 26.1.5+) is GLVND-only: it ships libGLX_mesa.so
          # / libEGL_mesa.so ICDs but never libGL.so.1 itself. The NixOS
          # `hardware.graphics` module doesn't add libglvnd on its own
          # either (checked nixos/modules/hardware/graphics.nix — no
          # glvnd handling at all), so without an explicit extraPackages
          # entry /run/opengl-driver never gets a libGL.so.1 dispatcher.
          # Surfaced when the gamescope launch chain's LD_PRELOAD'd
          # overlay/mangohud layer needs it and gamemoderun's bash dies
          # with "error while loading shared libraries: libGL.so.1".
          # Pull libglvnd from the same pkgs.unstable as the desktop module's
          # mesa so its ABI matches the mesa ICDs it's dispatching to.
          graphics.extraPackages = [ pkgs.unstable.libglvnd ];
          graphics.extraPackages32 = [ pkgs.unstable.pkgsi686Linux.libglvnd ];
        };

        # Disable NetworkManager-wait-online — desktop doesn't need network up before login
        systemd.services.NetworkManager-wait-online.enable = false;

        # Activation re-links an unchanged generation at boot (~4s), and a switch
        # already activates the new one, so the login screen need not wait for it.
        systemd.services."home-manager-${username}".before = lib.mkForce [ ];

        # PCIe link training workaround: the RTL8125 NIC at 10:00.0 is behind 6
        # levels of PCIe switches on X670E (root port 00:02.1 → ... → 0c:03.0 →
        # 10:00.0). A smaller UKI changes UEFI load timing, so the kernel scans PCI
        # before all links finish training. Bridge 0c:03.0 sees no device and its
        # IO/mem windows get freed and claimed by the GPU root port (00:08.1).
        #
        # In the initrd, no SATA filesystems behind 00:02.1 are mounted (rootfs is
        # on NVMe behind a different root port), so it's safe to remove the entire
        # root port subtree and rescan. pci=realloc allows bridge windows to be
        # reassigned during the rescan.
        # PCIe link training workaround moved to userspace (was in initrd).
        # Root filesystem is on NVMe behind a different root port, so the NIC rescan
        # doesn't need to block initrd. Running in userspace before NetworkManager
        # saves ~9s from initrd while still ensuring the NIC is available for networking.
        systemd.services.pci-rescan-nic = {
          description = "Rescan PCI bus for late-training RTL8125 NIC";
          unitConfig = {
            ConditionPathExists = "!/sys/bus/pci/devices/0000:10:00.0";
          };
          after = [ "systemd-udev-settle.service" ];
          before = [ "NetworkManager.service" "network-pre.target" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          path = [ pkgs.coreutils ];
          script = ''
            echo "RTL8125 not detected at 10:00.0, removing root port 00:02.1 subtree and rescanning..."
            if [ -e /sys/bus/pci/devices/0000:00:02.1/remove ]; then
              echo 1 > /sys/bus/pci/devices/0000:00:02.1/remove
            fi
            sleep 8
            echo 1 > /sys/bus/pci/rescan
            sleep 1
            if [ -e /sys/bus/pci/devices/0000:10:00.0 ]; then
              echo "RTL8125 detected at 10:00.0 after rescan"
            else
              echo "RTL8125 not found, waiting and rescanning again..."
              sleep 4
              echo 1 > /sys/bus/pci/devices/0000:00:02.1/remove 2>/dev/null || true
              sleep 8
              echo 1 > /sys/bus/pci/rescan
              sleep 1
              if [ -e /sys/bus/pci/devices/0000:10:00.0 ]; then
                echo "RTL8125 detected at 10:00.0 after second rescan"
              else
                echo "WARNING: RTL8125 still not detected"
              fi
            fi
          '';
        };

        networking = {
          hostName = "ali-desktop";

          firewall = {
            allowedTCPPorts = [
              22 # SSH over LAN and tailnet
              # 29087
            ];
            interfaces.enp16s0.allowedTCPPorts = [ 9633 ]; # smartctl exporter
          };

          interfaces = {
            "enp16s0" = {
              wakeOnLan = {
                enable = true;
              };
            };
          };

          networkmanager.ensureProfiles.profiles = {
            "Wired connection 1" = {
              connection = {
                id = "Wired connection 1";
                type = "ethernet";
                interface-name = "enp16s0";
                autoconnect = true;
              };
              ipv4 = {
                method = "auto";
                # DHCP-provided DNS only (192.168.1.246, the LAN resolver) — do not pin a
                # static resolver here, it shadows internal .lan hostname resolution.
                ignore-auto-dns = false;
              };
              ipv6.method = "auto";
            };
          };
        };

        nix = {
          package = pkgs.nix;
          nixPath = [ "nixpkgs=${inputs.nixpkgs}" ];
        };

        # Hard-cap nix-daemon to 75% of CPU (24 of 32 threads) to prevent memory bandwidth
        # saturation that causes audio crackling during gaming. The existing CPUWeight=50 +
        # batch scheduling in the desktop module handles soft priority, but CPUQuota provides
        # a hard kernel-enforced ceiling that guarantees headroom for PipeWire and games.
        systemd.services.lactd.serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/rm -f /run/lactd.sock";
        systemd.services.nix-daemon.serviceConfig.CPUQuota = "2880%";
        # Past 40G of the 62G, builds are throttled and reclaimed into zswap
        # instead of pushing the desktop and games out of RAM. Not a kill limit.
        systemd.services.nix-daemon.serviceConfig.MemoryHigh = "40G";

        powerManagement = {
          cpuFreqGovernor = "performance";
        };

        # Set PPD to balanced on boot — desktop is always on AC, no reason for power-saver.
        # cpuFreqGovernor is overridden by PPD when active, but kept as fallback.
        systemd.services.ppd-set-balanced = {
          description = "Set power-profiles-daemon to balanced profile";
          # power-profiles-daemon.service is After=multi-user.target (WantedBy=graphical.target
          # upstream) — wantedBy multi-user.target here would create an ordering cycle
          # (multi-user.target -> ppd-set-balanced -> power-profiles-daemon -> multi-user.target).
          after = [ "power-profiles-daemon.service" ];
          requires = [ "power-profiles-daemon.service" ];
          wantedBy = [ "graphical.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.power-profiles-daemon}/bin/powerprofilesctl set balanced";
          };
        };

        # Holds the performance profile for exactly as long as a VR session
        # runs (see docs/adr/0016), event-driven rather than polling, per
        # 0005's rule that the streaming stack reacts to events and never
        # polls. vrserver leaves an IPC shared-memory segment at
        # /dev/shm/u*-ValveIPCSharedObj-SteamVR for its whole run (also
        # relied on by steamvr-setcap below); inotifywait blocks on its
        # creation and deletion instead of a periodic check.
        #
        # `powerprofilesctl launch` calls PowerProfiles.HoldProfile over a
        # D-Bus connection it keeps open for its child's lifetime, and
        # releases the hold when that child exits for any reason —
        # including this service being killed. Unlike a plain
        # `powerprofilesctl set`, a stuck or crashed session can't leave the
        # profile pinned, and it composes with ppd-set-balanced's boot-time
        # default instead of overwriting it: the hold layers on top of
        # whatever profile is active and releasing it restores that profile.
        systemd.services.steamvr-power-profile = {
          description = "Hold power-profiles-daemon at performance for the duration of a VR session";
          after = [ "power-profiles-daemon.service" ];
          requires = [ "power-profiles-daemon.service" ];
          # ppd is After=multi-user.target, so wanting this from
          # multi-user.target as well makes an ordering cycle.
          wantedBy = [ "graphical.target" ];
          serviceConfig = {
            Type = "simple";
            Restart = "on-failure";
            RestartSec = "2s";
          };
          script = ''
            set -euo pipefail

            find_shm() {
              for f in /dev/shm/u*-ValveIPCSharedObj-SteamVR; do
                [ -e "$f" ] || continue
                printf '%s\n' "$f"
                return 0
              done
              return 1
            }

            while true; do
              shm="$(find_shm)" || {
                ${pkgs.inotify-tools}/bin/inotifywait -qq -e create /dev/shm || true
                continue
              }
              if ! ${pkgs.power-profiles-daemon}/bin/powerprofilesctl launch \
                -p performance -r "vrserver holding $shm" -- \
                ${pkgs.inotify-tools}/bin/inotifywait -qq -e delete_self "$shm"; then
                sleep 1
              fi
            done
          '';
        };

        programs = {
          java = {
            enable = true;
            package = pkgs.jdk17;
          };

          niri = let
            upstreamNiri = inputs.niri.packages.${pkgs.stdenv.hostPlatform.system}.niri;
            # alisonjenkins/niri rebase-feat-virtual: QaidVoid's feat/virtual
            # rebased onto upstream, adding a `virtual` output kind, plus
            # local fixes and overview/view-output projections (ADR 0019).
            # Gated behind modules.desktop.niriVirtualOutputs (off by
            # default). Fixes go into the fork as commits, with their tests;
            # `nix flake update niri-virtual` picks them up here.
            virtualNiri = inputs.niri-virtual.packages.${pkgs.stdenv.hostPlatform.system}.niri;
            patchedNiri = virtualNiri.overrideAttrs (old: {
              patches = (old.patches or []) ++ [
                # Independent of virtual outputs: makes niri react to
                # logind's own Unlock signal (loginctl unlock-session), which
                # it otherwise only ever writes (LockedHint) and never reads.
                # See patches/niri-remote-unlock.patch for the mechanism and
                # why the ext-session-lock-v1 client itself couldn't be used.
                "${patchesDir}/niri-remote-unlock.patch"
              ];
            });
          in {
            enable = true;
            package = if config.modules.desktop.niriVirtualOutputs
              then patchedNiri
              else upstreamNiri;
          };

          steam = let
            # Remote Play input reaches niri through extest. niri never maps
            # an absolute libinput device to a specific output (its own
            # backend_ext.rs FIXME), so positions are computed in global
            # (all-outputs) coordinates. Desktop-mode streams send absolute
            # positions only; game-mode streams send real relative motion.
            # Why: docs/adr/0006-extest-remote-play-input.md and
            # docs/adr/0007-remote-play-game-mode.md.
            #
            # Built for both ABIs. Steam's client was 32-bit when this was
            # written, but it now runs as steamrt64/steam, and the loader
            # rejected the i686-only build there ("wrong ELF class:
            # ELFCLASS32"). No fake device was created and the pointer was
            # spread over every output, landing on DP-2 (seen live from a
            # Steam Frame on 2026-11-29). Each process loads the build that
            # matches its own ABI. See docs/adr/0068-extest-for-64-bit-steam.md.
            patchExtest = extest: extest.overrideAttrs (old: {
              patches = (old.patches or []) ++ [
                "${patchesDir}/extest-remote-play-relative-motion.patch"
              ];
              # The patch's #[cfg(test)] unit tests are the only place the
              # bounding-box math and target-offset math are checked without
              # a live Wayland session; make `nix build` actually run them.
              doCheck = true;
            });
            patchedExtest32 = patchExtest pkgs.pkgsi686Linux.extest;
            patchedExtest64 = patchExtest pkgs.extest;
          in {
            enable = true;
            # Steam's FHS root supplies libva from the base package set, which
            # shadows the matching one hardware.graphics.extraPackages32 puts in
            # the same tree. mesa comes from unstable, and its radeonsi
            # VAAPI driver exports __vaDriverInit_1_24, so the base set's libva
            # 2.23 — which only probes down from __vaDriverInit_1_23 — finds no
            # init symbol and every hardware encoder fails. Remote Play then
            # streamed with no hardware encoding at all.
            #
            # Scoped to Steam with pkgs.extend rather than overridden globally:
            # libva sits under ffmpeg, vlc, wine, libreoffice and vtk among
            # others, and replacing it for the whole system rebuilds all of them
            # from source for a fault only Steam's private FHS actually has.
            package = let
              steamPkgs = pkgs.extend (_final: prev: { libva = prev.unstable.libva; });
              # Patched bubblewrap, --cap-add ALL, hidapi and the libGL profile,
              # shared with every gaming host. Overriding `package` bypasses the
              # module default that applies them, so pass them on.
              shared = config.modules.desktop.gaming.steamFhsArgs steamPkgs;
              # steam-stream-mode's state directory: the published stream target
              # and the display filter's log live here.
              streamModeState = "${config.users.users.${username}.home}/.local/state/stream-mode";
              # The one output the config declares for Remote Play, taken from
              # its own declaration so a rename happens in one place.
              remotePlayOutput =
                let
                  virtualOutputNames = lib.attrNames
                    config.home-manager.users.${username}.custom.niri.virtualOutputs;
                in
                assert lib.assertMsg (virtualOutputNames == [ "steam" ])
                  "Remote Play assumes custom.niri.virtualOutputs declares exactly one output named \"steam\"; got ${builtins.toJSON virtualOutputNames}. Pick the intended one explicitly instead of silently taking the first.";
                lib.head virtualOutputNames;
            in steamPkgs.steam.override {
              inherit (shared) buildFHSEnv extraPkgs extraProfile;
              extraEnv = shared.extraEnv // {
                # Remote Play sizes its capture from its own idea of the
                # desktop rather than from the PipeWire stream the portal gave
                # it, so a Deck streaming the 1280x800 virtual output receives
                # DP-2's 5120x1440 shape fitted to 1280 wide — a 1280x360
                # letterbox. Selecting the right portal source does not help.
                #
                # steam-display-filter presents the streamed output as the only
                # display while a stream size is published, and does nothing the
                # rest of the time. It lives here rather than in modules/desktop
                # because this host already overrides programs.steam.package for
                # the bubblewrap patch above, and the option takes one
                # definition. $LIB is left for the loader to expand so the
                # 32-bit client and its 64-bit helpers each get their own build.
                #
                # extest is repeated because the steam module's own LD_PRELOAD
                # loses to this one rather than merging with it.
                # Which display APIs Steam actually calls. Its display code is
                # in stripped libraries that import every RandR entry point,
                # so the imports say what is linked, not what is consulted —
                # and two interception points were shipped before that
                # difference became visible. Empty file, appended per call.
                # Both under $HOME, not the runtime directory: steamwebhelper
                # runs in a pressure-vessel container that mounts a filtered
                # /run/user/<uid>, so neither the target nor a log written
                # there is visible to it — and it is the process whose view of
                # the desktop this exists to correct.
                # Absolute, because buildFHSEnv writes extraEnv values
                # verbatim — "$HOME/..." arrives at the process as those eight
                # literal characters and names a file that cannot exist.
                STEAM_STREAM_TARGET = "${streamModeState}/target";
                STEAM_DISPLAY_FILTER_LOG = "${streamModeState}/filter.log";
                # The gamescope shim's own default is $XDG_RUNTIME_DIR, where
                # the watcher stopped publishing for the reason above, so
                # without this it never sees a stream.
                STEAM_COMMAND_RUNNER_STREAM_TARGET = "${streamModeState}/target.json";

                # extest's absolute-axis calibration otherwise takes the
                # largest connected output, which is always DP-2, not the
                # smaller client-sized virtual output Remote Play actually
                # streams — see patches/extest-remote-play-relative-motion.patch.
                # Steam doesn't communicate which output it's streaming to
                # anywhere extest could read: Remote Play's input path never
                # touches xdg-desktop-portal's RemoteDesktop interface (it
                # goes straight through XTEST/uinput), so there is no portal
                # or Steam-side signal to consume here at all.
                EXTEST_TARGET_OUTPUT = remotePlayOutput;
                # Steam's own streaming variables carry the client's size but
                # not our output's name, which the shim needs when the target
                # file is absent.
                STEAM_COMMAND_RUNNER_STREAM_OUTPUT = remotePlayOutput;

                # Both ABIs spelled out rather than one $LIB path. Steam runs
                # steamwebhelper inside a pressure-vessel container, and
                # pressure-vessel resolves $LIB from the 32-bit client that
                # launches it, so it staged only the i686 copy into the
                # container and the 64-bit helper silently found nothing to
                # preload. steamwebhelper is the process that loads
                # steamrt64/steamui.so, which is what reports the desktop
                # geometry — so the filter was absent from the one process it
                # needed to be in. Listing both lets pressure-vessel stage
                # both; the loader skips the wrong-ABI entry per process, at
                # the cost of a "wrong ELF class" line in the log.
                LD_PRELOAD = lib.concatStringsSep ":" [
                  "${pkgs.steam-display-filter-multiarch}/lib/libsteam-display-filter.so"
                  "${pkgs.steam-display-filter-multiarch}/lib64/libsteam-display-filter.so"
                  "${patchedExtest32}/lib/libextest.so"
                  "${patchedExtest64}/lib/libextest.so"
                ];
              };
            };
          };

          sway = {
            enable = true;
          };
        };

        # nixpkgs' plasma6 module switches pam_kwallet on for greetd, kde and
        # login. greetd and login fire on *every* login here, niri included,
        # and pam_kwallet D-Bus-activates kwalletd6 from pam_sm_open_session —
        # the same second logind opens the session, before WAYLAND_DISPLAY or
        # QT_QPA_PLATFORM reach the D-Bus activation environment. Qt then
        # falls back to xcb, finds no DISPLAY, and qFatal()s:
        #
        #   kwalletd6: could not connect to display
        #   kwalletd6: Could not load the Qt platform plugin "xcb" in ""
        #   This application failed to start because no Qt platform plugin
        #   could be initialized.
        #
        # A ~774K core per login, for a daemon this host does not use: the
        # secret service is gnome-keyring (see the xdg.portal Secret impl
        # above), and modules.desktop-kwallet is deliberately left off here
        # while the other Linux hosts enable it. Plasma still starts kwalletd6
        # itself a few seconds later with a full environment if something asks
        # for it.
        security.pam.services = {
          greetd.kwallet.enable = lib.mkForce false;
          kde.kwallet.enable = lib.mkForce false;
          login.kwallet.enable = lib.mkForce false;
        };

        # security = {
        #   wrappers = {
        #     sunshine = {
        #       owner = "root";
        #       group = "root";
        #       capabilities = "cap_sys_admin+p";
        #       source = "${pkgs.sunshine}/bin/sunshine";
        #     };
        #   };
        # };

        services = {
          avahi.settings.publish = {
            disable-publishing = false;
            disable-user-service-publishing = false;
            publish-addresses = true;
          };

          # On-demand file checking only: run `clamdscan <path>` by hand.
          # clamd keeps the signatures in RAM (~1.5G) so each scan starts
          # instantly instead of reloading the DB like `clamscan` does.
          # No clamonacc (on-access) and no scheduled scanner. The signature
          # DB in /var/lib/clamav is in environment.persistence so freshclam doesn't
          # redownload it on every boot of the tmpfs root.
          clamav = {
            daemon.enable = true;
            updater.enable = true;
            fangfrisch.enable = true;
            clamonacc.enable = false;
            scanner.enable = false;
          };

          btrfs = {
            autoScrub = {
              enable = true;
              fileSystems = [
                "/persistence"
              ];
            };
          };

          # Cap persistent journal size so kernel driver warning storms (such as
          # rtw89_usb WARN_ON(!sband)) cannot grow logs unboundedly.
          journald.settings.Journal.SystemMaxUse = "1G";

          # nixpkgs' niri module turns gnome-keyring on as a side effect of
          # programs.niri.enable. pam_gnome_keyring then starts the daemon
          # from /etc/pam.d/{login,greetd} and it owns
          # org.freedesktop.secrets before anything gets a chance to D-Bus
          # activate kwalletd6 — so the user-level activation file from
          # home/programs/kwalletd never fires and every stored secret is
          # silently split between two stores. Existing secrets on this host
          # (Signal's DB key, aws-vault) live in kwallet, so kwallet wins.
          #
          # pam_kwallet deliberately stays off (see security.pam.services
          # above) — kwalletd6 is D-Bus activatable and comes up fine from a
          # real graphical session; the cost is one wallet-password prompt
          # per login instead of a PAM auto-unlock.
          gnome.gnome-keyring.enable = lib.mkForce false;

          desktopManager = {
            # cosmic = {
            #   enable = true;
            # };

            # Plasma alongside niri, selectable at the regreet greeter.
            #
            # Enabled through the upstream option rather than
            # modules.desktop-wm-plasma6, because that module also sets
            # `displayManager.defaultSession = "plasma"` and niri stays the
            # default here. modules/desktop-wm-plasma6 keys its stylix
            # qt/kvantum fix on this option, so that still applies. (Same
            # reasoning as ali-steam-deck, which runs Plasma next to Gaming
            # Mode.)
            plasma6.enable = true;
          };

          udev = {
            packages = [
              pkgs.uhk-udev-rules
            ];
            extraRules = ''
              # Keep the Scarlett 2i2 4th Gen USB audio interface fully powered.
              # It sits behind a USB switch + hub shared with the controllers below;
              # autosuspend churn on that hub jitters its isochronous audio stream.
              ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="1235", ATTR{idProduct}=="8219", ATTR{power/control}="on"

              # Fix 8BitDo Ultimate Wireless Controller connection issues (autosuspend).
              # Shares the Scarlett's hub branch; its autosuspend re-enumeration storms
              # (descriptor read error -32 / -71 at boot) disrupt the audio device.
              ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="2dc8", ATTR{idProduct}=="3109", ATTR{power/control}="on"

              # Use adios I/O scheduler on all storage devices (CachyOS kernel only).
              # adios = adaptive deadline scheduler — better mixed-workload latency than `none`,
              # negligible throughput cost on NVMe, much better interactivity during heavy I/O
              # (parallel compiles, large file ops). Read-priority deadlines keep header reads
              # from stalling behind object-file write bursts during `make -j32`.
              ACTION=="add|change", KERNEL=="nvme*n*", ATTR{queue/scheduler}="adios"
              ACTION=="add|change", KERNEL=="sd[a-z]", ATTR{queue/scheduler}="adios"
            '';
          };

          lact = let
            gpuSettings = {
              fan_control_enabled = false;
              performance_level = "auto";
              power_cap = 374.0;
              voltage_offset = -40;
            };
          in {
            enable = true;
            package = pkgs.unstable.lact;

            # Ring hangs (gfx_0.0.0 timeout -> MODE1 reset -> VRAM lost ->
            # session death) at -80mV (FH6), -75mV (2026-08-31) and -70mV
            # (2026-10-04, Helldivers 2), so this chip's stable limit is
            # above -70mV. -40mV keeps a 30mV margin; the undervolt
            # only measured +1.2% anyway. Step toward 0 if it hangs again.
            # See docs/adr/0023-gpu-undervolt-margin.md.
            settings = {
              # Current schema version for lact 0.10.x. Without it the daemon
              # migrates from 0 and then tries to write the migrated file
              # back, which fails on the read-only store symlink and
              # crash-loops the service.
              version = 7;
              apply_settings_timer = 5;
              daemon = {
                admin_group = "wheel";
                disable_clocks_cleanup = false;
                log_level = "info";
              };
              gpus."1002:7550-1DA2:E489-0000:03:00.0" = gpuSettings;
              # Held by modules.vr.session.gpuProfile while SteamVR runs.
              # AMD's VR workload profile ramps clocks up faster and keeps
              # them up between frames, so a frame doesn't start on clocks
              # the firmware dropped during the idle gap before it. The
              # profile replaces the GPU's whole config, so it starts from
              # the same settings. Index 4 is PP_SMC_POWER_PROFILE_VR, the
              # VR row of pp_power_profile_mode; it needs the manual level.
              profiles.VR.gpus."1002:7550-1DA2:E489-0000:03:00.0" = gpuSettings // {
                performance_level = "manual";
                power_profile_mode_index = 4;
              };
            };
          };

          snapper = {
            persistentTimer = true;
            configs = {
              nix = {
                SUBVOLUME = "/nix";
                ALLOW_USERS = [ "ali" ];
                TIMELINE_CREATE = true;
                TIMELINE_CLEANUP = true;
              };

              persistence = {
                SUBVOLUME = "/persistence";
                ALLOW_USERS = [ "ali" ];
                TIMELINE_CREATE = true;
                TIMELINE_CLEANUP = true;
              };
            };
          };

          # system76-scheduler disabled: its session-services cgroup rule uses sched_setattr()
          # to set nice values, which clobbers PipeWire's SCHED_FIFO|SCHED_RESET_ON_FORK.
          # Its CFS latency profiles are also redundant with scx_lavd.
          # Process scheduling is handled by ananicy-cpp with ananicy-rules-cachyos.
          system76-scheduler.enable = false;

          # nixpkgs' plasma6 module sets this to "plasma" itself (mkDefault),
          # which would hand the greeter's default over to Plasma the moment it
          # was enabled above. niri remains the session this machine boots into;
          # Plasma is a pick-from-the-list alternative.
          displayManager.defaultSession = "niri";

          xserver = {
            videoDrivers = [ "amdgpu" ];
            xkb.layout = "us";
            xkb.variant = "";

            # importedVariables is still declared under services.xserver; only
            # defaultSession moved out to services.displayManager.
            displayManager.importedVariables = [
              "XDG_SESSION_TYPE"
              "XDG_CURRENT_DESKTOP"
              "XDG_SESSION_DESKTOP"
            ];
          };
        };

        sops = {
          defaultSopsFile = self + "/secrets/main.enc.yaml";
          defaultSopsFormat = "yaml";
          # Impermanence host: SSH host key lives under /persistence, not
          # /etc/ssh. Let sops-nix default sshKeyPaths off
          # services.openssh.hostKeys instead of hardcoding the wrong path.
          secrets = {
            niks3-token = {
              sopsFile = self + "/secrets/niks3-token.enc.yaml";
              key = "niks3_token";
            };
            # "myservice/my_subdir/my_secret" = {
            #   mode = "0400";
            #   owner = config.users.users.nobody.name;
            #   group = config.users.users.nobody.group;
            #   restartUnits = ["example.service"];
            #   path = "/a/secret/path.yaml";
            #   format = "yaml"; # can be yaml, json, ini, dotenv, binary
        #     # };
        #     # home_enc_key = {
        #     #   format = "binary";
        #     #   group = config.users.users.nobody.group;
        #     #   mode = "0400";
        #     #   neededForUsers = true;
        #     #   owner = config.users.users.root.name;
        #     #   path = "/etc/luks/home.key";
        #     #   sopsFile = self + "/secrets/ali-desktop/home-enc-key.enc.bin";
        #     # };
          };
        };

        system = {
          stateVersion = "25.05";
        };

        users = {
          users = {
            ali = {
              autoSubUidGidRange = true;
              isNormalUser = true;
              description = "Alison Jenkins";
              extraGroups = [ "audio" "input" "libvirtd" "networkmanager" "docker" "video" "wheel" "realtime" "i2c" ];
              hashedPasswordFile = "/persistence/passwords/ali";
              useDefaultShell = true;

              openssh.authorizedKeys.keys =
                outputs.lib.sshKeys.all
                ++ outputs.lib.sshKeys.remoteBuilders;
            };
            root = {
              hashedPasswordFile = "/persistence/passwords/root";
            };
          };
        };

        virtualisation = {
          libvirtd = {
            enable = false;
            qemu.swtpm.enable = true;
          };

          oci-containers = {
            containers = {
              # jellyfin = {
              #   autoStart = true;
              #   # pull = "always";
              #   image = "docker.io/jellyfin/jellyfin:latest";
              #   serviceName = "jellyfin";
              #   user = "1001:1000";
              #
              #   environment = {
              #     HEALTHCHECK_URL = "http://localhost:29087/health";
              #   };
              #
              #   extraOptions = [
              #     # "--device /dev/dri:/dev/dri"
              #     "--network=host"
              #   ];
              #
              #   labels = {
              #     "io.containers.autoupdate" = "registry";
              #   };
              #
              #   ports = [
              #     "0.0.0.0:29087:29087"
              #   ];
              #
              #   volumes = [
              #     "/var/cache/jellyfin:/cache"
              #     "/home/jellyfin/config:/config"
              #     "/media/storage1/Media:/media"
              #   ];
              # };
            };
          };
        };

        xdg =
          let
            browser = [
              "zen-beta.desktop"
            ];
            editor = [ "nvim.desktop" ];
            excel = [ "libreoffice-calc.desktop" ];
            fileManager = [ "thunar.desktop" ];
            image = [ "feh.desktop" ];
            mail = [ "zen-beta.desktop" ];
            powerpoint = [ "libreoffice-impress.desktop" ];
            terminal = [
              "alacritty.desktop"
            ];
            video = [ "vlc.desktop" ];
            word = [ "libreoffice-writer.desktop" ];

            # XDG MIME types
            associations = {
              "application/json" = editor;
              "application/pdf" = [ "org.pwmt.zathura.desktop" ];
              "application/rss+xml" = editor;
              "application/vnd.ms-excel" = excel;
              "application/vnd.ms-powerpoint" = powerpoint;
              "application/vnd.ms-word" = word;
              "application/vnd.oasis.opendocument.database" = [ "libreoffice-base.desktop" ];
              "application/vnd.oasis.opendocument.formula" = [ "libreoffice-math.desktop" ];
              "application/vnd.oasis.opendocument.graphics" = [ "libreoffice-draw.desktop" ];
              "application/vnd.oasis.opendocument.graphics-template" = [ "libreoffice-draw.desktop" ];
              "application/vnd.oasis.opendocument.presentation" = powerpoint;
              "application/vnd.oasis.opendocument.presentation-template" = powerpoint;
              "application/vnd.oasis.opendocument.spreadsheet" = excel;
              "application/vnd.oasis.opendocument.spreadsheet-template" = excel;
              "application/vnd.oasis.opendocument.text" = word;
              "application/vnd.oasis.opendocument.text-master" = word;
              "application/vnd.oasis.opendocument.text-template" = word;
              "application/vnd.oasis.opendocument.text-web" = word;
              "application/vnd.openxmlformats-officedocument.presentationml.presentation" = powerpoint;
              "application/vnd.openxmlformats-officedocument.presentationml.template" = powerpoint;
              "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" = excel;
              "application/vnd.openxmlformats-officedocument.spreadsheetml.template" = excel;
              "application/vnd.openxmlformats-officedocument.wordprocessingml.document" = word;
              "application/vnd.openxmlformats-officedocument.wordprocessingml.template" = word;
              "application/vnd.stardivision.calc" = excel;
              "application/vnd.stardivision.draw" = [ "libreoffice-draw.desktop" ];
              "application/vnd.stardivision.impress" = powerpoint;
              "application/vnd.stardivision.math" = [ "libreoffice-math.desktop" ];
              "application/vnd.stardivision.writer" = word;
              "application/vnd.sun.xml.base" = [ "libreoffice-base.desktop" ];
              "application/vnd.sun.xml.calc" = excel;
              "application/vnd.sun.xml.calc.template" = excel;
              "application/vnd.sun.xml.draw" = [ "libreoffice-draw.desktop" ];
              "application/vnd.sun.xml.draw.template" = [ "libreoffice-draw.desktop" ];
              "application/vnd.sun.xml.impress" = powerpoint;
              "application/vnd.sun.xml.impress.template" = powerpoint;
              "application/vnd.sun.xml.math" = [ "libreoffice-math.desktop" ];
              "application/vnd.sun.xml.writer" = word;
              "application/vnd.sun.xml.writer.global" = word;
              "application/vnd.sun.xml.writer.template" = word;
              "application/vnd.wordperfect" = word;
              "application/x-arj" = [ "org.kde.ark.desktop" ];
              "application/x-bittorrent" = [ "org.qbittorrent.qBittorrent.desktop" ];
              "application/x-bzip" = [ "org.kde.ark.desktop" ];
              "application/x-bzip-compressed-tar" = [ "org.kde.ark.desktop" ];
              "application/x-compress" = [ "org.kde.ark.desktop" ];
              "application/x-compressed-tar" = [ "org.kde.ark.desktop" ];
              "application/x-extension-htm" = browser;
              "application/x-extension-html" = browser;
              "application/x-extension-ics" = mail;
              "application/x-extension-m4a" = video;
              "application/x-extension-mp4" = video;
              "application/x-extension-shtml" = browser;
              "application/x-extension-xht" = browser;
              "application/x-extension-xhtml" = browser;
              "application/x-flac" = video;
              "application/x-gzip" = [ "org.kde.ark.desktop" ];
              "application/x-lha" = [ "org.kde.ark.desktop" ];
              "application/x-lhz" = [ "org.kde.ark.desktop" ];
              "application/x-lzop" = [ "org.kde.ark.desktop" ];
              "application/x-matroska" = video;
              "application/x-netshow-channel" = video;
              "application/x-quicktime-media-link" = video;
              "application/x-quicktimeplayer" = video;
              "application/x-rar" = [ "org.kde.ark.desktop" ];
              "application/x-shellscript" = editor;
              "application/x-smil" = video;
              "application/x-tar" = [ "org.kde.ark.desktop" ];
              "application/x-tarz" = [ "org.kde.ark.desktop" ];
              "application/x-wine-extension-ini" = [ "org.kde.kate.desktop" ];
              "application/x-zoo" = [ "org.kde.ark.desktop" ];
              "application/xhtml+xml" = browser;
              "application/xml" = editor;
              "application/zip" = [ "org.kde.ark.desktop" ];
              "audio/*" = video;
              "image/*" = image;
              "image/bmp" = [ "org.kde.gwenview.desktop" ];
              "image/gif" = [ "org.kde.gwenview.desktop" ];
              "image/jpeg" = [ "org.kde.gwenview.desktop" ];
              "image/jpg" = [ "org.kde.gwenview.desktop" ];
              "image/pjpeg" = [ "org.kde.gwenview.desktop" ];
              "image/png" = [ "org.kde.gwenview.desktop" ];
              "image/svg+xml" = [ "org.inkscape.Inkscape.desktop" ];
              "image/tiff" = [ "org.kde.gwenview.desktop" ];
              "image/x-compressed-xcf" = [ "gimp.desktop" ];
              "image/x-fits" = [ "gimp.desktop" ];
              "image/x-icb" = [ "org.kde.gwenview.desktop" ];
              "image/x-ico" = [ "org.kde.gwenview.desktop" ];
              "image/x-pcx" = [ "org.kde.gwenview.desktop" ];
              "image/x-portable-anymap" = [ "org.kde.gwenview.desktop" ];
              "image/x-portable-bitmap" = [ "org.kde.gwenview.desktop" ];
              "image/x-portable-graymap" = [ "org.kde.gwenview.desktop" ];
              "image/x-portable-pixmap" = [ "org.kde.gwenview.desktop" ];
              "image/x-psd" = [ "gimp.desktop" ];
              "image/x-xbitmap" = [ "org.kde.gwenview.desktop" ];
              "image/x-xcf" = [ "gimp.desktop" ];
              "image/x-xpixmap" = [ "org.kde.gwenview.desktop" ];
              "image/x-xwindowdump" = [ "org.kde.gwenview.desktop" ];
              "inode/directory" = fileManager;
              "message/rfc822" = mail;
              "text/*" = editor;
              "text/calendar" = mail;
              "text/html" = browser;
              "text/plain" = editor;
              "video/*" = video;
              "x-scheme-handler/about" = browser;
              "x-scheme-handler/chrome" = browser;
              "x-scheme-handler/discord" = [ "discord.desktop" ];
              "x-scheme-handler/etcher" = [ "balena-etcher-electron.desktop" ];
              "x-scheme-handler/ftp" = browser;
              "x-scheme-handler/gitkraken" = [ "GitKraken.desktop" ];
              "x-scheme-handler/http" = browser;
              "x-scheme-handler/https" = browser;
              "x-scheme-handler/mailto" = mail;
              "x-scheme-handler/mid" = mail;
              "x-scheme-handler/terminal" = terminal;
              "x-scheme-handler/tg" = [ "org.telegram.desktop" ];
              "x-scheme-handler/unknown" = browser;
              "x-scheme-handler/webcal" = mail;
              "x-scheme-handler/webcals" = mail;
              "x-scheme-handler/x-github-client" = [ "github-desktop.desktop" ];
              "x-scheme-handler/x-github-desktop-auth" = [ "github-desktop.desktop" ];
              "x-www-browser" = browser;
              # "x-scheme-handler/chrome" = ["chromium-browser.desktop"];
            };
          in
          {
            mime = {
              enable = true;
              defaultApplications = associations;
              addedAssociations = associations;
            };
            portal = {
              enable = true;
              xdgOpenUsePortal = true;

              config = {
                niri = {
                  # nixpkgs' niri.nix now ships its own niri.default
                  # ("gnome;gtk") at normal priority; mkForce keeps our
                  # gtk-first preference and avoids the conflict.
                  default = lib.mkForce [
                    "gtk"
                    "gnome"
                  ];

                  # gnome-keyring is forced off on this host, so its portal
                  # backend would never answer. niri.nix pins gnome-keyring
                  # here at normal priority, hence the mkForce.
                  "org.freedesktop.impl.portal.Secret" = lib.mkForce [ "kwallet" ];

                  # ScreenCast resolves only by fall-through today: gtk has no
                  # implementation, so gnome answers. But
                  # xdg-desktop-portal-wlr is also in extraPortals and niri
                  # also speaks wlr-screencopy, leaving the resolution
                  # ambiguous and able to drift on a portal update. niri
                  # implements org.gnome.Mutter.ScreenCast, so gnome is
                  # correct — pin it rather than relying on list order.
                  # Steam's Remote Play capture goes through this interface,
                  # so a drift here presents as a black stream with working
                  # audio and input.
                  "org.freedesktop.impl.portal.ScreenCast" = [ "gnome" ];
                };

                # Without a kde section the Plasma session falls through to
                # `common` (gtk), giving GTK file dialogs and screencast
                # pickers inside Plasma. plasma6 pulls the portal in itself.
                kde = {
                  default = [ "kde" ];
                  "org.freedesktop.impl.portal.Secret" = [ "kwallet" ];
                };
              };

              extraPortals = with pkgs; [
                xdg-desktop-portal-gnome
                xdg-desktop-portal-gtk
                xdg-desktop-portal-wlr
              ];
            };
          };
      })
    ];
  };
}
