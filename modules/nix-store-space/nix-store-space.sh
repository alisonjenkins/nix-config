# Keep free space on the Nix store's disk, with one garbage collection for the
# whole host. Run from nix-store-space.service; default.nix adds the shebang
# and `set -euo pipefail`.
#
# Usage: nix-store-space <store-dir> <state-file> <start-gib> <target-gib> <retry-minutes>
#
# Collects when free space is below <start-gib>, until <target-gib> is free.
# When a collection could not get back above <start-gib>, the rest of the store
# is in use: collecting again straight away finds nothing and costs minutes.
# So it waits until free space has dropped another 5% or <retry-minutes> have
# passed (roots expire over time).

die() {
  echo "nix-store-space: $*" >&2
  exit 2
}

[ $# -eq 5 ] || die "expected 5 arguments, got $#: <store-dir> <state-file> <start-gib> <target-gib> <retry-minutes>"
store=$1
state=$2
start_gib=$3
target_gib=$4
retry_minutes=$5

for n in "$start_gib" "$target_gib" "$retry_minutes"; do
  [[ $n =~ ^[0-9]+$ ]] || die "not a whole number: '$n'"
done
[ "$target_gib" -gt "$start_gib" ] || die "target ($target_gib GiB) must be above start ($start_gib GiB)"

gib=$((1024 * 1024 * 1024))
start=$((start_gib * gib))
target=$((target_gib * gib))

free_bytes() {
  local out
  out="$(df --output=avail -B1 -- "$store")" || die "cannot read free space of $store"
  out="$(tail -n 1 <<<"$out" | tr -d ' ')"
  [[ $out =~ ^[0-9]+$ ]] || die "unexpected free space for $store: '$out'"
  echo "$out"
}

free="$(free_bytes)"
if [ "$free" -ge "$start" ]; then
  rm -f -- "$state"
  exit 0
fi

now="$(date +%s)"
if [ -s "$state" ]; then
  last_time=0
  last_free=0
  read -r last_time last_free <"$state" || true
  # A damaged state file only costs one extra collection.
  if [[ $last_time =~ ^[0-9]+$ && $last_free =~ ^[0-9]+$ ]]; then
    if [ "$((now - last_time))" -lt "$((retry_minutes * 60))" ] &&
      [ "$free" -ge "$((last_free * 95 / 100))" ]; then
      exit 0
    fi
  fi
fi

echo "$((free / gib)) GiB free on $store, below $start_gib GiB: collecting until $target_gib GiB is free"
nix-store --gc --max-freed "$((target - free))" >/dev/null || die "nix-store --gc failed, see the lines above"

free="$(free_bytes)"
if [ "$free" -ge "$start" ]; then
  rm -f -- "$state"
  echo "$((free / gib)) GiB free now"
  exit 0
fi

echo "$(date +%s) $free" >"$state"
# <4> is the journal's warning priority.
echo "<4>Only $((free / gib)) GiB free on $store after a collection: everything else is in use." \
  "Free some roots (nix-store --gc --print-roots) or grow the disk. Next try in $retry_minutes min, or when space drops further."
