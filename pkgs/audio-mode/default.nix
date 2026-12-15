{ pkgs, ... }:
pkgs.writeShellApplication {
  name = "audio-mode";
  runtimeInputs = with pkgs; [
    coreutils
    gawk
    gnugrep
    jq
    libnotify
    pipewire
    pulseaudio
  ];
  text = builtins.readFile ./audio-mode.sh;
  meta = {
    description = "Switch audio between the Steam Frame and the desk setup";
    mainProgram = "audio-mode";
  };
}
