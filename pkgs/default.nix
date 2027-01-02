# Custom packages, that can be defined similarly to ones from nixpkgs
# You can build them using 'nix build .#example'
{pkgs, ...}: rec {
  # example = pkgs.callPackage ./example { };
  git-clean = pkgs.callPackage ./git-clean { inherit pkgs; };
  hm-backup-file = pkgs.callPackage ./hm-backup-file { inherit pkgs; };
  kpatch = pkgs.callPackage ./kpatch {};
  lock-session = pkgs.callPackage ./lock-session { inherit pkgs; };
  claude-time-hooks = pkgs.callPackage ./claude-time-hooks { };
  steamvr-ready = pkgs.callPackage ./steamvr-ready { };
  steamvr-session-watch = pkgs.callPackage ./steamvr-session-watch { };
  nix-daemon-cap = pkgs.callPackage ./nix-daemon-cap { };
  nix-flake-template-init = pkgs.callPackage ./nix-flake-template-init {} ;
  suspendScripts = pkgs.callPackage ./suspend-scripts {};
  wallpapers = pkgs.callPackage ./wallpapers {};
  firefox-addons = pkgs.callPackage ./firefox-addons {};
  detect-location = pkgs.callPackage ./detect-location { inherit pkgs; };
  audio-context-volume = pkgs.callPackage ./audio-context-volume { inherit pkgs; };
  audio-mode = pkgs.callPackage ./audio-mode { inherit pkgs; };
  bluetooth-connect = pkgs.callPackage ./bluetooth-connect { inherit pkgs; };
  tiny4linux = pkgs.callPackage ./tiny4linux { inherit pkgs; };
  tiny4linux-gui = pkgs.callPackage ./tiny4linux { inherit pkgs; withCli = false; };
  tiny4linux-cli = pkgs.callPackage ./tiny4linux { inherit pkgs; withGui = false; };
  lucien = pkgs.callPackage ./lucien {};
  kollate-cli = pkgs.callPackage ./kollate {};
  merge-train = pkgs.callPackage ./merge-train {};
  rootly-cli = pkgs.callPackage ./rootly-cli { inherit (pkgs.master) go_1_26; };
  photocraft = pkgs.callPackage ./photocraft {};
  filmcraft = pkgs.callPackage ./filmcraft {};
  effectcraft = pkgs.callPackage ./effectcraft {};
  vectorcraft = pkgs.callPackage ./vectorcraft {};
  lightcraft = pkgs.callPackage ./lightcraft {};
  pdfcraft = pkgs.callPackage ./pdfcraft {};
  designcraft = pkgs.callPackage ./designcraft {};
  uresourced = pkgs.callPackage ./uresourced {};
  xr-video-player = pkgs.callPackage ./xr-video-player {};
  frame-control = pkgs.callPackage ./frame-control {};
  frameport = pkgs.callPackage ./frameport {};
  obs-openvr = pkgs.callPackage ./obs-openvr {};
  piper-voice-jenny-dioco = pkgs.callPackage ./piper-voice-jenny-dioco {};
  piper-tts-talk = pkgs.callPackage ./piper-tts-talk { inherit pkgs; piper-voice = piper-voice-jenny-dioco; };
  caveman = pkgs.callPackage ./caveman {};
  cavekit = pkgs.callPackage ./cavekit {};
  cavemem = pkgs.callPackage ./cavemem {};
  rea = pkgs.callPackage ./rea {};
  spec-kit = pkgs.callPackage ./spec-kit {};
  ffmpeg-git-unstable = pkgs.callPackage ./ffmpeg-git { base = pkgs.unstable.ffmpeg_9; };
  sift = pkgs.callPackage ./sift {};
  update-policy = pkgs.callPackage ./update-policy {};
  camera-fanout = pkgs.callPackage ./camera-fanout {};
  vr-foveation-bench = pkgs.callPackage ./vr-foveation-bench {};
  obscura = pkgs.callPackage ./obscura {};
  camoufox-browser = pkgs.callPackage ./camoufox-browser {};
  create-sky-colonies-server = pkgs.callPackage ./create-sky-colonies-server {};
  minecraft-modpack-tools = pkgs.callPackage ./minecraft-modpack-tools {};
  create-arkana-aeronautics-server = pkgs.callPackage ./create-arkana-aeronautics-server {
    minecraft-modpack-tools = pkgs.callPackage ./minecraft-modpack-tools {};
  };
  create-arkana-aeronautics-client = pkgs.callPackage ./create-arkana-aeronautics-client {};
  magic-vr-pack-server = pkgs.callPackage ./magic-vr-pack-server {
    minecraft-modpack-tools = pkgs.callPackage ./minecraft-modpack-tools {};
  };
  magic-vr-memory = pkgs.callPackage ./magic-vr-memory { inherit magic-vr-pack-server; };
  magic-vr-claims = pkgs.callPackage ./magic-vr-claims { inherit magic-vr-memory magic-vr-pack-server; };
  magic-vr-pack-client = pkgs.callPackage ./magic-vr-pack-client { inherit magic-vr-pack-server; };
  # Test build. Prism matches a pack by its file name, so another name makes a
  # separate instance and leaves the released pack's own alone.
  magic-vr-pack-thaumation-client = magic-vr-pack-client.override { packName = "magic-vr-pack-thaumation"; };
  beatsaber-mods = pkgs.callPackage ./beatsaber-mods {};
  nbt-studio = pkgs.callPackage ./nbt-studio {};
  claude-desktop = pkgs.callPackage ./claude-desktop {};
  scopebuddy = pkgs.callPackage ./scopebuddy {};
  dpdfnet-ladspa = pkgs.callPackage ./dpdfnet-ladspa {};
  pup = pkgs.callPackage ./pup {};
  pup-claude = pkgs.callPackage ./pup-claude {};
  cache-tax = pkgs.callPackage ./cache-tax {};
  savvy-progress = pkgs.callPackage ./savvy-progress {};
  llama-models = pkgs.callPackage ./llama-models {};
  llama-cpp-upstream = pkgs.callPackage ./llama-cpp-upstream { llama-cpp = pkgs.master.llama-cpp; };
  llama-cpp-vulkan = pkgs.callPackage ./llama-cpp-vulkan { llama-cpp = pkgs.master.llama-cpp; };
  memory-recall = pkgs.callPackage ./memory-recall {};
  token-tools = pkgs.callPackage ./token-tools {};
  aquaero-ctl = pkgs.callPackage ./aquaero-ctl {};
  superpowers = pkgs.callPackage ./superpowers {};
  claude-statusbar = pkgs.callPackage ./claude-statusbar {
    python3Packages = pkgs.unstable.python3Packages;
    claude-monitor = pkgs.unstable.claude-monitor;
  };
  positional-audio-bench = pkgs.callPackage ./positional-audio-bench {
    python3Packages = pkgs.unstable.python3Packages;
  };
  positional-audio-bench-datasets = pkgs.callPackage ./positional-audio-bench/datasets.nix { };
  subnautica-vr-mods = pkgs.callPackage ./subnautica-vr-mods { };
  hd2-repatcher = pkgs.callPackage ./hd2-repatcher { };
  arsenal = pkgs.callPackage ./arsenal { };
  blood-lang = pkgs.callPackage ./blood-lang { };
  worktree-tidy = pkgs.callPackage ./worktree-tidy { };
  # Built for whichever platform the package set is instantiated for, so
  # pkgsi686Linux.steam-display-filter gives the 32-bit build the Steam client
  # needs. See the package for why it exists.
  steam-display-filter = pkgs.callPackage ./steam-display-filter { };
  # Both ABIs of the display filter under one prefix, laid out for glibc's $LIB
  # token. Steam is a 32-bit client that spawns 64-bit helpers, and a
  # single-ABI LD_PRELOAD makes every process of the other ABI print "wrong ELF
  # class" before ignoring it; "…/$LIB/libsteam-display-filter.so" lets the
  # loader pick lib or lib64 per process instead.
  #
  # Defined unconditionally on purpose. This file is applied as an overlay to
  # every package set including pkgsi686Linux, and guarding the attribute on
  # `pkgs.stdenv.hostPlatform` would make the overlay's attribute *names*
  # depend on pkgs, which cannot be built until those names are known —
  # infinite recursion. The reference to pkgsi686Linux below is only in the
  # value, which stays lazy and is never forced from the 32-bit set.
  steam-display-filter-multiarch =
    pkgs.runCommand "steam-display-filter-multiarch"
      { meta.description = "steam-display-filter for both ABIs, laid out for \$LIB"; }
      ''
        mkdir -p $out/lib $out/lib64
        ln -s ${pkgs.pkgsi686Linux.steam-display-filter}/lib/libsteam-display-filter.so $out/lib/
        ln -s ${pkgs.steam-display-filter}/lib/libsteam-display-filter.so $out/lib64/
      '';
}
