#!/usr/bin/env bats
# Runs the real worktree-tidy against throwaway repositories. It dates a
# worktree's last use by the mtime of its HEAD reflog, so the tests set that.

setup() {
  T="$BATS_TEST_TMPDIR"
  SCRIPT="${TIDY_SCRIPT:-$BATS_TEST_DIRNAME/../tidy-worktrees.sh}"
  export HOME="$T/home" XDG_STATE_HOME="$T/state" GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$HOME" "$T/root"
  git config --global user.name t
  git config --global user.email t@example.invalid
  git config --global init.defaultBranch main
}

# last_used WORKTREE AGE
last_used() {
  touch -d "$2" "$(git -C "$1" rev-parse --absolute-git-dir)/logs/HEAD"
}

# make_repo NAME: a clone with worktree NAME-landed, whose branch is on the
# remote's main but not yet in the clone's own origin/main.
make_repo() {
  local repo="$T/root/$1"
  git init -q --bare "$T/$1.git"
  git clone -q "$T/$1.git" "$repo" 2>/dev/null
  (
    cd "$repo"
    echo a >a && git add a && git commit -qm base && git push -q origin main
    git remote set-head origin main
    git worktree add -q -b landed "$T/$1-landed"
    cd "$T/$1-landed"
    echo b >b && git add b && git commit -qm work
    git push -q "$T/$1.git" landed:main
  )
  last_used "$T/$1-landed" "-30 days"
}

@test "fetches, then removes a landed worktree and its branch" {
  make_repo one
  run bash "$SCRIPT" "$T/root"
  echo "$output"
  [ "$status" -eq 0 ]
  [ ! -e "$T/one-landed" ]
  ! git -C "$T/root/one" show-ref --verify --quiet refs/heads/landed
}

@test "--list neither fetches nor removes" {
  make_repo one
  before="$(git -C "$T/root/one" rev-parse origin/main)"
  run bash "$SCRIPT" --list "$T/root"
  echo "$output"
  [ "$status" -eq 0 ]
  [ -d "$T/one-landed" ]
  [ "$(git -C "$T/root/one" rev-parse origin/main)" = "$before" ]
}

@test "keeps landed worktrees that are dirty or locked" {
  make_repo dirty
  make_repo locked
  echo unsaved >"$T/dirty-landed/new"
  git -C "$T/root/locked" worktree lock "$T/locked-landed"
  run bash "$SCRIPT" "$T/root"
  echo "$output"
  [ "$status" -eq 0 ]
  [ -f "$T/dirty-landed/new" ]
  [ -d "$T/locked-landed" ]
}

@test "keeps unlanded work" {
  make_repo one
  git -C "$T/root/one" worktree add -q -b unlanded "$T/one-unlanded"
  (cd "$T/one-unlanded" && echo c >c && git add c && git commit -qm unlanded)
  last_used "$T/one-unlanded" "-30 days"
  run bash "$SCRIPT" "$T/root"
  echo "$output"
  [ "$status" -eq 0 ]
  [ -d "$T/one-unlanded" ]
}

@test "keeps a landed worktree whose HEAD moved within the idle hours" {
  make_repo one
  last_used "$T/one-landed" "-24 hours"
  run bash "$SCRIPT" --idle-hours 48 "$T/root"
  echo "$output"
  [ "$status" -eq 0 ]
  [ -d "$T/one-landed" ]
  run bash "$SCRIPT" --idle-hours 12 "$T/root"
  echo "$output"
  [ ! -e "$T/one-landed" ]
}

@test "one failed fetch is reported and does not stop the others" {
  make_repo a-bad
  make_repo b-good
  git -C "$T/root/a-bad" remote set-url origin "$T/gone.git"
  run bash "$SCRIPT" "$T/root"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"event=fetch status=failed repo=$T/root/a-bad"* ]]
  [ -d "$T/a-bad-landed" ]
  [ ! -e "$T/b-good-landed" ]
}

@test "keeps work that is on the old default branch but not the new one" {
  make_repo one
  git -C "$T/one.git" branch trunk main~1
  git -C "$T/one.git" symbolic-ref HEAD refs/heads/trunk
  run bash "$SCRIPT" "$T/root"
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(git -C "$T/root/one" symbolic-ref --short refs/remotes/origin/HEAD)" = origin/trunk ]
  [ -d "$T/one-landed" ]
}

@test "an unknown default branch is reported and nothing is removed" {
  make_repo one
  git -C "$T/one.git" symbolic-ref HEAD refs/heads/nowhere
  run bash "$SCRIPT" "$T/root"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"event=default-branch status=failed repo=$T/root/one"* ]]
  [ -d "$T/one-landed" ]
}

@test "a root that is a symlink is followed" {
  make_repo one
  ln -s "$T/root" "$T/link"
  run bash "$SCRIPT" "$T/link"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"repos=1"* ]]
  [ ! -e "$T/one-landed" ]
}

@test "a repository without origin is skipped, not failed" {
  make_repo one
  git -C "$T/root/one" remote remove origin
  run bash "$SCRIPT" "$T/root"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"status=skipped reason=no-origin"* ]]
  [ -d "$T/one-landed" ]
}

@test "an excluded folder is not entered" {
  make_repo one
  run bash "$SCRIPT" --exclude '*/root/one' "$T/root"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"repos=0"* ]]
  [ -d "$T/one-landed" ]
}

@test "a missing root fails but the other roots are still tidied" {
  make_repo one
  run bash "$SCRIPT" "$T/nowhere" "$T/root"
  echo "$output"
  [ "$status" -eq 1 ]
  [ ! -e "$T/one-landed" ]
}

@test "no root is a usage error" {
  run bash "$SCRIPT" --list
  [ "$status" -eq 2 ]
}

@test "keeps a landed worktree matched by a keep glob in the global git config" {
  make_repo one
  make_repo two
  git config --global --add worktree-tidy.keep other
  git config --global --add worktree-tidy.keep one-landed
  run bash "$SCRIPT" "$T/root"
  echo "$output"
  [ "$status" -eq 0 ]
  [ -d "$T/one-landed" ]
  git -C "$T/root/one" show-ref --verify --quiet refs/heads/landed
  [ ! -e "$T/two-landed" ]
}
