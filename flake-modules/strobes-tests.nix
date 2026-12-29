{ self, ... }: {
  # Unit tests for the strobesq CLI, against a local fake server.
  # Run with: nix build .#checks.<system>.strobesq-tests
  perSystem = { pkgs, ... }:
    let
      src = self.lib.repoSubset [ "home/modules/strobes" ];
    in
    {
      checks.strobesq-tests = pkgs.runCommand "strobesq-tests"
        {
          nativeBuildInputs = [ pkgs.python3 ];
          __darwinAllowLocalNetworking = true;
        } ''
        cd ${src}/home/modules/strobes
        PYTHONDONTWRITEBYTECODE=1 HOME="$TMPDIR" python3 -m unittest -v test_strobesq
        touch $out
      '';
    };
}
