usage="usage: sweep-cargo-units [--dry-run] --days N [--exclude GLOB]... ROOT..."

fail() {
  printf '%s\n%s\n' "$1" "$usage" >&2
  exit 2
}

dry_run=false
days=
prune=(-name .git)
excludes=()
roots=()
while (($#)); do
  case $1 in
    --dry-run) dry_run=true ;;
    --days) days=${2-}; shift ;;
    --exclude) prune+=(-o -path "${2-}"); excludes+=("${2-}"); shift ;;
    -*) fail "unknown option: $1" ;;
    *) roots+=("$1") ;;
  esac
  shift || fail "missing value"
done
[[ $days =~ ^[1-9][0-9]*$ ]] || fail "--days needs a whole number above 0"
((${#roots[@]})) || fail "no folder given"

# relatime records a read at most once a day, so the last one can be a day newer.
used_recently() {
  [[ -n $(find "$1" -type f \( -atime "-$((days + 1))" -o -mtime "-$days" \) -print -quit) ]]
}

# Without access times, a unit that builds still read looks unused.
lacks_access_times() {
  local options
  options=$(findmnt --noheadings --output OPTIONS --target "$1") || return 0
  [[ ,$options, == *,noatime,* ]]
}

excluded() {
  local path=$1 glob
  while [[ $path == */* ]]; do
    for glob in "${excludes[@]}"; do
      # shellcheck disable=SC2053
      [[ $path != $glob ]] || return 0
    done
    path=${path%/*}
  done
  return 1
}

# Cargo holds these with flock while it builds.
lock_profile() {
  local file fd
  for file in "$1"/.cargo-lock "$1"/.cargo-build-lock; do
    [[ -f $file ]] || continue
    exec {fd}<"$file"
    lock_fds+=("$fd")
    flock --nonblock "$fd" || return 1
  done
}

unlock_profile() {
  local fd
  for fd in "${lock_fds[@]}"; do
    exec {fd}<&-
  done
  lock_fds=()
}

sweep_profile() {
  local profile=$1 entry removed=0
  local stale=()
  if lacks_access_times "$profile" && used_recently "$profile"; then
    printf 'event=skip_profile reason=no_access_times path=%q\n' "$profile" >&2
    return 0
  fi
  for entry in "$profile"/build/*/*/ "$profile"/incremental/*/; do
    entry=${entry%/}
    [[ ! -L $entry && ! -L ${entry%/*} ]] || continue
    ! excluded "$entry" || continue
    # Cargo before the new layout has no fingerprint here; cargo-sweep does those.
    [[ $entry == "$profile"/incremental/* || -d $entry/fingerprint ]] || continue
    used_recently "$entry" || stale+=("$entry")
  done
  ((${#stale[@]})) || return 0

  for entry in "${stale[@]}"; do
    if ! $dry_run; then
      if ! rm -rf -- "$entry"; then
        printf 'event=sweep_failed path=%q\n' "$entry" >&2
        continue
      fi
      if [[ $entry == "$profile"/build/* ]]; then
        rmdir --ignore-fail-on-non-empty -- "${entry%/*}"
      fi
    fi
    removed=$((removed + 1))
  done
  printf 'event=sweep_units dry_run=%s removed=%d path=%q\n' "$dry_run" "$removed" "$profile" >&2
}

shopt -s nullglob
lock_fds=()
for root in "${roots[@]}"; do
  [[ -d $root ]] || continue
  while IFS= read -r -d '' tag; do
    grep -q 'created by cargo' "$tag" || continue
    while IFS= read -r -d '' build; do
      profile=${build%/build}
      if lock_profile "$profile"; then
        sweep_profile "$profile"
      else
        printf 'event=skip_profile reason=build_running path=%q\n' "$profile" >&2
      fi
      unlock_profile
    done < <(find "${tag%/*}" -mindepth 2 -maxdepth 3 -type d -name build -print0 -prune)
  done < <(find "$root" \( "${prune[@]}" \) -prune -o -type f -name CACHEDIR.TAG -print0)
done
