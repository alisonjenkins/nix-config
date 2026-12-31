#!/usr/bin/env bats
# Tests for .github/scripts/pr-check-x86_64-linux.sh: the parallel section
# runner and the batched-eval fallback. `nix` and `git` are stubs on PATH;
# STUB_* variables choose how they misbehave.
#
# Run from repo root:
#   nix run nixpkgs#bats -- .github/scripts/tests/pr-check.bats

SCRIPT="${BATS_TEST_DIRNAME}/../pr-check-x86_64-linux.sh"

setup() {
  WORK="$(mktemp -d)"
  mkdir -p "$WORK/bin" "$WORK/.github/scripts"
  cp "$SCRIPT" "$WORK/.github/scripts/pr-check-x86_64-linux.sh"
  for helper in check-forgecdn-paths.sh check-skill-frontmatter.sh; do
    printf '#!%s\nexit 0\n' "$BASH" >"$WORK/.github/scripts/$helper"
    chmod +x "$WORK/.github/scripts/$helper"
  done
  write_git_stub
  write_nix_stub
  write_iets_stub
  export PATH="$WORK/bin:$PATH"
  export WORK
  cd "$WORK"
}

teardown() {
  # Lets a stub still waiting on it exit, so a failed test leaves nothing spinning.
  touch "$WORK/release"
  if [ -n "${SCRIPT_PID:-}" ]; then kill "$SCRIPT_PID" 2>/dev/null || true; fi
  if [ -f "$WORK/hang.pid" ]; then kill "$(cat "$WORK/hang.pid")" 2>/dev/null || true; fi
  cd /
  rm -rf "$WORK"
}

write_git_stub() {
  cat >"$WORK/bin/git" <<EOF
#!$BASH
echo "\$*" >>"\$WORK/git.log"
if [ "\$*" = "rev-parse --is-shallow-repository" ]; then
  echo "\${STUB_SHALLOW:-false}"
fi
if [ "\${1:-}" = diff ]; then
  # Honour the pathspecs after "--" like git does (a directory matches its
  # children), so a path the script forgot to list is not reported.
  specs=()
  seen=0
  for a in "\$@"; do
    if [ "\$seen" = 1 ]; then specs+=("\$a"); fi
    if [ "\$a" = -- ]; then seen=1; fi
  done
  # STUB_DIFF lines are "<path>" (modified) or "<status><TAB><path>";
  # --name-status prints the status, --name-only drops it.
  status_wanted=0
  case " \$* " in *" --name-status "*) status_wanted=1 ;; esac
  while IFS= read -r line; do
    [ -z "\$line" ] && continue
    case "\$line" in *"\$(printf '\t')"*) st="\${line%%\$(printf '\t')*}"; p="\${line#*\$(printf '\t')}" ;; *) st=M; p="\$line" ;; esac
    if [ "\$status_wanted" = 1 ]; then out="\$st\$(printf '\t')\$p"; else out="\$p"; fi
    if [ "\${#specs[@]}" -eq 0 ]; then echo "\$out"; continue; fi
    for s in "\${specs[@]}"; do
      case "\$p" in "\$s" | "\$s"/*) echo "\$out"; break ;; esac
    done
  done <<<"\${STUB_DIFF:-}"
fi
exit 0
EOF
  chmod +x "$WORK/bin/git"
}

write_nix_stub() {
  cat >"$WORK/bin/nix" <<EOF
#!$BASH
args="\$*"
echo "\$args" >>"\$WORK/nix.log"
case "\$args" in
  *"--apply builtins.attrNames"*)
    case "\$args" in
      *devShells*) echo '["shell"]' ;;
      *packages*) echo '["good","bad","token-tools"]' ;;
      *) echo '["m"]' ;;
    esac ;;
  *"builtins.filter"*) echo '["host1"]' ;;
  *deepSeq*)
    if [ -n "\${STUB_BATCH_FAIL:-}" ]; then exit 1; fi
    case "\$args" in
      *nixosConfigurations*)
        if [ -n "\${STUB_HOSTS_WAIT:-}" ]; then
          until [ -e "\$WORK/release" ]; do sleep 0.1; done
        fi ;;
      *packages*)
        if [ -n "\${STUB_HANG_PACKAGES:-}" ]; then
          echo \$\$ >"\$WORK/hang.pid"
          exec sleep 300
        fi ;;
    esac
    echo ok ;;
  *nixosModules.m*)
    if [ -n "\${STUB_BAD_MODULE:-}" ]; then exit 1; fi
    echo ok ;;
  *".bad.drvPath"*) echo "error: bad does not evaluate" >&2; exit 1 ;;
  "build "*delegation-bats*)
    if [ -n "\${STUB_KILL_SECTION:-}" ]; then kill -9 \$PPID; fi ;;
  "build "*--keep-going*)
    echo "\$args" >>"\$WORK/checks.log"
    if [ -n "\${STUB_CHECK_EVAL_FAIL:-}" ]; then
      echo "error: attribute 'nope' missing" >&2; exit 1
    fi
    if [ -n "\${STUB_CHECK_FAIL:-}" ]; then
      echo "\${STUB_CHECK_FAIL}> not ok 3 a test"
      echo "error: builder for '/nix/store/0123456789abcdfghijklmnpqrsvwxyz-\${STUB_CHECK_FAIL}.drv' failed with exit code 1" >&2
      exit 1
    fi ;;
  "build "*packages.x86_64-linux.iets*)
    if [ -z "\${STUB_IETS:-}" ]; then echo "error: iets is not cached" >&2; exit 1; fi
    echo "\$WORK/iets" ;;
  "build "*packages*) echo "\$args" >>"\$WORK/build.log" ;;
  "shell "*)
    shift
    while [ "\$1" != "--command" ]; do shift; done
    shift
    exec "\$@" ;;
  *) echo ok ;;
esac
EOF
  chmod +x "$WORK/bin/nix"
}

# iets, which nix's stub "fetches" only when STUB_IETS is set. STUB_IETS=fail
# makes every evaluation fail, STUB_IETS=hang makes the packages one hang.
write_iets_stub() {
  mkdir -p "$WORK/iets/bin"
  cat >"$WORK/iets/bin/iets" <<EOF
#!$BASH
echo "\$* NIX_CONFIG=\$(tr '\n' ';' <<<"\${NIX_CONFIG:-}")" >>"\$WORK/iets.log"
case "\$STUB_IETS \$*" in
  fail*) echo "error: iets has no such builtin" >&2; exit 1 ;;
  hang*packages*) echo \$\$ >"\$WORK/hang.pid"; exec sleep 300 ;;
  *"builtins.filter"*) echo '["host1"]' ;;
  *) echo '"ok"' ;;
esac
EOF
  chmod +x "$WORK/iets/bin/iets"
}

@test "iets evaluates every set, and Nix none of them" {
  export STUB_IETS=1
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok: .#nixosModules (1 entries, batched)"* ]]
  [[ "$output" == *"ok: .#packages.x86_64-linux (3 entries, batched)"* ]]
  [[ "$output" == *"ok: aarch64-linux nixosConfigurations (1 hosts, batched)"* ]]
  [ "$(grep -c deepSeq "$WORK/iets.log")" -eq 6 ]
  ! grep -qE "deepSeq|builtins.filter" "$WORK/nix.log"
}

@test "iets is only substituted, never built" {
  export STUB_IETS=1
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  grep "packages.x86_64-linux.iets" "$WORK/nix.log" | grep -q -- "--max-jobs 0 --builders "
}

@test "without iets, Nix evaluates and the check still passes" {
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"notice: iets is not available, evaluating with Nix:"*"iets is not cached"* ]]
  [ ! -e "$WORK/iets.log" ]
  [ "$(grep -c deepSeq "$WORK/nix.log")" -eq 6 ]
}

@test "a set iets cannot evaluate goes to Nix, which decides" {
  export STUB_IETS=fail
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"notice: iets could not evaluate .#packages.x86_64-linux, using Nix:"* ]]
  [[ "$output" == *"error: iets has no such builtin"* ]]
  [[ "$output" == *"ok: .#packages.x86_64-linux (3 entries, batched)"* ]]

  export STUB_BATCH_FAIL=1
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAILED: .#packages.x86_64-linux.bad"* ]]
}

@test "host evaluations may not build, with iets or Nix" {
  export STUB_IETS=1
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  grep "nixosConfigurations.*deepSeq" "$WORK/iets.log" | grep -q "max-jobs = 0"
  ! grep "packages.*deepSeq" "$WORK/iets.log" | grep -q "max-jobs = 0"
}

@test "a failed module batch names the broken module" {
  export STUB_BATCH_FAIL=1 STUB_BAD_MODULE=1
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAILED: .#nixosModules.m"* ]]
  [[ "$output" == *"ok: .#homeModules.m"* ]]
}

@test "passes and batches each set when every eval succeeds" {
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok: .#packages.x86_64-linux (3 entries, batched)"* ]]
  [[ "$output" == *"ok: aarch64-linux nixosConfigurations (1 hosts, batched)"* ]]
  [[ "$output" != *"FAILED"* ]]
}

@test "fetching the base branch does not shallow a full clone" {
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  grep -q "^fetch .*origin main" "$WORK/git.log"
  ! grep -q -- "--depth" "$WORK/git.log"
}

@test "fetching the base branch stays shallow in a shallow checkout" {
  export STUB_SHALLOW=true
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  grep -q "^fetch .*--depth=1 origin main" "$WORK/git.log"
}

@test "a failed batch falls back to per-entry evals and names the broken one" {
  export STUB_BATCH_FAIL=1
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"ok: .#packages.x86_64-linux.good"* ]]
  [[ "$output" == *"FAILED: .#packages.x86_64-linux.bad"* ]]
  [[ "$output" == *"error: bad does not evaluate"* ]]
}

@test "a section killed before it reports is FAILED, not waited on forever" {
  export STUB_KILL_SECTION=1
  run timeout 60 bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"delegation script tests (bats): FAILED"* ]]
  [[ "$output" == *"hetzner-volume-verify script tests (bats): ok"* ]]
}

@test "a finished section prints while a slower one is still running" {
  export STUB_HOSTS_WAIT=1
  bash .github/scripts/pr-check-x86_64-linux.sh >"$WORK/out.log" 2>&1 &
  SCRIPT_PID=$!
  # The hosts section blocks until $WORK/release exists, so it is still
  # running for as long as we wait here, however slow the other sections are.
  for _ in $(seq 1 300); do
    if grep -q "CurseForge CDN paths, skill frontmatter: ok" "$WORK/out.log"; then break; fi
    sleep 0.1
  done
  grep -q "CurseForge CDN paths, skill frontmatter: ok" "$WORK/out.log"
  kill -0 "$SCRIPT_PID"
  ! grep -q "aarch64-linux nixosConfigurations (evaluated): " "$WORK/out.log"
  touch "$WORK/release"
  wait "$SCRIPT_PID"
  SCRIPT_PID=
  grep -q "aarch64-linux nixosConfigurations (evaluated): ok" "$WORK/out.log"
}

@test "cancelling the script also stops the nix clients under its sections" {
  export STUB_HANG_PACKAGES=1
  cancel_kills_the_hung_client
}

@test "cancelling the script also stops iets under its sections" {
  export STUB_IETS=hang
  cancel_kills_the_hung_client
}

cancel_kills_the_hung_client() {
  bash .github/scripts/pr-check-x86_64-linux.sh >"$WORK/out.log" 2>&1 &
  SCRIPT_PID=$!
  for _ in $(seq 1 50); do
    if [ -s "$WORK/hang.pid" ]; then break; fi
    sleep 0.1
  done
  hung="$(cat "$WORK/hang.pid")"
  kill -0 "$hung"
  kill -TERM "$SCRIPT_PID"
  wait "$SCRIPT_PID" || true
  SCRIPT_PID=
  for _ in $(seq 1 30); do
    if ! kill -0 "$hung" 2>/dev/null; then break; fi
    sleep 0.1
  done
  ! kill -0 "$hung" 2>/dev/null
}

@test "a change under scripts/token-tools builds the token-tools package" {
  export STUB_DIFF=$'scripts/token-tools/cc-obs-ledger/src/otlp.rs\nscripts/token-tools/Cargo.lock\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"built: .#packages.x86_64-linux.token-tools"* ]]
  [ "$(grep -c token-tools "$WORK/build.log")" -eq 1 ]
}

@test "a change to the question pack builds the token-tools package" {
  export STUB_DIFF=$'docs/token-efficiency/questions.yaml\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"built: .#packages.x86_64-linux.token-tools"* ]]
}

@test "a change under pkgs/ still builds only that package" {
  export STUB_DIFF=$'pkgs/good/default.nix\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"built: .#packages.x86_64-linux.good"* ]]
  ! grep -q token-tools "$WORK/build.log"
}

@test "an unrelated change builds no package" {
  export STUB_DIFF=$'docs/other.md\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [ ! -e "$WORK/build.log" ]
}

@test "a docs-only change runs no nix eval or build" {
  export STUB_DIFF=$'docs/other.md\nREADME.md\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"aarch64-linux nixosConfigurations (evaluated): skipped"* ]]
  [[ "$output" == *"packages.x86_64-linux (evaluated; changed ones built): skipped"* ]]
  [[ "$output" == *"shared skills (lint, triggers, script tests): skipped"* ]]
  [[ "$output" == *"REA with the pinned Ghidra and JDK: skipped"* ]]
  [[ "$output" == *"CurseForge CDN paths, skill frontmatter: ok"* ]]
  ! grep -q "^eval\|^build" "$WORK/nix.log"
}

@test "editing a skill's markdown runs the skill checks and that skill's tests" {
  export STUB_DIFF=$'home/skills/delegation/SKILL.md\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"delegation script tests (bats): ok"* ]]
  [[ "$output" == *"shared skills (lint, triggers, script tests): ok"* ]]
  [[ "$output" == *"copilot-cli script tests (bats): skipped"* ]]
  [[ "$output" == *"aarch64-linux nixosConfigurations (evaluated): skipped"* ]]
  ! grep -q "^eval" "$WORK/nix.log"
}

@test "the skill checks are built in one nix build, not one after another" {
  export STUB_DIFF=$'home/skills/delegation/SKILL.md\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$WORK/checks.log")" -eq 1 ]
  for c in skills-lint skills-triggers git-skill-bats skills-project-management \
    skills-time-management skills-repo-audit skills-docs-audit skills-local-llm-setup \
    skills-behaviour-evals skills-mutation skills-nix; do
    grep -q "checks.x86_64-linux.$c\( \|$\)" "$WORK/checks.log"
  done
}

@test "changing the hire-your-mck package or its test runs its check" {
  for f in home/programs/claude-code/hire-your-mck.nix \
    flake-modules/skills-hire-your-mck-tests.py; do
    : >"$WORK/nix.log"
    export STUB_DIFF="$f"$'\n'
    run bash .github/scripts/pr-check-x86_64-linux.sh
    [ "$status" -eq 0 ]
    [[ "$output" == *"hire-your-mck skill, end to end: ok"* ]]
    grep -q "checks.x86_64-linux.skills-hire-your-mck" "$WORK/nix.log"
  done
}

@test "a failing skill check fails the section and is named, with its log" {
  export STUB_DIFF=$'home/skills/delegation/SKILL.md\n'
  export STUB_CHECK_FAIL=skills-mutation
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"shared skills (lint, triggers, script tests): FAILED"* ]]
  [[ "$output" == *"FAILED: checks.x86_64-linux.skills-mutation"* ]]
  [[ "$output" == *"skills-mutation> not ok 3 a test"* ]]
  [[ "$output" != *"FAILED: checks.x86_64-linux.skills-lint"* ]]
}

@test "a skill-check build that fails without naming a check names them all" {
  export STUB_DIFF=$'home/skills/delegation/SKILL.md\n'
  export STUB_CHECK_EVAL_FAIL=1
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: attribute 'nope' missing"* ]]
  [[ "$output" == *"FAILED: checks.x86_64-linux.skills-lint (nix build failed before naming a check)"* ]]
  [[ "$output" == *"FAILED: checks.x86_64-linux.skills-nix (nix build failed before naming a check)"* ]]
}

@test "adding a file counts as an eval change, whatever its type" {
  export STUB_DIFF=$'A\thome/skills/new-skill/SKILL.md\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok: aarch64-linux nixosConfigurations (1 hosts, batched)"* ]]
  [[ "$output" == *"ok: .#packages.x86_64-linux (3 entries, batched)"* ]]
}

@test "a modified JSON file counts as an eval change" {
  export STUB_DIFF=$'home/programs/linux-only/uhk-keymaps/base-user-config.json\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok: aarch64-linux nixosConfigurations (1 hosts, batched)"* ]]
}

@test "a module change evaluates every aarch64 host" {
  export STUB_DIFF=$'modules/base/default.nix\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok: aarch64-linux nixosConfigurations (1 hosts, batched)"* ]]
  grep "builtins.filter" "$WORK/nix.log" | grep -q "(n: true &&"
  [[ "$output" == *"shared skills (lint, triggers, script tests): skipped"* ]]
  [[ "$output" == *"REA with the pinned Ghidra and JDK: skipped"* ]]
}

@test "a change inside one host's directory evaluates only that host" {
  export STUB_DIFF=$'flake-modules/hosts/ali-mba-linux/default.nix\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  grep "builtins.filter" "$WORK/nix.log" | grep -q '"ali-mba-linux" ]'
  [[ "$output" == *"packages.x86_64-linux (evaluated; changed ones built): skipped"* ]]
  [[ "$output" == *"nixosModules, homeModules, overlays, devShells.x86_64-linux: ok"* ]]
}

@test "a pahole patch change runs the CachyOS kernel hash check" {
  export STUB_DIFF=$'patches/pahole/0002-some.patch\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"CachyOS kernel hash does not follow nixpkgs: ok"* ]]
  [[ "$output" == *"packages.x86_64-linux (evaluated; changed ones built): skipped"* ]]
}

@test "a flake.lock change runs every section" {
  export STUB_DIFF=$'flake.lock\n'
  run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"flake.lock changed: running every section"* ]]
  [[ "$output" != *"skipped (the PR"* ]]
}

@test "PR_CHECK_FULL=1 runs every section whatever changed" {
  export STUB_DIFF=$'docs/other.md\n'
  PR_CHECK_FULL=1 run bash .github/scripts/pr-check-x86_64-linux.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *"skipped (the PR"* ]]
  [[ "$output" == *"ok: aarch64-linux nixosConfigurations (1 hosts, batched)"* ]]
}
