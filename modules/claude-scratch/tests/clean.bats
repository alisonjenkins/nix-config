setup() {
  dir="$BATS_TEST_TMPDIR/claude-tmp"
  root="$dir/claude-$(id -u)"
  mkdir -p "$root/s/one/scratchpad" "$root/project/session"
  echo data >"$root/s/one/scratchpad/file"
  export CLAUDE_SCRATCH_RUNTIME_DIR="$BATS_TEST_TMPDIR/no-login"
}

# ctime cannot be set back, so a test makes files old by keeping 0 days.
clean() {
  run claude-scratch-clean "$dir" "$1"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "keeps folders changed within the limit" {
  clean 3
  [ -f "$root/s/one/scratchpad/file" ]
  [ -d "$root/project/session" ]
}

@test "keeps a copied file whose mtime is old" {
  touch -d '2020-01-01' "$root/s/one/scratchpad/file"
  clean 3
  [ -f "$root/s/one/scratchpad/file" ]
}

@test "removes old folders, and keeps the root and s" {
  sleep 0.1
  clean 0
  [ ! -e "$root/s/one" ]
  [ ! -e "$root/project" ]
  [ -d "$root/s" ]
}

@test "removes old folders that are read-only" {
  chmod 555 "$root/s/one/scratchpad"
  sleep 0.1
  clean 0
  [ ! -e "$root/s/one" ]
}

@test "keeps an unreadable folder and still removes the others" {
  mkdir -p "$root/a-locked/inner" "$root/s/zz-later"
  chmod 000 "$root/a-locked/inner"
  sleep 0.1
  clean 0
  chmod 700 "$root/a-locked/inner"
  [ -d "$root/a-locked/inner" ]
  [ ! -e "$root/s/one" ]
  [ ! -e "$root/s/zz-later" ]
  [[ "$output" == *"kept $root/a-locked: cannot read all of it"* ]]
}

@test "does not follow a symlink out of the folder" {
  mkdir "$BATS_TEST_TMPDIR/outside"
  echo keep >"$BATS_TEST_TMPDIR/outside/file"
  ln -s "$BATS_TEST_TMPDIR/outside" "$root/s/link"
  sleep 0.1
  clean 0
  [ ! -L "$root/s/link" ]
  [ -f "$BATS_TEST_TMPDIR/outside/file" ]
}

@test "removes nothing when s is a symlink" {
  mkdir -p "$BATS_TEST_TMPDIR/outside/child"
  rm -r "$root/s"
  ln -s "$BATS_TEST_TMPDIR/outside" "$root/s"
  sleep 0.1
  clean 0
  [ -d "$BATS_TEST_TMPDIR/outside/child" ]
  [[ "$output" == *"is a symlink: nothing removed"* ]]
}

@test "removes nothing when the root is a symlink" {
  mkdir -p "$BATS_TEST_TMPDIR/outside/child"
  rm -r "$root"
  ln -s "$BATS_TEST_TMPDIR/outside" "$root"
  sleep 0.1
  clean 0
  [ -d "$BATS_TEST_TMPDIR/outside/child" ]
  [[ "$output" == *"is a symlink: nothing removed"* ]]
}

@test "removes nothing while the user is logged in" {
  mkdir "$CLAUDE_SCRATCH_RUNTIME_DIR"
  sleep 0.1
  clean 0
  [ -f "$root/s/one/scratchpad/file" ]
}

@test "succeeds before the first session has made the folder" {
  rm -r "$root"
  clean 3
}
