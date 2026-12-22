#!/usr/bin/env bats
# Hermetic tests for the merge-train container entrypoint. The origin is a
# local bare repo and merge-train.sh is replaced by a stub that records what
# it was started with.

setup() {
  entrypoint="$BATS_TEST_DIRNAME/../entrypoint.sh"

  export ORIGIN="$BATS_TEST_TMPDIR/origin.git"
  git init -q --bare -b main "$ORIGIN"
  seed="$BATS_TEST_TMPDIR/seed"
  git init -q -b main "$seed"
  git -C "$seed" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false \
    commit -q --allow-empty -m initial
  git -C "$seed" push -q "$ORIGIN" main

  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  ssh-keygen -t ed25519 -N "" -C train -f "$BATS_TEST_TMPDIR/train-key" -q

  stub="$BATS_TEST_TMPDIR/merge-train-stub.sh"
  cat >"$stub" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
{
  echo "pwd=$PWD"
  echo "args=$*"
  echo "QUEUE_WORKTREE=$QUEUE_WORKTREE"
  echo "QUEUE_ALLOWED_REPOS=$QUEUE_ALLOWED_REPOS"
  echo "QUEUE_REQUIRE_SIGNED=$QUEUE_REQUIRE_SIGNED"
  echo "GH_REPO=$GH_REPO"
  echo "gpgsign=$(git config --get commit.gpgsign)"
} >"$STUB_LOG"
STUB
  chmod +x "$stub"

  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  export GH_TOKEN="ghp_test-token-value"
  export TRAIN_REPO="alisonjenkins/sandbox"
  export TRAIN_CHECKOUT="$BATS_TEST_TMPDIR/work/sandbox"
  export TRAIN_SIGNING_KEY="$BATS_TEST_TMPDIR/train-key"
  export TRAIN_GIT_NAME="Merge Train"
  export TRAIN_GIT_EMAIL="train@example.com"
  export TRAIN_GIT_URL="$ORIGIN"
  export MERGE_TRAIN_SCRIPT="$stub"
  unset QUEUE_ALLOWED_REPOS QUEUE_REQUIRE_SIGNED GIT_CONFIG_GLOBAL
}

@test "every missing variable is named in one error" {
  unset GH_TOKEN TRAIN_SIGNING_KEY
  run bash "$entrypoint"
  [ "$status" -ne 0 ]
  [[ "$output" == *"missing environment: GH_TOKEN TRAIN_SIGNING_KEY"* ]]
  [ ! -e "$STUB_LOG" ]
}

@test "a TRAIN_REPO that is not owner/name is refused" {
  export TRAIN_REPO="alisonjenkins/sandbox;rm -rf /"
  run bash "$entrypoint"
  [ "$status" -ne 0 ]
  [[ "$output" == *"TRAIN_REPO must be owner/name"* ]]
}

@test "an unreadable signing key is reported with the Secret to check" {
  export TRAIN_SIGNING_KEY="$BATS_TEST_TMPDIR/nope"
  run bash "$entrypoint"
  [ "$status" -ne 0 ]
  [[ "$output" == *"signing key not readable at $BATS_TEST_TMPDIR/nope"* ]]
}

@test "a file that is not an SSH private key is refused" {
  echo "not a key" >"$BATS_TEST_TMPDIR/bad-key"
  export TRAIN_SIGNING_KEY="$BATS_TEST_TMPDIR/bad-key"
  run bash "$entrypoint"
  [ "$status" -ne 0 ]
  [[ "$output" == *"not a usable unencrypted SSH private key"* ]]
  [ ! -e "$STUB_LOG" ]
}

@test "first run clones and hands over with signing required" {
  run bash "$entrypoint" --dry-run
  [ "$status" -eq 0 ]
  [ -d "$TRAIN_CHECKOUT/.git" ]
  grep -qx "pwd=$TRAIN_CHECKOUT" "$STUB_LOG"
  grep -qx "args=--dry-run" "$STUB_LOG"
  grep -qx "QUEUE_WORKTREE=$TRAIN_CHECKOUT" "$STUB_LOG"
  grep -qx "QUEUE_ALLOWED_REPOS=alisonjenkins/sandbox" "$STUB_LOG"
  grep -qx "QUEUE_REQUIRE_SIGNED=true" "$STUB_LOG"
  grep -qx "GH_REPO=alisonjenkins/sandbox" "$STUB_LOG"
  grep -qx "gpgsign=true" "$STUB_LOG"
}

@test "MERGE_TRAIN_BIN is run instead of the script" {
  # The sandbox has no /usr/bin/env, so the stub's own shebang would not run.
  printf '#!%s\nexec bash %s "$@"\n' "$(command -v bash)" "$MERGE_TRAIN_SCRIPT" >"$BATS_TEST_TMPDIR/bin-stub"
  chmod +x "$BATS_TEST_TMPDIR/bin-stub"
  export MERGE_TRAIN_BIN="$BATS_TEST_TMPDIR/bin-stub"
  export MERGE_TRAIN_SCRIPT="$BATS_TEST_TMPDIR/does-not-exist"
  run bash "$entrypoint" --dry-run
  [ "$status" -eq 0 ]
  grep -qx "args=--dry-run" "$STUB_LOG"
  grep -qx "QUEUE_REQUIRE_SIGNED=true" "$STUB_LOG"
}

@test "neither MERGE_TRAIN_BIN nor MERGE_TRAIN_SCRIPT is named in the missing list" {
  unset MERGE_TRAIN_SCRIPT MERGE_TRAIN_BIN
  run bash "$entrypoint"
  [ "$status" -ne 0 ]
  [[ "$output" == *"MERGE_TRAIN_BIN or MERGE_TRAIN_SCRIPT"* ]]
}

@test "an explicit QUEUE_ALLOWED_REPOS is kept" {
  export QUEUE_ALLOWED_REPOS="alisonjenkins/other"
  run bash "$entrypoint"
  [ "$status" -eq 0 ]
  grep -qx "QUEUE_ALLOWED_REPOS=alisonjenkins/other" "$STUB_LOG"
}

@test "QUEUE_REQUIRE_SIGNED cannot be turned off from outside" {
  export QUEUE_REQUIRE_SIGNED=false
  run bash "$entrypoint"
  [ "$status" -eq 0 ]
  grep -qx "QUEUE_REQUIRE_SIGNED=true" "$STUB_LOG"
}

@test "the token is never written to disk" {
  run bash "$entrypoint"
  [ "$status" -eq 0 ]
  ! grep -rqs "ghp_test-token-value" "$HOME" "$TRAIN_CHECKOUT"
}

@test "the credential helper answers github.com with the token from the environment" {
  run bash "$entrypoint"
  [ "$status" -eq 0 ]
  run env GIT_CONFIG_GLOBAL="$HOME/.gitconfig" git -C "$TRAIN_CHECKOUT" credential fill \
    <<<$'protocol=https\nhost=github.com\n'
  [ "$status" -eq 0 ]
  [[ "$output" == *"username=x-access-token"* ]]
  [[ "$output" == *"password=ghp_test-token-value"* ]]
}

@test "a merge made with the written config is signed by the train key" {
  run bash "$entrypoint"
  [ "$status" -eq 0 ]
  export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
  cd "$TRAIN_CHECKOUT"
  git checkout -q -b side
  git commit -q --allow-empty -m side
  git checkout -q main
  git commit -q --allow-empty -m main-moves
  git merge -q --no-ff --no-edit side
  run git verify-commit HEAD
  [ "$status" -eq 0 ]
  [[ "$output" == *'Good "git" signature for train@example.com'* ]]
}

@test "a reused checkout drops what a killed run left behind and fetches" {
  run bash "$entrypoint"
  [ "$status" -eq 0 ]

  echo dirty >"$TRAIN_CHECKOUT/untracked.txt"
  git -C "$TRAIN_CHECKOUT" checkout -q --detach
  git -C "$seed" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false \
    commit -q --allow-empty -m newer
  git -C "$seed" push -q "$ORIGIN" main
  rm "$STUB_LOG"

  run bash "$entrypoint"
  [ "$status" -eq 0 ]
  [[ "$output" == *"reusing checkout"* ]]
  [ ! -e "$TRAIN_CHECKOUT/untracked.txt" ]
  [ -z "$(git -C "$TRAIN_CHECKOUT" status --porcelain)" ]
  [ "$(git -C "$TRAIN_CHECKOUT" rev-parse origin/main)" = "$(git -C "$seed" rev-parse HEAD)" ]
  [ -e "$STUB_LOG" ]
}

@test "a reused checkout stuck mid-merge is cleaned up" {
  run bash "$entrypoint"
  [ "$status" -eq 0 ]
  export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
  cd "$TRAIN_CHECKOUT"
  git checkout -q -b a
  echo a >f.txt && git add f.txt && git commit -q -m a
  git checkout -q -b b main
  echo b >f.txt && git add f.txt && git commit -q -m b
  ! git merge -q --no-edit a 2>/dev/null
  [ -e .git/MERGE_HEAD ]
  cd "$BATS_TEST_TMPDIR"
  unset GIT_CONFIG_GLOBAL

  run bash "$entrypoint"
  [ "$status" -eq 0 ]
  [ ! -e "$TRAIN_CHECKOUT/.git/MERGE_HEAD" ]
  [ -z "$(git -C "$TRAIN_CHECKOUT" status --porcelain)" ]
}

@test "a non-empty directory that is not a checkout is never cloned over" {
  mkdir -p "$TRAIN_CHECKOUT"
  echo keep >"$TRAIN_CHECKOUT/precious.txt"
  run bash "$entrypoint"
  [ "$status" -ne 0 ]
  [[ "$output" == *"is not empty and is not a git checkout"* ]]
  [ "$(cat "$TRAIN_CHECKOUT/precious.txt")" = keep ]
}

@test "a PENDING token exits 0 without cloning" {
  export GH_TOKEN=PENDING
  run bash "$entrypoint"
  [ "$status" -eq 0 ]
  [[ "$output" == *"token_not_provisioned"* ]]
  [ ! -e "$TRAIN_CHECKOUT" ]
  [ ! -e "$STUB_LOG" ]
}

@test "a PENDING signing key exits 0 without cloning" {
  printf 'PENDING' >"$BATS_TEST_TMPDIR/pending-key"
  export TRAIN_SIGNING_KEY="$BATS_TEST_TMPDIR/pending-key"
  run bash "$entrypoint"
  [ "$status" -eq 0 ]
  [[ "$output" == *"token_not_provisioned"* ]]
  [ ! -e "$TRAIN_CHECKOUT" ]
}
