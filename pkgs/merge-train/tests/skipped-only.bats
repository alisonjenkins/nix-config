#!/usr/bin/env bats
# A head with only skipped checks is not tested yet. Run by parity.sh, which
# puts this file beside merge-train.bats: the fake GitHub and helpers are that
# file's own, everything above its first case.

# shellcheck disable=SC1090
source <(sed '/^@test /,$d' "$(dirname "$BATS_TEST_FILENAME")/merge-train.bats")

# Makes the first $1 reads of the train's checks show only a skipped one.
skip_train_checks() {
  echo "$1" >"$MT_FIX/train-skipped-left"
  mv "$mt_fake/gh" "$mt_fake/gh-real"
  cat >"$mt_fake/gh" <<EOF
#!$(command -v bash)
set -euo pipefail
train="\$(git -C "\$MT_ORIGIN" rev-parse --verify -q refs/heads/queue/train || true)"
rm -f "\$MT_FIX/conclusion"
if [[ -n "\$train" && "\$*" == *"commits/\$train/check-runs"* ]]; then
  left="\$(cat "\$MT_FIX/train-skipped-left")"
  if ((left > 0)); then
    echo "\$((left - 1))" >"\$MT_FIX/train-skipped-left"
    echo skipped >"\$MT_FIX/conclusion"
  fi
fi
exec "$mt_fake/gh-real" "\$@"
EOF
  chmod +x "$mt_fake/gh"
}

@test "skipped-only 1. a PR with only skipped checks waits, then lands once one passes" {
  make_pr 1 feat-1 f1.txt
  sha="$(origin_sha refs/heads/feat-1)"
  before="$(origin_sha refs/heads/main)"

  echo skipped >"$MT_FIX/conclusion"
  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"checks state is 'none'"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]

  echo success >"$MT_FIX/conclusion"
  run bash "$script"
  [ "$status" -eq 0 ]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha" refs/heads/main
}

@test "skipped-only 2. a train with only skipped checks waits for the rest before landing" {
  make_pr 1 feat-1 f1.txt
  sha="$(origin_sha refs/heads/feat-1)"
  skip_train_checks 2

  QUEUE_CHECKS_REGISTER_TIMEOUT=60 run bash "$script"
  [ "$status" -eq 0 ]
  [ "$(cat "$MT_FIX/train-skipped-left")" = 0 ]
  [ "$(grep -c 'check-runs' "$MT_FIX/calls.log")" -ge 4 ]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha" refs/heads/main
}

@test "skipped-only 3. a train whose checks are all skipped never lands and blames no PR" {
  make_pr 1 feat-1 f1.txt
  before="$(origin_sha refs/heads/main)"
  skip_train_checks 1000

  QUEUE_CHECKS_REGISTER_TIMEOUT=1 run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no checks registered on the train"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
  ! grep -q '^gh pr edit .*queue:failed' "$MT_FIX/calls.log"
}
