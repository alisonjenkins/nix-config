#!/usr/bin/env bats

load 'sandbox-path-helpers'

setup() {
  script_dir="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  script="$script_dir/../merge-onto-default.sh"
  stage_fakes_and_export_path "$script_dir"
  export FAKE_GH_FIXTURES="$BATS_TEST_TMPDIR/fixtures"
  mkdir -p "$FAKE_GH_FIXTURES"
  # Default: a PR exists, checks pass. pr-head-sha stays unset so every
  # test also exercises the re-push-before-checking path, harmlessly.
  echo 1 >"$FAKE_GH_FIXTURES/pr-number.txt"
  # The head's checks register on the first poll unless a test says
  # otherwise; no sleeping between polls.
  export MERGE_ONTO_DEFAULT_CHECKS_REGISTER_INTERVAL=0
  export MERGE_ONTO_DEFAULT_CHECKS_REGISTER_TIMEOUT=5

  origin="$BATS_TEST_TMPDIR/origin.git"
  git init -q --bare "$origin"

  repo="$BATS_TEST_TMPDIR/repo"
  git clone -q "$origin" "$repo"
  cd "$repo"
  git config user.email "test@example.com"
  git config user.name "Test User"
  # Direct pushes to main must not require signing for most of these
  # tests -- only the signing-specific tests turn it on.
  git config commit.gpgsign false

  echo base >base.txt
  git add base.txt
  git commit -q -m base
  git branch -M main
  git push -q -u origin main
  git remote set-head origin main
}

feature_branch_with_commit() {
  git switch -q -c feature
  echo "$1" >feature.txt
  git add feature.txt
  git commit -q -m "$1"
}

@test "no args required; extra args print usage and exit 1" {
  run bash "$script" extra-arg
  [ "$status" -eq 1 ]
  [[ "$output" == *"usage:"* ]]
}

@test "detached HEAD errors clearly" {
  git checkout -q --detach main
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"detached HEAD"* ]]
}

@test "no origin remote errors clearly (checked before default-branch detection)" {
  cd "$BATS_TEST_TMPDIR"
  git init -q noremote
  cd noremote
  git config user.email "test@example.com"
  git config user.name "Test User"
  git commit -q --allow-empty -m init
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'origin' remote"* ]]
}

@test "already on the default branch errors clearly" {
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"already on the default branch"* ]]
}

@test "rebases and fast-forward-pushes a clean feature branch directly onto main" {
  feature_branch_with_commit "one"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"signatures intact"* ]]

  run git ls-remote origin refs/heads/main
  remote_sha="${output%%$'\t'*}"
  run git rev-parse HEAD
  [ "$remote_sha" = "$output" ]
}

@test "rebases onto an advanced main before pushing" {
  feature_branch_with_commit "one"

  git switch -q main
  echo advance >advance.txt
  git add advance.txt
  git commit -q -m advance
  git push -q origin main
  git switch -q feature

  run bash "$script"
  [ "$status" -eq 0 ]

  run git ls-remote origin refs/heads/main
  remote_sha="${output%%$'\t'*}"
  run git rev-parse HEAD
  [ "$remote_sha" = "$output" ]
  run git log --format=%s -1
  [ "$output" = "one" ]
}

@test "a rebase conflict stops before any push is attempted" {
  feature_branch_with_commit "one"
  echo "conflict-from-feature" >base.txt
  git commit -q -am "conflicting-feature-change"

  git switch -q main
  echo "conflict-from-main" >base.txt
  git commit -q -am "conflicting-main-change"
  git push -q origin main
  git switch -q feature

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" != *"pushing"* ]]
}

@test "refuses to push unsigned commits when commit.gpgsign is true" {
  git config commit.gpgsign true
  git config gpg.format ssh
  ssh-keygen -t ed25519 -N "" -f "$BATS_TEST_TMPDIR/key" -q
  git config user.signingkey "$BATS_TEST_TMPDIR/key"
  git config gpg.ssh.program ssh-keygen

  git switch -q -c feature
  echo one >feature.txt
  git add feature.txt
  git commit -q --no-gpg-sign -m one

  run git ls-remote origin refs/heads/main
  before_main="${output%%$'\t'*}"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"unsigned"* ]]

  run git ls-remote origin refs/heads/main
  after_main="${output%%$'\t'*}"
  [ "$before_main" = "$after_main" ]
}

@test "no open PR found errors clearly instead of pushing ungated" {
  rm "$FAKE_GH_FIXTURES/pr-number.txt"
  touch "$FAKE_GH_FIXTURES/no-pr"
  feature_branch_with_commit "one"

  run git ls-remote origin refs/heads/main
  before_main="${output%%$'\t'*}"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no open PR found"* ]]

  run git ls-remote origin refs/heads/main
  after_main="${output%%$'\t'*}"
  [ "$before_main" = "$after_main" ]
}

@test "refuses to push when the PR's checks fail" {
  touch "$FAKE_GH_FIXTURES/checks-fail"
  feature_branch_with_commit "one"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"checks did not all pass"* ]]
  [[ "$output" != *"pushing feature onto"* ]]
}

@test "proceeds when no checks register on the head within the grace period" {
  echo 0 >"$FAKE_GH_FIXTURES/head-check-runs.txt"
  touch "$FAKE_GH_FIXTURES/checks-no-checks"
  export MERGE_ONTO_DEFAULT_CHECKS_REGISTER_TIMEOUT=0
  feature_branch_with_commit "one"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to gate on, proceeding"* ]]
  [[ "$output" == *"signatures intact"* ]]
}

@test "refuses to push when gh reports no checks but the head has checks registered" {
  # The race after a re-push: gh pr checks momentarily sees nothing on the
  # new head, though GitHub has already registered its check runs.
  touch "$FAKE_GH_FIXTURES/checks-no-checks"
  feature_branch_with_commit "one"

  run git ls-remote origin refs/heads/main
  before_main="${output%%$'\t'*}"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"checks did not all pass"* ]]
  [[ "$output" != *"nothing to gate on"* ]]

  run git ls-remote origin refs/heads/main
  after_main="${output%%$'\t'*}"
  [ "$before_main" = "$after_main" ]
}

@test "waits for the head's checks to register before watching them" {
  echo 3 >"$FAKE_GH_FIXTURES/head-checks-register-after"
  feature_branch_with_commit "one"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" != *"nothing to gate on"* ]]
  [[ "$output" == *"signatures intact"* ]]
  [ "$(cat "$FAKE_GH_FIXTURES/head-check-runs-call-count")" -eq 3 ]
}

@test "refuses to push when the head's checks can't be queried" {
  touch "$FAKE_GH_FIXTURES/head-checks-api-fails"
  export MERGE_ONTO_DEFAULT_CHECKS_REGISTER_TIMEOUT=0
  feature_branch_with_commit "one"

  run git ls-remote origin refs/heads/main
  before_main="${output%%$'\t'*}"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"couldn't query checks"* ]]

  run git ls-remote origin refs/heads/main
  after_main="${output%%$'\t'*}"
  [ "$before_main" = "$after_main" ]
}

@test "re-pushes the branch to update the PR before checking CI when the rebase moved HEAD" {
  feature_branch_with_commit "one"
  echo stale-sha >"$FAKE_GH_FIXTURES/pr-head-sha.txt"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"pushing feature to update PR #1 before checking CI"* ]]
}

@test "pushes the gated SHA even if the checkout switches to main during the CI wait" {
  feature_branch_with_commit "one"
  gated_sha="$(git rev-parse HEAD)"
  # The 2026-11-01 incident: switching to main mid-wait made the script
  # push main's own tip ("Everything up-to-date") and claim success.
  echo 'git switch -q main' >"$FAKE_GH_FIXTURES/checks-watch-hook"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"HEAD moved during the wait"* ]]
  [[ "$output" == *"signatures intact"* ]]

  run git ls-remote origin refs/heads/main
  [ "${output%%$'\t'*}" = "$gated_sha" ]
}

@test "reports failure when the push exits 0 but origin's default branch isn't the gated SHA" {
  feature_branch_with_commit "one"
  run git ls-remote origin refs/heads/main
  before_main="${output%%$'\t'*}"

  # A post-receive hook that rewinds main: the push itself succeeds, but
  # the remote doesn't end up at the gated SHA.
  mkdir -p "$origin/hooks"
  cat >"$origin/hooks/post-receive" <<HOOK
#!$(command -v bash)
git update-ref refs/heads/main $before_main
HOOK
  chmod +x "$origin/hooks/post-receive"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing merged"* ]]
  [[ "$output" != *"signatures intact"* ]]
}

@test "a protected branch (rejected direct push) reports the merge-commit fallback plainly" {
  feature_branch_with_commit "one"

  # Simulate branch protection blocking direct pushes to main by
  # replacing origin with a receive.denyCurrentBranch-style rejection:
  # a pre-receive hook in the bare origin that refuses pushes to main.
  mkdir -p "$origin/hooks"
  cat >"$origin/hooks/pre-receive" <<HOOK
#!$(command -v bash)
while read -r old new ref; do
  if [[ "\$ref" == "refs/heads/main" ]]; then
    echo "remote: protected branch: main requires a pull request" >&2
    exit 1
  fi
done
HOOK
  chmod +x "$origin/hooks/pre-receive"

  run bash "$script"
  [ "$status" -eq 1 ]
  # git's own stderr already contains the word "rejected" regardless of
  # what this script says, so assert on this script's own added text
  # specifically, not on git's boilerplate.
  [[ "$output" == *"likely branch protection requires merging via a pull request"* ]]
  [[ "$output" == *"gh pr merge <number> --merge"* ]]
  [[ "$output" != *"--rebase' will"* ]]
  [[ "$output" == *"Never --rebase (lands unsigned) or --squash"* ]]
}

@test "refuses to merge while a fixup! commit is ahead of main" {
  feature_branch_with_commit "one"
  git commit -q --allow-empty --fixup=HEAD

  run git ls-remote origin refs/heads/main
  before_main="${output%%$'\t'*}"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fixup"* ]]

  run git ls-remote origin refs/heads/main
  [ "${output%%$'\t'*}" = "$before_main" ]
}
