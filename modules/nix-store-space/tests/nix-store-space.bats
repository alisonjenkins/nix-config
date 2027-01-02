#!/usr/bin/env bats
# nix-store-space.sh with fake df and nix-store. FREE holds the free GiB the
# fake df reports; the fake collection sets it to AFTER.

setup() {
  T="$(mktemp -d)"
  export T
  mkdir "$T/bin"
  echo '#!'"$(command -v bash)" | tee "$T/bin/df" >"$T/bin/nix-store"
  cat >>"$T/bin/df" <<'FAKE'
echo Avail
echo "$(($(cat "$T/free") * 1024 * 1024 * 1024))"
FAKE
  cat >>"$T/bin/nix-store" <<'FAKE'
echo "$*" >>"$T/gc-calls"
[ ! -e "$T/gc-fails" ] || exit 1
cat "$T/after" >"$T/free"
FAKE
  chmod +x "$T/bin/"*
  PATH="$T/bin:$PATH"
}

teardown() { rm -rf "$T"; }

space() { # free, after
  echo "$1" >"$T/free"
  echo "${2:-$1}" >"$T/after"
  run bash -euo pipefail "$BATS_TEST_DIRNAME/../nix-store-space.sh" /nix/store "$T/state" 50 100 60
}
collections() { if [ -e "$T/gc-calls" ]; then wc -l <"$T/gc-calls"; else echo 0; fi; }

@test "enough space: no collection, no output" {
  space 50
  [ "$status" -eq 0 ] && [ -z "$output" ]
  [ "$(collections)" -eq 0 ]
}

@test "low space: collects exactly what is missing to the target" {
  space 49 100
  [ "$status" -eq 0 ]
  [ "$(cat "$T/gc-calls")" = "--gc --max-freed $((51 * 1024 * 1024 * 1024))" ]
  [ ! -e "$T/state" ]
}

@test "a collection that frees too little warns and is not repeated at once" {
  space 42 42
  [ "$status" -eq 0 ]
  [[ "$output" == *"<4>Only 42 GiB free"*"grow the disk"* ]]
  space 42
  [ -z "$output" ]
  [ "$(collections)" -eq 1 ]
}

@test "collects again when space drops further" {
  space 42 42
  space 40
  [ "$(collections)" -eq 1 ]
  space 39
  [ "$(collections)" -eq 2 ]
}

@test "collects again after the retry time" {
  echo "$(($(date +%s) - 3601)) $((42 * 1024 * 1024 * 1024))" >"$T/state"
  space 42
  [ "$(collections)" -eq 1 ]
}

@test "recovered space clears the back-off" {
  space 42 42
  space 60
  [ ! -e "$T/state" ]
  space 42
  [ "$(collections)" -eq 2 ]
}

@test "a damaged state file is ignored" {
  echo "garbage here" >"$T/state"
  space 42 100
  [ "$status" -eq 0 ]
  [ "$(collections)" -eq 1 ]
}

@test "a failed collection fails the service and leaves no back-off" {
  touch "$T/gc-fails"
  space 42
  [ "$status" -eq 2 ]
  [[ "$output" == *"nix-store --gc failed"* ]]
  [ ! -e "$T/state" ]
}

@test "bad arguments are refused" {
  run bash -euo pipefail "$BATS_TEST_DIRNAME/../nix-store-space.sh" /nix/store "$T/state" 50
  [ "$status" -eq 2 ]
  run bash -euo pipefail "$BATS_TEST_DIRNAME/../nix-store-space.sh" /nix/store "$T/state" 50 40 60
  [ "$status" -eq 2 ]
  run bash -euo pipefail "$BATS_TEST_DIRNAME/../nix-store-space.sh" /nix/store "$T/state" 5x 100 60
  [ "$status" -eq 2 ]
  [ "$(collections)" -eq 0 ]
}
