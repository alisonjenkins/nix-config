{ inputs, self, ... }:
let
  lib = inputs.nixpkgs.lib;
in
{
  # Runs vcache-run against synthetic sysfs trees.
  #
  # Run with: nix build .#checks.x86_64-linux.vcache-run
  perSystem = { system, pkgs, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      checks.vcache-run =
        let
          vcache-run = pkgs.callPackage (self + "/pkgs/vcache-run") { };
        in
        pkgs.runCommand "vcache-run-test" { nativeBuildInputs = [ vcache-run ]; } ''
          fail() { echo "FAIL: $*" >&2; cat log >&2 || true; exit 1; }
          cpu() { # root cpu size shared_cpu_list
            mkdir -p "$1/cpu$2/cache/index3"
            echo "$3" > "$1/cpu$2/cache/index3/size"
            echo "$4" > "$1/cpu$2/cache/index3/shared_cpu_list"
          }
          affinity() { VCACHE_RUN_CPU_ROOT="$1" vcache-run grep Cpus_allowed_list /proc/self/status 2>log | cut -f2; }

          all="$(grep Cpus_allowed_list /proc/self/status | cut -f2)"
          allowed="''${all%%[,-]*}"

          cpu big_first 0 98304K "$allowed"; cpu big_first 1 32768K 4095
          [ "$(affinity big_first)" = "$allowed" ] || fail "not pinned, big die first"
          grep -q "state=pinned cpus=$allowed size_kib=98304" log || fail "pin not logged"

          cpu big_last 0 32768K 4095; cpu big_last 1 98304K "$allowed"
          [ "$(affinity big_last)" = "$allowed" ] || fail "not pinned, big die last"

          cpu equal 0 32768K "$allowed"; cpu equal 1 32768K 4095
          [ "$(affinity equal)" = "$all" ] || fail "pinned with equal caches"
          grep -q "reason=equal_l3" log || fail "equal caches not logged"

          mkdir none
          [ "$(affinity none)" = "$all" ] || fail "pinned without L3 info"
          grep -q "reason=no_l3_info" log || fail "missing L3 info not logged"

          cpu bad 0 98304K 4095; cpu bad 1 32768K "$allowed"
          [ "$(affinity bad)" = "$all" ] || fail "command did not run after a failed pin"
          grep -q "state=failed cpus=4095" log || fail "failed pin not logged"

          rc=0; VCACHE_RUN_CPU_ROOT=none vcache-run sh -c 'exit 7' 2>log || rc=$?
          [ "$rc" = 7 ] || fail "exit code $rc, want 7"
          rc=0; vcache-run 2>log || rc=$?
          [ "$rc" = 2 ] || fail "no-argument exit code $rc, want 2"

          touch $out
        '';
    };
}
