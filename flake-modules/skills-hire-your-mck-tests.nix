{ self, ... }: {
  # Runs the packaged hire-your-mck skill end to end on a bundled example.
  # Offline and model-free. There is no python on PATH while the skill's own
  # scripts run, so they must work through the interpreter they carry.
  # Run with: nix build .#checks.<system>.skills-hire-your-mck
  perSystem = { pkgs, ... }:
    let
      inherit (pkgs.callPackage (self + "/home/programs/claude-code/hire-your-mck.nix") { }) skill;
    in
    {
      checks.skills-hire-your-mck = pkgs.runCommand "skills-hire-your-mck" { } ''
        export HOME="$TMPDIR"
        spec=${skill}/examples/freshcart.json
        scripts=${skill}/scripts
        test -s ${skill}/LICENSE

        # A missing jsonschema only warns, so the exit code alone proves little.
        $scripts/check.py "$spec" | tee check.log
        grep -E 'schema.*valid' check.log

        $scripts/render.py "$spec" --out out
        ${skill.python}/bin/python ${./skills-hire-your-mck-tests.py} ${skill} "$spec" out
        touch $out
      '';
    };
}
