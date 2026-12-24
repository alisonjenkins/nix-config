#!/usr/bin/env bats
# Tests for how the CI upload scripts hand the cache token to niks3.
# `niks3`, `nix`, `nix-store`, `git` and `sudo` are stubs on PATH.
#
# Run from repo root:
#   nix run nixpkgs#bats -- .github/scripts/tests/niks3-push.bats

bats_require_minimum_version 1.5.0

SCRIPTS="${BATS_TEST_DIRNAME}/.."
TOKEN=supersecrettoken

setup() {
  WORK="$(mktemp -d)"
  export WORK
  mkdir -p "$WORK/bin" "$WORK/runner-temp" "$WORK/gcroots"
  export NIKS3_LOG="$WORK/niks3.log"
  write_stub niks3 <<'STUB'
file="${NIKS3_AUTH_TOKEN_FILE:-}"
{
  echo "argv: $*"
  echo "file: $file"
  [ ! -f "$file" ] || echo "mode: $(stat -c %a "$file") content: $(cat "$file")"
} >>"$NIKS3_LOG"
exit "${STUB_NIKS3_EXIT:-0}"
STUB
  # `nix path-info --recursive <paths>` echoes the paths; `nix build` prints one.
  write_stub nix <<'STUB'
case "$1" in
  path-info) shift 2; printf '%s\n' "$@" ;;
  build) echo /nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-built ;;
esac
STUB
  write_stub nix-store </dev/null
  write_stub git </dev/null
  write_stub sudo </dev/null
  export PATH="$WORK/bin:$PATH"
  export RUNNER_TEMP="$WORK/runner-temp"
  export NIKS3_QUEUE="$WORK/queue"
  export NIKS3_GCROOT_DIR="$WORK/gcroots"
  export NIKS3_SERVER_URL=https://api.example
  export NIKS3_MAX_RETRIES=1
  export NIKS3_TOKEN="$TOKEN"
}

teardown() {
  rm -rf "$WORK"
}

write_stub() {
  { echo "#!$BASH"; cat; } >"$WORK/bin/$1"
  chmod +x "$WORK/bin/$1"
}

# push_step <command> — a workflow step that starts the drainer, queues one
# path and runs <command>. Its own shell, as in CI: the script sets an EXIT trap.
push_step() {
  run "$BASH" -c '
    set -e
    source "$1/niks3-background-push.sh"
    niks3_start_drainer
    echo /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-foo >>"$NIKS3_QUEUE"
    eval "$2"
  ' step "$SCRIPTS" "$1"
}

token_files() {
  grep -rlF "$TOKEN" "$RUNNER_TEMP" || true
}

@test "background push: the token reaches niks3 in a 0600 file, not in argv" {
  push_step niks3_stop_and_final_push
  [ "$status" -eq 0 ]
  grep -q '^argv: push .*-foo$' "$NIKS3_LOG"
  run ! grep -E '^argv: .*(--auth-token|supersecrettoken)' "$NIKS3_LOG"
  grep -qx "mode: 600 content: $TOKEN" "$NIKS3_LOG"
}

@test "background push: the token file is gone after the final push" {
  push_step 'niks3_stop_and_final_push; ls -A "$RUNNER_TEMP"; echo end-of-step'
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = end-of-step ]
  [ "${lines[-2]}" = "[drainer] Stopped" ]
}

@test "background push: the token file is gone when the step fails early" {
  push_step 'grep -rqF supersecrettoken "$RUNNER_TEMP" && echo file-existed
    touch "$NIKS3_QUEUE.stop"; exit 7'
  [ "$status" -eq 7 ]
  [[ "$output" == *file-existed* ]]
  [ -z "$(token_files)" ]
}

@test "background push: tracing the step does not log the token" {
  push_step 'niks3_stop_and_final_push; set -x; niks3_start_drainer
    echo /nix/store/cccccccccccccccccccccccccccccccc-traced >>"$NIKS3_QUEUE"
    niks3_stop_and_final_push'
  [ "$status" -eq 0 ]
  [[ "$output" == *"+ niks3_start_drainer"* ]]
  grep -q '^argv: push .*-traced$' "$NIKS3_LOG"
  [[ "$output" != *"$TOKEN"* ]]
}

@test "background push: a missing token stops the step with a clear error" {
  unset NIKS3_TOKEN
  push_step 'echo not-reached'
  [ "$status" -ne 0 ]
  [[ "$output" == *"NIKS3_TOKEN"* ]]
  [[ "$output" != *not-reached* ]]
  [ -z "$(ls -A "$RUNNER_TEMP")" ]
}

@test "background push: upload URLs in the output are still redacted" {
  write_stub niks3 <<'STUB'
echo "PUT https://s3.example/nar?X-Amz-Signature=deadbeef failed"
STUB
  push_step niks3_stop_and_final_push
  [[ "$output" == *"https://s3.example/nar?<REDACTED>"* ]]
  [[ "$output" != *deadbeef* ]]
}

@test "ec2 build: niks3 reads the builder's token file, nothing in argv" {
  # The script's fixed /tmp and home paths move into the test's own directory.
  mkdir -p "$WORK/tmp" "$WORK/home/nix-config"
  sed "s@/tmp/@$WORK/tmp/@g; s@^export TMPDIR=.*@export TMPDIR=$WORK/tmp@" \
    "$SCRIPTS/ec2-build.sh" >"$WORK/ec2-build.sh"
  HOME="$WORK/home" run "$BASH" "$WORK/ec2-build.sh" .#thing
  [ "$status" -eq 0 ]
  grep -q '^argv: push .*-built$' "$NIKS3_LOG"
  run ! grep -e --auth-token "$NIKS3_LOG"
  grep -qx 'file: /etc/niks3-token' "$NIKS3_LOG"
}

# The ec2 drainer only pushes after 5 s, so its call is checked in the source.
@test "no CI script passes --auth-token" {
  run ! grep -rnE --exclude-dir=tests -e '--auth-token([ =]|$)' "$SCRIPTS"
}
