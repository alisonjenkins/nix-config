# Valve Steam Frame (SteamOS, aarch64-linux), standalone home-manager.
#
# Exported as homeModules.steam-frame-config and used by
# homeConfigurations.steamos (flake-modules/hosts/home-only). Unlike the
# deck/ali configs it does not import home-linux: that pulls the whole niri
# desktop, stylix and x86-only GUI apps, none of which belong on the
# headset. It takes the terminal programs that make SSHing into ali-desktop
# pleasant, plus lhns/steam-frame-nix for the Frame's own quirks.
#
# First install, rebuilds and the ali-desktop key step:
# README.md next to this file.
{ config, lib, pkgs, inputs, ... }:
let
  # steam-frame-nix's patches to Steam's VR keyboard (extra keys, swipe,
  # suggestions, F-keys). Off while the "Steam Frame full keyboard" app is in
  # use, since both change the same keyboard. Turning them off stops the
  # helper services and unpatches Steam's UI on the next switch; set to true
  # to bring them back.
  vrKeyboardTweaks = false;

  # Photon (alisonjenkins/photon), built from source on the headset. Nix-built
  # GUI apps get no GPU drivers here (targets.genericLinux.gpu is off), and the
  # host's Mesa can't be loaded into a Nix glibc process, so the wrapper points
  # the Vulkan loader, EGL and GBM at nixpkgs' Mesa (turnip/freedreno for the
  # Adreno GPU; lavapipe is in the same list as a software fallback). Implicit
  # Vulkan layers are off: SteamOS's are built against its own libraries.
  photonUnwrapped = inputs.photon.packages.${pkgs.stdenv.hostPlatform.system}.photon;
  icd = name: "${pkgs.mesa}/share/vulkan/icd.d/${name}_icd.aarch64.json";
  photon = pkgs.symlinkJoin {
    name = "photon-steam-frame";
    paths = [ photonUnwrapped ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      rm $out/bin/photon
      makeWrapper ${photonUnwrapped}/bin/photon $out/bin/photon \
        --set VK_DRIVER_FILES ${icd "freedreno"}:${icd "lvp"} \
        --set VK_LOADER_LAYERS_DISABLE '~implicit~' \
        --set __EGL_VENDOR_LIBRARY_FILENAMES ${pkgs.mesa}/share/glvnd/egl_vendor.d/50_mesa.json \
        --set GBM_BACKENDS_PATH ${pkgs.mesa}/lib/gbm \
        --set LIBGL_DRIVERS_PATH ${pkgs.mesa}/lib/dri
      # Launchers may not have ~/.nix-profile/bin on PATH.
      rm $out/share/applications/photon.desktop
      sed "s|^Exec=photon|Exec=$out/bin/photon|" \
        ${photonUnwrapped}/share/applications/photon.desktop \
        > $out/share/applications/photon.desktop
    '';
  };
  # The Steam (outer) session's runtime dir. Konsole usually runs in the
  # nested Plasma desktop, whose XDG_RUNTIME_DIR is a different, private
  # one, so anything that has to be shared (the SSH agent socket) is named
  # by this absolute path instead.
  outerRuntimeDir = config.steamFrame.session.runtimeDir;
  # Both shells point at the agent in the Steam session's runtime dir; the
  # agent module's default is $XDG_RUNTIME_DIR-relative, which is the wrong
  # (private) dir in the nested desktop. A forwarded agent (SSH into the
  # Frame with -A) is left alone.
  sshAuthSockInit = ''
    if [ -z "''${SSH_CONNECTION:-}" ]; then
      export SSH_AUTH_SOCK="${outerRuntimeDir}/ssh-agent"
    fi
  '';
in
{
  imports = [
    ../../programs/bat
    ../../programs/direnv
    ../../programs/fzf
    ../../programs/gh
    ../../programs/git
    ../../programs/lsd
    ../../programs/nix-index
    ../../programs/ssh
    ../../programs/tmux
    ../../programs/yazi
    ../../programs/zoxide
    ../../programs/zsh
  ];

  home = {
    # Home Manager release this config was first written for; never bump.
    stateVersion = "26.05";
    sessionVariables.EDITOR = "nvim";
    # Plain nixpkgs neovim, not ali-neovim: that one builds a full nixvim
    # (LSPs, DAP, rustaceanvim...) from source on aarch64, since the binary
    # cache has no aarch64-linux builds, and its tests and Codeberg fetches
    # have failed the switch on the Frame. Real editing happens over SSH on
    # ali-desktop.
    packages = with pkgs; [
      neovim
      btop
      curl
      fd
      jq
      just
      ripgrep
      wget
      # Compiles on the Frame on the first switch and whenever the photon
      # input moves (the nightly update bumps it). Only Photon's own crates
      # rebuild unless Cargo.lock changed.
      photon
    ];
  };

  # Same as the deck: HM tracks a release branch, nixpkgs may lag it.
  home.enableNixpkgsReleaseCheck = false;

  targets.genericLinux = {
    enable = true;
    # No GPU drivers for Nix-built GUI apps: their setup writes to /etc as
    # root, and nothing here needs them (steam-frame-nix's template default).
    gpu.enable = false;
  };

  programs.home-manager.enable = true;
  news.display = "silent";

  nix = {
    package = pkgs.nix;
    settings.experimental-features = "nix-command flakes";
    # Periodic GC via a systemd user timer (see ali-desktop-arch-config for
    # the multi-user-daemon caveat). The Frame's storage is shared with
    # games, so keep fewer generations than the desktops do.
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };
  };

  # SteamOS's login shell is bash and /etc/shells is on the read-only root,
  # so chsh to a Nix zsh is out. Instead an interactive bash (Konsole, an
  # SSH login) hands over to zsh. Non-interactive bash (Steam's own
  # scripts, `ssh frame cmd`) is untouched.
  programs.bash = {
    enable = true;
    # mkAfter: last in .bashrc, after nix.sh and hm-session-vars.sh.
    initExtra = lib.mkAfter (sshAuthSockInit + ''
      if [[ $- == *i* && -z ''${ZSH_VERSION:-} && -z ''${NO_ZSH:-} && $TERM != dumb ]]; then
        exec ${config.programs.zsh.package}/bin/zsh -l
      fi
    '');
  };

  # gpg-agent comes from home-common on other Linux hosts; nothing here
  # signs with GPG, and git signing is off (gitGPGSigningKey = "").
  services.ssh-agent.enable = true;
  # .zshenv runs this after hm-session-vars.sh, so it wins over the agent
  # module's default (see sshAuthSockInit; bash gets it in initExtra above).
  programs.zsh.envExtra = sshAuthSockInit;

  # Flatpak apps, from Flathub into the user installation (nix-flatpak).
  # Apps installed by hand (Discover, `flatpak install`) are left alone while
  # uninstallUnmanaged is false; flip it once every wanted app is listed
  # here, and anything else gets removed on the next switch.
  services.flatpak = {
    enable = true;
    packages = [
      "org.mozilla.firefox" # steamFrame.firefox's launcher wraps this one
      "app.zen_browser.zen"
      # Matrix: Photon, from Nix (home.packages above), not a Flatpak.
    ];
    uninstallUnmanaged = false;
    # Weekly `flatpak update` via a user timer; switches stay idempotent.
    update.auto = {
      enable = true;
      onCalendar = "weekly";
    };
  };

  # Kick off the Flatpak install and arm its update timer in the Steam
  # session's user manager. nix-flatpak's own hook can't: HM can't reach that
  # manager from the nested desktop, and the hook skips the install whenever
  # the manager is "degraded" (SteamOS's podman.service already fails).
  # --no-block, and not steamFrame.session.services.start (a blocking start
  # with no failure guard): a slow or failed download mustn't fail or stall
  # the switch. Runs after steamFrameUserServices' daemon-reload.
  home.activation.steamFrameFlatpaks = lib.hm.dag.entryAfter [ "steamFrameUserServices" ] ''
    (
    export XDG_RUNTIME_DIR=${lib.escapeShellArg outerRuntimeDir} DBUS_SESSION_BUS_ADDRESS=${lib.escapeShellArg config.steamFrame.session.bus}
    run /usr/bin/systemctl --user start --no-block \
      flatpak-managed-install.service flatpak-managed-install-timer.timer || true
    )
  '';

  steamFrame = {
    # Started in the Steam session's user manager after every switch (HM
    # itself can't reach it from the nested desktop).
    session.services.start = [ "ssh-agent.service" ];

    keyboard = {
      # XKB layout for physical keyboards in the Steam session; separate from
      # the VR keyboard patches below, so it stays on.
      layout = "gb";
      vr = {
        # Esc/Ctrl/Alt, arrows and real chords on the VR keyboard: needed
        # for nvim and tmux over SSH without a physical keyboard.
        extraKeys = {
          enable = vrKeyboardTweaks;
          escInTopRow = true;
        };
        # Swipe typing, suggestions and Backspace drag.
        enable = vrKeyboardTweaks;
        functionKeys.enable = vrKeyboardTweaks;
      };
    };

    # One clipboard for the Steam session and the nested desktop (builds
    # from source on the first switch).
    clipboardSync.enable = true;

    launcherMenu = {
      sort = true;
      pinDesktop = "bottom";
      closeOnLaunch = true;
      launchDebounceSeconds = 10;
      # Konsole and KDE System Settings without Developer Mode.
      showAllApps = true;
      hiddenApps = [ "lxterminal" "cmake-gui" "firewall-config" "renderdoc" ];
    };

    dashboard = {
      windows = {
        maxScale = 4.0;
        distance.world.max = 10.0;
        distance.theater.max = 12.0;
      };
      steamCloseButton.enable = true;
      windowCurvature.enable = true;
      frameControls.enable = true;
    };

    screenshots.enable = true;

    # Launcher for the Firefox Flatpak (services.flatpak above): VR
    # fullscreen fix and a separate profile for the nested desktop. The Frame
    # has no AV1 decoder, so sites fall back to VP9/H.264 in hardware.
    firefox = {
      enable = true;
      disableAv1 = true;
    };

    # Opt in when wanted:
    # docker.enable = true;                              # rootless Docker
    # pet.enable = true;                                 # ~0.5 GB of baked models
    # dashboard.passthroughToggle.enable = true;         # colour needs an Arcturus RGB camera
  };
}
