# Env from the nix check (flake-modules/minecraft-pack-files-tests.nix):
#   ENTRYPOINT      entrypoint.sh source
#   SERVER          built magic-vr-pack-server tree, whose fetched-mods.sh has
#                   the real curl path filled in

setup() {
  work="$(mktemp -d)"
  site="$work/site"
  cache="$work/volume/fetched-mods"
  mods="$work/mods"
  list="$work/list"
  mkdir -p "$site" "$work/volume" "$mods"
  : >"$list"
  # shellcheck disable=SC1091
  source "$SERVER/fetched-mods.sh"
  publish a.jar one
}

teardown() {
  rm -rf "$work"
}

# publish NAME CONTENT: offer a jar for download and add it to the image's list
# and mods folder, the way default.nix does.
publish() {
  local sha
  printf '%s' "$2" >"$site/$1"
  sha="$(sha256sum <"$site/$1")"
  sha="${sha%% *}"
  printf '%s\t%s\t%s\n' "$sha" "file://$site/$1" "$1" >>"$list"
  ln -sfn "$cache/$sha/$1" "$mods/$1"
}

fetch() {
  fetch_mods "$list" "$cache" "$mods"
}

# No retries, so the failure tests do not wait for curl's.
offline() {
  download() { return 7; }
}

@test "first boot downloads every jar into the mods folder" {
  publish b.jar two
  fetch
  [ "$(cat "$mods/a.jar")" = one ]
  [ "$(cat "$mods/b.jar")" = two ]
}

@test "second boot needs no network" {
  fetch
  offline
  run fetch
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "first boot without network stops with one error" {
  offline
  run fetch
  [ "$status" -ne 0 ]
  [ "$(grep -c ERROR <<<"$output")" -eq 1 ]
  [[ "$output" == *"could not download a.jar"* ]]
}

@test "a download with the wrong hash is never used" {
  printf tampered >"$site/a.jar"
  run fetch
  [ "$status" -ne 0 ]
  [ "$(grep -c ERROR <<<"$output")" -eq 1 ]
  [[ "$output" == *"is not the expected a.jar"* ]]
  [ ! -e "$mods/a.jar" ]
}

@test "a damaged saved jar is downloaded again" {
  fetch
  printf broken >"$mods/a.jar"
  fetch
  [ "$(cat "$mods/a.jar")" = one ]
}

@test "a damaged saved jar stops an offline boot" {
  fetch
  printf broken >"$mods/a.jar"
  offline
  run fetch
  [ "$status" -ne 0 ]
  [ "$(grep -c ERROR <<<"$output")" -eq 1 ]
}

@test "a mods folder without the links stops the boot" {
  rm "$mods/a.jar"
  run fetch
  [ "$status" -ne 0 ]
  [[ "$output" == *"must be a link to /opt/server/mods"* ]]
}

@test "a failure stops a script run like the entrypoint" {
  run bash -c "set -euo pipefail; source '$SERVER/fetched-mods.sh'
    download() { return 7; }
    fetch_mods '$list' '$cache' '$mods'; echo started"
  [ "$status" -ne 0 ]
  [[ "$output" != *started* ]]
}

@test "entrypoint fetches after linking mods and before starting java" {
  link_line="$(grep -n '^for d in mods ' "$ENTRYPOINT" | cut -d: -f1)"
  line="$(grep -n '^fetch_mods /opt/server/fetched-mods.tsv ' "$ENTRYPOINT" | cut -d: -f1)"
  run_line="$(grep -n '^exec java' "$ENTRYPOINT" | cut -d: -f1)"
  [ "$link_line" -lt "$line" ]
  [ "$line" -lt "$run_line" ]
}

@test "built server links each listed jar and ships none of them" {
  [ -s "$SERVER/fetched-mods.tsv" ]
  while IFS=$'\t' read -r sha url name; do
    [[ "$url" == https://mediafilez.forgecdn.net/* ]]
    [ "$(readlink "$SERVER/mods/$name")" = "/data/fetched-mods/$sha/$name" ]
  done <"$SERVER/fetched-mods.tsv"
  # Every other jar is real, and none has a listed hash.
  cut -f1 "$SERVER/fetched-mods.tsv" >"$work/hashes"
  find -L "$SERVER/mods" -type f -exec sha256sum {} + | cut -d' ' -f1 >"$work/shipped"
  [ -s "$work/shipped" ]
  run grep -Fxf "$work/hashes" "$work/shipped"
  [ "$status" -eq 1 ]
  [ "$(find -L "$SERVER/mods" -type l | wc -l)" -eq "$(wc -l <"$work/hashes")" ]
}
