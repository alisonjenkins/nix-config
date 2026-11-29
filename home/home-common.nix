{ pkgs
, inputs
, lib
, username
, ...
}: {
  imports = [
    ./autostart
    ./modules/dedup.nix
    ./programs
    ./scripts
    ./themes
    inputs.nix-index-database.homeModules.nix-index
    inputs.plasma-manager.homeModules.plasma-manager
  ];

  # Azure DevOps only supports RSA keys (not ed25519); work machines override
  # this via extraSpecialArgs, personal machines get the empty-string default.
  _module.args.azureDevopsRsaKey = lib.mkDefault "";

  # Machines without the 1Password SSH agent (the Steam Frame) set this false
  # via extraSpecialArgs; see home/programs/ssh.
  _module.args.sshUse1Password = lib.mkDefault true;

  _module.args.enableDifftastic = lib.mkDefault true;

  # Work machines set workIdentity = true and point workIdentitySecretsFile at
  # their sops file; the work email and work SSH public keys are then decrypted
  # at activation instead of being committed to this (public) repo. Personal
  # machines get the defaults and carry no work identity at all.
  # Work machines leave gitEmail unset and get user.email from the decrypted
  # include instead.
  _module.args.gitEmail = lib.mkDefault null;

  _module.args.workIdentity = lib.mkDefault false;
  _module.args.workIdentitySecretsFile = lib.mkDefault null;

  # Work machines render sift's work_1password alias from the work sops file;
  # set this false while that file lacks secretspec_work_1password_uri.
  _module.args.enableWorkSiftProvider = lib.mkDefault true;

  # Total idle seconds before swayidle powers the displays off (DPMS) via niri.
  # Default 30 min for all niri hosts; a host can override via extraSpecialArgs,
  # or set to null to disable. See home/programs/linux-only/swayidle.
  _module.args.screenOffTimeoutSeconds = lib.mkDefault 1800;

  home = {
    inherit username;
    homeDirectory = lib.mkForce (
      if pkgs.stdenv.hostPlatform.isDarwin
      then "/Users/${username}"
      else "/home/${username}"
    );
  };

  fonts = {
    fontconfig.enable = pkgs.stdenv.hostPlatform.isLinux;
  };

  home.sessionVariables = import ./environmentVariables.nix { inherit pkgs; };
  home.shellAliases = import ./shellAliases.nix { inherit pkgs; };

  home.packages =
    [
      pkgs.nix-flake-template-init
    ]
    ++ (if pkgs.stdenv.hostPlatform.isLinux
    then
      (with pkgs;
      [
        # cava
        # mission-center
        # neovide
        # unigine-heaven  # commented out due to hash mismatch
        # vesktop
        appimage-run
        # services.pipewire.jack.enable is gone (deprecated in 26.11 for its
        # global LD_LIBRARY_PATH), so Audacity's "JACK Audio Connection Kit"
        # host only finds PipeWire's libjack through the pw-jack wrapper.
        (symlinkJoin {
          name = "audacity-pw-jack-${audacity.version}";
          inherit (audacity) version meta;
          paths = [ audacity ];
          nativeBuildInputs = [ makeWrapper ];
          postBuild = ''
            rm $out/bin/audacity
            makeWrapper ${pipewire.jack}/bin/pw-jack $out/bin/audacity \
              --add-flags ${audacity}/bin/audacity
          '';
        })
        aws-vault
        awscli2
        bc
        bibata-cursors
        btop
        cachix
        cargo-cross
        cargo-nextest
        catimg
        curl
        dipc
        direnv
        dive
        eog
        # eza
        git
        gnumake
        grim
        just
        kubecm
        kubectl
        kubectx
        kubernetes-helm
        kustomize
        mpc
        networkmanagerapplet
        nurl
        pamixer
        pavucontrol
        prek
        prismlauncher
        qpwgraph
        screen
        slurp
        ssm-session-manager-plugin
        teams-for-linux
        tig
        tty-clock
        unstable.fluxcd
        wget
        wl-clipboard
        wlr-randr
        zenity
        zola
        zoxide
      ]
      ++ (
        if pkgs.stdenv.hostPlatform.system == "x86_64-linux"
        then [
          # inputs.umu.packages.${pkgs.stdenv.hostPlatform.system}.umu
          unstable.lutris
        ]
        else [ ]
      ))
    else [ ]);

  programs.home-manager.enable =
    if pkgs.stdenv.hostPlatform.isLinux
    then true
    else false;
  targets.genericLinux.enable =
    if pkgs.stdenv.hostPlatform.isLinux
    then true
    else false;

  services = {
    # ssh-agent disabled in favour of 1Password's SSH agent (see
    # modules.desktop-1password). Running both fights over SSH_AUTH_SOCK.
    ssh-agent.enable = false;

    gpg-agent = {
      enable = lib.mkIf pkgs.stdenv.hostPlatform.isLinux true;
      enableBashIntegration = true;
      enableZshIntegration = true;
      # kwalletcli was removed in nixpkgs 26.05 (Plasma 5 EOL) with no Qt6
      # drop-in. The previous override forced mainProgram = pinentry-qt
      # anyway, so use the Qt pinentry directly (no KWallet passphrase
      # caching; plain Qt dialog).
      pinentry.package = pkgs.pinentry-qt;
    };
  };

  # HM 26.05 tracks upstream master while nixpkgs is 25.11 stable — expected mismatch
  home.enableNixpkgsReleaseCheck = false;

  home.stateVersion = "24.05";
}
