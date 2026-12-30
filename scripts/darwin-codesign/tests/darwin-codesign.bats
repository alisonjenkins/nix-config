#!/usr/bin/env bats
# codesign, security and openssl are fakes that log their arguments.

setup() {
  DIR="$BATS_TEST_DIRNAME/.."
  export LOG="$BATS_TEST_TMPDIR/log"
  export APPS_DIR="$BATS_TEST_TMPDIR/apps"
  export CODESIGN="$BATS_TEST_TMPDIR/codesign"
  export SECURITY="$BATS_TEST_TMPDIR/security"
  export OPENSSL="$BATS_TEST_TMPDIR/openssl"
  mkdir -p "$APPS_DIR/One.app" "$APPS_DIR/Two Words.app"
  : >"$LOG"
  fake "$CODESIGN" 'case "$*" in *"$FAIL_ON"*) [[ -z "$FAIL_ON" ]] || exit 1 ;; esac'
  fake "$SECURITY" '[[ "$1" != find-identity || -z "$HAVE_IDENTITY" ]] || echo "  1) ABC \"test-id\""'
  fake "$OPENSSL" ':'
  export FAIL_ON="" HAVE_IDENTITY=1
}

fake() {
  printf '#!%s\necho "%s $*" >>"$LOG"\n%s\n' "$BASH" "${1##*/}" "$2" >"$1"
  chmod +x "$1"
}

@test "signs every app with the identity from the keychain" {
  run bash "$DIR/sign.sh" test-id /kc One.app "Two Words.app"
  [ "$status" -eq 0 ]
  grep -qF "codesign --force --deep --sign test-id --keychain /kc $APPS_DIR/One.app" "$LOG"
  grep -qF "$APPS_DIR/Two Words.app" "$LOG"
}

@test "missing identity warns, signs nothing and does not fail the switch" {
  HAVE_IDENTITY="" run bash "$DIR/sign.sh" test-id /kc One.app
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing signed"* ]]
  ! grep -q '^codesign' "$LOG"
}

@test "a missing or unsignable app warns and the rest are still signed" {
  FAIL_ON=One.app run bash "$DIR/sign.sh" test-id /kc One.app Gone.app "Two Words.app"
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not sign"*One.app* ]]
  [[ "$output" == *"not found"*Gone.app* ]]
  grep -qF "Two Words.app" "$LOG"
}

@test "setup keeps an existing identity" {
  run bash "$DIR/setup.sh" test-id /kc
  [ "$status" -eq 0 ]
  ! grep -q '^openssl' "$LOG"
  ! grep -q '^security import' "$LOG"
}

@test "setup creates and imports a missing identity for codesign only" {
  HAVE_IDENTITY="" run bash "$DIR/setup.sh" test-id /kc
  [ "$status" -eq 0 ]
  grep -q '^openssl req' "$LOG"
  grep -q '^security import .* -k /kc .*-T ' "$LOG"
  ! grep -q '^security import .* -A' "$LOG"
}
