{ writeShellApplication, coreutils, findutils, gnugrep, util-linux }:
writeShellApplication {
  name = "sweep-cargo-units";
  runtimeInputs = [ coreutils findutils gnugrep util-linux ];
  text = builtins.readFile ./sweep-cargo-units.sh;
}
