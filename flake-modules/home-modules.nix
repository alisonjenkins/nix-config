{ ... }: {
  flake.homeModules = {
    home-common = import ../home/home-common.nix;
    home-linux = import ../home/home-linux.nix;
    home-macos = import ../home/home-macos.nix;
    programs = import ../home/programs;
    programs-linux-only = import ../home/programs/linux-only;
    programs-macos-only = import ../home/programs/macos-only;
    scripts = import ../home/scripts;
    themes = import ../home/themes;
    autostart = import ../home/autostart;
    vr = import ../home/modules/vr;
    subnautica-vr = import ../home/modules/subnautica-vr;
    beatsaber = import ../home/modules/beatsaber;
    helldivers2-mods = import ../home/modules/helldivers2-mods;
    vr-foveation = import ../home/modules/vr-foveation;
    delegate-to-local =import ../home/modules/delegate-to-local;
    local-llm-client = import ../home/modules/local-llm-client;
    memory-recall =import ../home/modules/memory-recall;
    observability-stack = import ../home/modules/observability-stack;
    rust-build-cache = import ../home/modules/rust-build-cache;
    merge-train = import ../home/modules/merge-train;
    worktree-tidy = import ../home/modules/worktree-tidy;
    kobo-sync = import ../home/modules/kobo-sync;
    antigravity-cli = import ../home/modules/antigravity-cli;
    overseer = import ../home/modules/overseer;
    rootly = import ../home/modules/rootly;
    strobes = import ../home/modules/strobes;
    printing-3d = import ../home/modules/printing-3d;
    wm-river = import ../home/wms/river;

    # Host-specific home-manager configs
    ali-desktop-arch-config = { pkgs, ... }: {
      nix = {
        package = pkgs.nix;
        settings = {
          trusted-users = [ "root" "@wheel" ];
          experimental-features = "nix-command flakes";
        };
        # Periodic GC via a systemd user timer running nix-collect-garbage.
        # Note: on this multi-user nix install a *user* config can't set
        # daemon-level min-free/max-free or auto-optimise-store, so this is
        # periodic GC only (no free-space-triggered GC / store optimise).
        gc = {
          automatic = true;
          dates = "weekly";
          options = "--delete-older-than 60d";
        };
      };
    };
    # Valve Steam Frame (standalone, flake-modules/hosts/home-only).
    steam-frame-config = import ../home/machines/steam-frame;
    steam-deck-config = { pkgs, ... }: {
      nix = {
        package = pkgs.nix;
        settings = {
          trusted-users = [ "root" "@wheel" ];
        };
        # Periodic GC via a systemd user timer (see ali-desktop-arch-config
        # for the multi-user-daemon caveat).
        gc = {
          automatic = true;
          dates = "weekly";
          options = "--delete-older-than 60d";
        };
      };
    };
  };
}
