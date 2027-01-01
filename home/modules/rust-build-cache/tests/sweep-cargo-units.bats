setup() {
  root=$BATS_TEST_TMPDIR/git
  profile=$root/app/target/debug
  mkdir -p "$profile"
  tag "$root/app/target"
  touch "$profile/.cargo-build-lock"
  mounted relatime
}

# An exported function wins over the real command on PATH.
mounted() {
  mount_options=rw,$1
  findmnt() { echo "$mount_options"; }
  export mount_options
  export -f findmnt
}

tag() {
  printf '# This file is a cache directory tag created by cargo.\n' >"$1/CACHEDIR.TAG"
}

unit() {
  mkdir -p "$1/fingerprint" "$1/out"
  touch "$1/fingerprint/lib" "$1/out/lib.rlib"
}

age() {
  find "$1" -type f -exec touch -d '3 days ago' {} +
}

sweep() {
  run sweep-cargo-units --days 1 "$@"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "removes an unused unit and keeps a used one" {
  unit "$profile/build/old/aa"
  age "$profile/build/old/aa"
  unit "$profile/build/new/bb"
  sweep "$root"
  [ ! -e "$profile/build/old" ]
  [ -e "$profile/build/new/bb/out/lib.rlib" ]
}

@test "keeps an old unit that a build read recently" {
  unit "$profile/build/dep/aa"
  age "$profile/build/dep/aa"
  touch -a "$profile/build/dep/aa/fingerprint/lib"
  sweep "$root"
  [ -d "$profile/build/dep/aa" ]
}

@test "finds a profile under a target triple" {
  cross=$root/app/target/wasm32-unknown-unknown/release
  unit "$cross/build/old/aa"
  age "$cross"
  sweep "$root"
  [ ! -e "$cross/build/old" ]
}

@test "removes unused incremental data" {
  mkdir -p "$profile/build" "$profile/incremental/app-1/s-1"
  touch "$profile/incremental/app-1/s-1/dep-graph.bin"
  age "$profile/incremental"
  sweep "$root"
  [ ! -e "$profile/incremental/app-1" ]
}

@test "leaves the older layout alone" {
  mkdir -p "$profile/build/serde-aa/out"
  touch "$profile/build/serde-aa/out/gen.rs"
  age "$profile/build"
  sweep "$root"
  [ -e "$profile/build/serde-aa/out/gen.rs" ]
}

@test "leaves a folder without cargo's tag alone" {
  other=$root/site/target/debug
  unit "$other/build/old/aa"
  age "$other"
  sweep "$root"
  [ -d "$other/build/old/aa" ]
}

@test "skips a profile while a build holds its lock" {
  unit "$profile/build/old/aa"
  age "$profile/build"
  exec 9<"$profile/.cargo-build-lock"
  flock 9
  sweep "$root"
  [ -d "$profile/build/old/aa" ]
  [[ $output == *reason=build_running* ]]
}

@test "does not enter an excluded folder" {
  unit "$profile/build/old/aa"
  age "$profile/build"
  sweep --exclude "$root/app" "$root"
  [ -d "$profile/build/old/aa" ]
}

@test "a dry run removes nothing" {
  unit "$profile/build/old/aa"
  age "$profile/build"
  sweep --dry-run "$root"
  [ -d "$profile/build/old/aa" ]
  [[ $output == *removed=1* ]]
}

@test "a missing root is not an error" {
  sweep "$root/none"
}

@test "refuses to run without an age" {
  run sweep-cargo-units "$root"
  [ "$status" -eq 2 ]
}

@test "does not count a unit it could not delete" {
  unit "$profile/build/stuck/aa"
  unit "$profile/build/old/bb"
  age "$profile/build"
  chmod 555 "$profile/build/stuck/aa/out"
  sweep "$root"
  chmod 755 "$profile/build/stuck/aa/out"
  [ ! -e "$profile/build/old" ]
  [[ $output == *removed=1* ]]
  [[ $output == *event=sweep_failed* ]]
}

@test "does not enter an excluded folder inside a target" {
  unit "$profile/build/old/aa"
  age "$profile/build"
  sweep --exclude "$profile" "$root"
  [ -d "$profile/build/old/aa" ]
}

@test "does not follow a linked crate or incremental folder" {
  outside=$BATS_TEST_TMPDIR/outside
  unit "$outside/crate/aa"
  unit "$outside/incremental/app-1"
  age "$outside"
  mkdir -p "$profile/build"
  ln -s "$outside/crate" "$profile/build/linked"
  ln -s "$outside/incremental" "$profile/incremental"
  sweep "$root"
  [ -d "$outside/crate/aa" ]
  [ -d "$outside/incremental/app-1" ]
}

@test "without access times, keeps every unit of a profile in use" {
  mounted noatime
  unit "$profile/build/dep/aa"
  age "$profile/build"
  unit "$profile/build/app/bb"
  sweep "$root"
  [ -d "$profile/build/dep/aa" ]
  [[ $output == *reason=no_access_times* ]]
}

@test "without access times, still sweeps a profile nothing has written to" {
  mounted noatime
  unit "$profile/build/old/aa"
  age "$profile"
  sweep "$root"
  [ ! -e "$profile/build/old" ]
}

@test "allows for a read that relatime did not record" {
  unit "$profile/build/dep/aa"
  age "$profile/build"
  touch -a -d '30 hours ago' "$profile/build/dep/aa/fingerprint/lib"
  sweep "$root"
  [ -d "$profile/build/dep/aa" ]
}
