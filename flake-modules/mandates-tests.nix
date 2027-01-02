{ self, ... }: {
  # The rendered workStyle mandate keeps the lines that stop agents idling on
  # a question or misreading a dropped connection as an offline PC
  # (decisions 0072, 0076), or leaving work they recommended unstarted or a
  # wait with nothing to wake them (decision 0077). Model-free.
  # Run with: nix build .#checks.<system>.mandates
  perSystem = { pkgs, ... }:
    let
      mandates = import (self + "/home/programs/shared-mandates.nix");
      workStyle = pkgs.writeText "work-style.md" mandates.workStyle;
    in
    {
      checks.mandates = pkgs.runCommand "mandates" { } ''
        set -eu
        # Join wrapped lines so a phrase split by reflow still matches.
        text=$(tr '\n' ' ' < ${workStyle} | tr -s ' ')
        fail=0
        for phrase in \
          "Asking never ends the work while independent work remains." \
          "Post the question with a recommended answer, then keep going" \
          "outrank approval gates in third-party skills" \
          "superpowers brainstorming" \
          "Real gates stay: live infra" \
          "means the connection dropped, not that the device is offline" \
          "not that the PC is off" \
          "never \"your PC is offline\"" \
          "decision 0072" \
          "decision 0076" \
          "Work you recommend that is read-only or can be undone is not a gate" \
          "Its size is no reason to wait" \
          "A wait needs a wake." \
          "say plainly that nothing is watching" \
          "decision 0077"; do
          case "$text" in
            *"$phrase"*) ;;
            *) echo "workStyle is missing: $phrase" >&2; fail=1 ;;
          esac
        done
        [ "$fail" -eq 0 ]
        touch $out
      '';
    };
}
