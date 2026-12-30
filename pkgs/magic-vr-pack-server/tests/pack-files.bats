# Env from the nix check (flake-modules/minecraft-pack-files-tests.nix):
#   PACK_FILES_LIB  pack-files.sh source (sourced here)
#   ENTRYPOINT      entrypoint.sh source
#   SERVER          built magic-vr-pack-server tree

setup() {
  work="$(mktemp -d)"
  src="$work/src"
  dest="$work/volume/kubejs"
  list="$work/list"
  # shellcheck disable=SC1090
  source "$PACK_FILES_LIB"
  ship data/a/one.json 1
  ship data/b/two.json 2
}

teardown() {
  chmod -R u+w "$work"
  rm -rf "$work"
}

# ship PATH CONTENT: add a file to the image tree, read-only like the Nix store.
ship() {
  mkdir -p "$src/$(dirname "$1")"
  rm -f "$src/$1"
  printf '%s' "$2" >"$src/$1"
  chmod 444 "$src/$1"
  grep -qxF "$1" "$list" 2>/dev/null || printf '%s\n' "$1" >>"$list"
}

sync() {
  sync_pack_files "$src" "$dest" "$list"
}

@test "fresh volume gets every pack file" {
  sync
  [ "$(cat "$dest/data/a/one.json")" = 1 ]
  [ "$(cat "$dest/data/b/two.json")" = 2 ]
}

@test "second boot succeeds and picks up a changed file" {
  sync
  ship data/a/one.json changed
  sync
  [ "$(cat "$dest/data/a/one.json")" = changed ]
}

@test "other files in the folder survive, even next to a pack file" {
  mkdir -p "$dest/server_scripts" "$dest/data/a"
  echo mine >"$dest/server_scripts/main.js"
  echo mine >"$dest/data/a/own.json"
  sync
  sync
  [ "$(cat "$dest/server_scripts/main.js")" = mine ]
  [ "$(cat "$dest/data/a/own.json")" = mine ]
}

@test "a file the pack no longer ships is removed, and nothing else" {
  mkdir -p "$dest/data/b"
  echo mine >"$dest/data/b/own.json"
  sync
  grep -vxF data/b/two.json "$list" >"$list.new"
  mv "$list.new" "$list"
  sync
  [ ! -e "$dest/data/b/two.json" ]
  [ -e "$dest/data/b/own.json" ]
  [ -e "$dest/data/a/one.json" ]
}

@test "a tampered list cannot delete outside the folder" {
  sync
  echo keep >"$work/volume/world.dat"
  echo '../world.dat' >>"$dest/.pack-files"
  sync
  [ -e "$work/volume/world.dat" ]
}

@test "entrypoint syncs kubejs before starting java" {
  line="$(grep -n '^sync_pack_files /opt/server/kubejs kubejs ' "$ENTRYPOINT" | cut -d: -f1)"
  run_line="$(grep -n '^exec java' "$ENTRYPOINT" | cut -d: -f1)"
  [ -n "$line" ]
  [ "$line" -lt "$run_line" ]
}

@test "built server syncs its real files" {
  sync_pack_files "$SERVER/kubejs" "$dest" "$SERVER/kubejs-files.txt"
  [ -s "$dest/data/hexerei/loot_table/blocks/willow_vines.json" ]
  (cd "$SERVER/kubejs" && find . -type f | sort) >"$work/want"
  (cd "$dest" && find . -type f ! -name .pack-files | sort) >"$work/got"
  diff "$work/want" "$work/got"
}
