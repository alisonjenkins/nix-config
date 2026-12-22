#!/usr/bin/env bash
# Runs merge-train.bats, the bash train's end-to-end cases, against the Rust
# binary: a copy of the scripts directory holds a wrapper around the binary
# where merge-train.sh would be.
#
# Usage: parity.sh <merge-train binary> <git skill scripts dir> [bats args...]
set -euo pipefail

if (($# < 2)); then
  echo "usage: $0 <merge-train binary> <git skill scripts dir> [bats args...]" >&2
  exit 2
fi
bin="$(realpath "$1")"
scripts="$(realpath "$2")"
shift 2

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp -r --no-preserve=ownership "$scripts" "$work/scripts"
chmod -R u+w "$work/scripts"

# shellcheck disable=SC2016 # expanded by the wrapper
printf '#!%s\nQUEUE_SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)" exec %q "$@"\n' \
  "$(command -v bash)" "$bin" >"$work/scripts/merge-train.sh"
chmod +x "$work/scripts/merge-train.sh"

# Case 54 is about bash's ERR trap.
bats --negative-filter '^54\. ' "$@" "$work/scripts/tests/merge-train.bats"
