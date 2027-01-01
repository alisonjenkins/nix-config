# Sourced by entrypoint.sh. Some authors allow their mod in a pack only when it
# is downloaded from their own page, so those jars are not in the image. They
# are downloaded once to the volume and checked on every boot.

# download URL FILE. The time limits keep a dead network well inside the pod's
# 10 minute startup probe.
download() {
  @curl@ --cacert @cacert@ --fail --silent --show-error --location \
    --connect-timeout 10 --max-time 60 \
    --retry 4 --retry-delay 5 --retry-max-time 60 --retry-all-errors \
    --output "$2" "$1"
}

# has_sha256 SHA256 FILE
has_sha256() {
  local sum
  [ -f "$2" ] || return 1
  sum="$(sha256sum <"$2")" || return 1
  [ "${sum%% *}" = "$1" ]
}

# fetch_mods LIST CACHE MODS: LIST has one "sha256<TAB>url<TAB>filename" line
# per jar. The image links MODS/filename to CACHE/sha256/filename, so a changed
# or removed mod leaves MODS with its link, and its old jar is never loaded.
# Starting without one of these mods would delete its blocks from the world, so
# any failure stops the boot.
fetch_mods() {
  local list="$1" cache="$2" mods="$3" sha url name file
  while IFS=$'\t' read -r sha url name; do
    file="$cache/$sha/$name"
    if ! has_sha256 "$sha" "$file"; then
      if [ -e "$file" ]; then
        echo "[entrypoint] The saved copy of $name is damaged; downloading it again"
      else
        echo "[entrypoint] Downloading $name"
      fi
      if ! mkdir -p "$cache/$sha"; then
        echo "ERROR: not starting: could not create $cache/$sha for $name" >&2
        return 1
      fi
      if ! download "$url" "$file.part"; then
        echo "ERROR: not starting: could not download $name from $url" >&2
        return 1
      fi
      if ! has_sha256 "$sha" "$file.part"; then
        echo "ERROR: not starting: $url is not the expected $name (sha256 should be $sha)" >&2
        return 1
      fi
      if ! mv -f "$file.part" "$file"; then
        echo "ERROR: not starting: could not save $file" >&2
        return 1
      fi
    fi
    # A mods folder that is not the image's own would miss the links.
    if ! has_sha256 "$sha" "$mods/$name"; then
      echo "ERROR: not starting: $mods/$name is not the pack's copy; $mods must be a link to /opt/server/mods" >&2
      return 1
    fi
  done <"$list"
}
