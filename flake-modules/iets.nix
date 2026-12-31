# packages.x86_64-linux.iets: the evaluator the CVE scan (scripts/cve-lib.sh) and
# the PR check (.github/scripts/pr-check-x86_64-linux.sh) use.
# build-and-cache.yaml pushes it to the binary cache.
{ inputs, ... }:
{
  perSystem = { system, ... }: {
    packages = inputs.nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {
      iets = inputs.iets.packages.${system}.default;
    };
  };
}
