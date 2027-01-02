{ writeShellApplication, coreutils, findutils }:
writeShellApplication {
  name = "claude-scratch-clean";
  runtimeInputs = [ coreutils findutils ];
  text = builtins.readFile ./clean.sh;
}
