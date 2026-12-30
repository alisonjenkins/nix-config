{ inputs, self, ... }:
let
  inherit (self) outputs;
  username = "ajenkins";
  darwinSystem = "aarch64-darwin";

  darwinPkgs = import inputs.nixpkgs {
    system = darwinSystem;

    config = {
      allowUnfree = true;
    };

    overlays = [
        self.overlays.additions
        self.overlays.modifications
        self.overlays.master-packages
        self.overlays.unstable-packages
        self.overlays.tmux-sessionizer
        self.overlays.zk
        inputs.nur.overlays.default
        inputs.fenix.overlays.default
        (self: super: {
          nodejs = super.unstable.nodejs;
          # yarn-berry 4.11.0 builds via `yarn workspace @yarnpkg/cli
          # build:cli` → esbuild-wasm --service which hangs indefinitely
          # in the nix sandbox on aarch64-darwin. cache.nixos.org only
          # has yarn-berry built against nixpkgs's default nodejs_22, so
          # pin yarn-berry's nodejs to nodejs_22 to hit the cache and
          # avoid the local rebuild + hang.
          yarn-berry = super.yarn-berry.override {
            nodejs = super.nodejs_22;
            yarn = super.yarn.override { nodejs = super.nodejs_22; };
          };
        })
      ];
  };

  commonArgs = {
    inherit inputs outputs;
    pkgs = darwinPkgs;
    inherit username;
  };

  hostnames = {
    work = "Alisons-MacBook-Pro";
  };
in {
  flake.darwinConfigurations."${hostnames.work}" = inputs.darwin.lib.darwinSystem {
    system = darwinSystem;
    modules = [
      self.darwinModules.darwin-nix-maintenance
      self.darwinModules.darwin-stable-codesign
      {
        modules.darwinStableCodesign = {
          enable = true;
          apps = [ "Rectangle.app" "flameshot.app" ];
        };
      }
      # Host-specific configuration (inlined from configuration.nix)
      ({ pkgs, inputs, username, hostname, ... }: {
        environment = {
          systemPackages = with pkgs; [
            (pkgs.azure-cli.withExtensions (with azure-cli-extensions; [ azure-devops ]))
            (pkgs.python3.withPackages (ps: with ps; [ boto3 pyyaml requests ]))
            alacritty
            aws-sam-cli
            aws-vault
            awscli2
            bacon
            bat
            btop
            cacert
            cachix
            cargo-chef
            cargo-component
            cargo-lambda
            cargo-machete
            cargo-make
            cargo-tarpaulin
            cargo-watch
            choose-gui
            # colima  # Moved to homebrew to avoid EOL lima dependency
            comma
            cowsay
            cyberduck
            dbeaver-bin
            direnv
            diskus
            dive
            docker
            docker-credential-helpers
            drawio
            dua
            element-desktop
            fd
            figlet
            flameshot
            fluxcd
            fzf
            gama-tui
            gephi
            gh
            gitify
            gitui
            glow
            gnupg
            go
            goreleaser
            graphviz
            htop
            hurl
            inkscape
            inputs.ali-neovim.packages.${pkgs.stdenv.hostPlatform.system}.nvim
            # inputs.eks-creds.packages.${pkgs.stdenv.hostPlatform.system}.eks-creds
            ipcalc
            isort
            jdk
            jq
            json2hcl
            jujutsu
            just
            kind
            kubecm
            kubectl
            kubectx
            kubernetes-helm
            lazydocker
            libffi
            libiconv
            lnav
            lolcat
            luajitPackages.lpeg
            # mitmproxy: marked broken in nixpkgs 26.11 (needs aioquic < 1.3).
            # Restore once nixpkgs fixes it.
            # mitmproxy2swagger: depends on mitmproxy, same breakage.
            mustache-go
            neovide
            nh
            nix-fast-build
            nodejs
            nushell
            obsidian
            openconnect
            openssl
            oxker
            packer
            parallel
            pass
            pcre2
            pgcli
            pinentry_mac
            pkg-config
            posting
            powershell
            pup
            pwgen
            rectangle
            rio
            ripgrep
            rlwrap
            selene
            sift
            skopeo
            ssm-session-manager-plugin
            statix
            tealdeer
            tektoncd-cli
            terraform-docs
            terragrunt
            tflint
            tig
            tilt
            tmux
            typst
            typst-live
            unstable.delve
            devenv
            unstable.github-copilot-cli
            unstable.opentofu
            unstable.prek
            unstable.teamtype
            unstable.terraform
            vagrant
            vscodium
            watch
            watchexec
            wget
            yazi
            zk
            zoxide

            # Use fenix for cross-compilation targets (without docs to avoid memory issues)
            # rustc
            # cargo
            # rust-analyzer
            (fenix.combine ([
              fenix.stable.minimalToolchain
              fenix.stable.rust-src
            ] ++ map (t: fenix.targets.${t}.stable.rust-std) [
              "aarch64-unknown-linux-gnu"
              "aarch64-unknown-linux-musl"
              "wasm32-unknown-unknown"
              # "x86_64-pc-windows-msvc"  # Removed: requires old Apple SDK that's been removed from nixpkgs
              "x86_64-unknown-linux-gnu"
              "x86_64-unknown-linux-musl"
            ]))
          ];

          variables = {
            # Datadog org lives on the US3 site; pup defaults to US1
            # (datadoghq.com), which breaks OAuth token exchange
            # (invalid_grant). Pin the site for pup + other DD tooling.
            DD_SITE = "us3.datadoghq.com";
            JAVA_HOME = ''${pkgs.jdk}'';
            PATH = ''${pkgs.jdk}/bin:$PATH'';
            ZK_NOTEBOOK_DIR = "$HOME/git/zettelkasten";
          };
        };

        fonts = {
          packages = with pkgs; [
            nerd-fonts.fira-code
            nerd-fonts.hack
            nerd-fonts.jetbrains-mono
            recursive
          ];
        };

        homebrew = {
          enable = true;

          brews = [
            "colima"  # Container runtime using lima
            "fish"    # Homebrew fish is Developer ID signed + notarized; Defender trusts it
                      # The Nix fish binary gets SIGKILL'd by Defender after each rebuild.
                      # All ~/.config/fish/ config (tide, plugins, conf.d) works with either binary.
            "lima"
          ];

          # https://medium.com/rahasak/switching-from-docker-desktop-to-podman-on-macos-m1-m2-arm64-cpu-7752c02453ec
          casks = [
            "1password"
            "1password-cli"
            "alfred"
            "amethyst"
            "apache-directory-studio"
            "audacity"
            "claude"
            "firefox"
            "freeplane"
            "ghostty"
            "gimp"
            "github"
            "google-chrome"
            "hammerspoon"
            "karabiner-elements"
            "keybase"
            "krita"
            "microsoft-auto-update"
            "microsoft-azure-storage-explorer"
            "microsoft-outlook"
            "microsoft-teams"
            "notion"
            "obs"
            "scribus"
            "slack"
            "soundsource"
            "uhk-agent"
            "utm"
            "windows-app"
            "yed"
            "yubico-authenticator"
            "zen"
            "zoom"
            # "todoist"
          ];

          onActivation = {
            autoUpdate = true;
            cleanup = "uninstall";
            upgrade = true;
            # Newer `brew bundle --cleanup` refuses to uninstall non-interactively
            # without one of --force / --force-cleanup / $HOMEBREW_ASK.
            extraFlags = [ "--force" ];
          };
        };

        networking = {
          hostName = hostname;
          localHostName = hostname;
        };


        nix = {
          enable = true;
          distributedBuilds = true;
          #package = pkgs.nixVersions.stable;

          #channel = {
            #enable = true;
          #};

          # GC / optimise / free-space settings live in
          # self.darwinModules.darwin-nix-maintenance.

          # run: "nix run 'nixpkgs#darwin.linux-builder'" before enabling
          # linux-builder = {
          #   enable = true;
          #   ephemeral = false;
          #   maxJobs = 4;
          #   package = pkgs.darwin.linux-builder;
          #
          #   config = {
          #     virtualisation = {
          #       darwin-builder = {
          #         diskSize = 200 * 1024;
          #         memorySize = 8 * 1024;
          #       };
          #       cores = 8;
          #     };
          #   };
          # };

          settings = {
            builders = "ssh-ng://builder@linux-builder aarch64-linux /etc/nix/builder_ed25519 11 - - - c3NoLWVkMjU1MTkgQUFBQUMzTnphQzFsWkRJMU5URTVBQUFBSUpCV2N4Yi9CbGFxdDFhdU90RStGOFFVV3JVb3RpQzVxQkorVXVFV2RWQ2Igcm9vdEBuaXhvcwo=";
            builders-use-substitutes = true;
            download-buffer-size = 256 * 1024 * 1024; # 256 MiB — prevents buffer-full warnings on large fetches
            experimental-features = "nix-command flakes";
            extra-trusted-users = "${username}";
            extra-platforms = "x86_64-linux";
            substituters = [
              "https://cache.nixcache.org"
              "https://cache.nixos.org"
              "https://nix-community.cachix.org"
              "https://fenix.cachix.org"
              "https://cache.flox.dev"  # Additional macOS/Darwin binaries
              "https://nix-darwin.cachix.org"  # nix-darwin builds
              "https://devenv.cachix.org"  # devenv (used in your config)
              "https://deploy-rs.cachix.org"  # deploy-rs (used for remote deployments)
              "https://crane.cachix.org"  # Rust builds (you have 7 cargo- packages)
              "https://numtide.cachix.org"  # devshell, treefmt, and other dev tools
              "https://hercules-ci.cachix.org"  # flake-parts and CI tools
            ];
            trusted-public-keys = [
              "nixcache.org-1:fd7sIL2BDxZa68s/IqZ8kvDsxsjt3SV4mQKdROuPoak="
              "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
              "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
              "fenix.cachix.org-1:ecJhr+RdYEdcVgUkjruiYhjbBloIEGov7bos90cZi0Q="
              "flox-cache-public-1:7F4OyH7ZCnFhcze3fJdfyXYLQw/aV7GEed86nQ7IsOs="
              "nix-darwin.cachix.org-1:n7gkud0jAyzI+nqLlfCq6tpMGpz3Q8L4wQsz14b2cDo="
              "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
              "deploy-rs.cachix.org-1:xfNobmiwF/vzvK1gpfediPwpdIP0rpDFikKp5dGG7NA="
              "crane.cachix.org-1:8Sw/sLmpKfTpXEd/ZEAxGHH2g6p5g+xOYnlz8+3nNQY="
              "numtide.cachix.org-1:2ps1kLBUWjxIneOy1Ik6cQjb41X0iXVXeHigGmycPPE="
              "hercules-ci.cachix.org-1:ZZeDl9Va+xe9j+KqdzoBZMFJHVQ42Uu/c/1/KMC5Lw0="
            ];
          };
        };

        programs = {
          zsh.enable = true;
        };

        security = {
          pam.services.sudo_local = {
            enable = true;
            reattach = true;
            touchIdAuth = true;
          };

          # Lets the Hammerspoon menu-bar sleep-toggle flip pmset without prompting.
          sudo.extraConfig = ''
            ${username} ALL=(ALL) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
          '';
        };

        services = {
          # karabiner-elements.enable = true;
        };

        system = {
          stateVersion = 4;

          primaryUser = "ajenkins";

          startup.chime = false;

          defaults = {
            dock = {
              autohide = true;
              show-process-indicators = false;
              show-recents = false;
              static-only = true;
            };

            finder = {
              AppleShowAllExtensions = true;
              ShowPathbar = true;
              FXEnableExtensionChangeWarning = false;
            };

            # Tab between form controls and F-row that behaves as F1-F12
            NSGlobalDomain = {
              AppleKeyboardUIMode = 3;
              "com.apple.keyboard.fnState" = true;
            };
          };
        };

        ids.gids.nixbld = 350;

        users.users.${username} = {
          name = username;
          home = "/Users/${username}";
        };
      })

      inputs.home-manager.darwinModules.home-manager
      ({ lib, pkgs, ... }: {
        # Must be a single executable: home-manager word-splits
        # $HOME_MANAGER_BACKUP_COMMAND and appends the target as $1.
        home-manager.backupCommand = lib.getExe pkgs.hm-backup-file;
        home-manager.useGlobalPkgs = true;
        home-manager.useUserPackages = true;
        home-manager.users.${username} = { config, ... }: {
          imports = [ self.homeModules.home-macos self.homeModules.memory-recall self.homeModules.observability-stack self.homeModules.rootly self.homeModules.strobes ];

          modules.rootly.enable = true;
          modules.strobes.enable = true;

          # Local Loki, Tempo, Prometheus and Grafana for Claude Code token spend.
          # Design: specs/007-local-observability-stack.
          modules.observabilityStack.enable = true;

          # Skills only, so no work memories are indexed; keyword fallback keeps
          # prompts flowing when llama-server is down, where `block` would stop them.
          modules.memoryRecall = {
            enable = true;
            memory.enable = false;
            skills.enable = true;
            skills.shortListing.enable = true;
            onUnavailable = "keyword";
          };

          programs.nix-pull-build = {
            enable = true;
            repository = "${config.home.homeDirectory}/git/personal/nix-config";
          };

          # Project parents (e.g. ~/git/<employer>) are discovered on the
          # machine at activation, so they stay out of the repo — see
          # programs.copilot-cli.autoTrustSubdirsOf.
          programs.copilot-cli = {
            autoTrustSubdirsOf = {
              directories = [
                "${config.home.homeDirectory}/.agents/skills"
              ];
              # Only what the `git` skill runs directly. Deliberately left out so
              # they keep prompting: `gh pr merge` (irreversible, and merges
              # server-side unsigned), `gh pr close`, and `gh api`, which can
              # issue any REST call (including DELETE) or GraphQL mutation.
              commandPatterns = [
                "gh pr view:*"
                "gh pr checks:*"
                "gh pr create:*"
                "gh pr edit:*"
                "gh pr comment:*"
                "gh repo view:*"
              ];
            };
          };
        };
        home-manager.extraSpecialArgs = commonArgs // {
          # gitEmail is deliberately unset: the work email lives in
          # workIdentitySecretsFile and reaches git via a sops-rendered
          # include, so it stays out of this public repo and out of the
          # world-readable nix store.
          gitGPGSigningKey = "~/.ssh/id_work.pub";
          gitUserName = "Alison Jenkins";
          github_clone_ssh_host_personal = "pgithub.com";
          # No Fable on the work account. Without this the consult-top agent
          # would ask for a model the org blocks, and Claude Code falls back to
          # the *parent's* model (sonnet) rather than to opus — the escalation
          # would silently do nothing. Naming opus here keeps the top rung real.
          hasFable = false;
          # Delegate haiku-shaped work to Copilot's Luna first: this account's
          # Claude allowance is the one worth conserving.
          cheapDelegate = "copilot";
          github_clone_ssh_host_work = "github.com";
          hostname = "${hostnames.work}";
          # No local llama endpoint on this host — opencode falls back to
          # its built-in github-copilot provider.
          opencodeLocalLLM = false;
          primarySSHKey = "~/.ssh/id_work.pub";
          azureDevopsRsaKey = "~/.ssh/id_work_rsa.pub";
          workIdentity = true;
          workIdentitySecretsFile = self + "/secrets/ali-work-laptop-macos/work-identity.enc.yaml";
          # Internal work MCP server: work-only, so only this host gets the
          # flag. Default provider (onepassword) fetches the PAT from the
          # work 1Password account at invocation time, from refs decrypted
          # out of workMcpSecretsFile (kept out of this public repo as
          # plaintext — see home/programs/claude-code/default.nix) — see
          # that file for the launcher and how to switch to Keychain instead
          # (workMcpProvider = "keychain").
          workMcp = true;
          workMcpSecretsFile = self + "/secrets/ali-work-laptop-macos/work-mcp.enc.yaml";
          # The work 1Password account is broken, so work-identity.enc.yaml has
          # no secretspec_work_1password_uri and the sops manifest fails to
          # build. Re-enable once the key is added.
          enableWorkSiftProvider = false;
        };
      })
    ];
    specialArgs = commonArgs // {
      hostname = "${hostnames.work}";
    };
  };
}
