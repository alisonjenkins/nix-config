#!/usr/bin/env bash
# Build the desktop closures with nix-fast-build.
#
# Usage: nix-fast-build-desktops.sh [dry-run|build|push]
#   dry-run  evaluate and ask the substituters what is missing (default)
#   build    also build what is missing
#   push     also push to niks3 (needs NIKS3_SERVER_URL and NIKS3_TOKEN)
#
# NFB_FORCE=true also builds, and so pushes, hosts the cache already has.

set -euo pipefail

mode="${1:-dry-run}"
case "$mode" in
  dry-run | build | push) ;;
  *)
    echo "usage: $0 [dry-run|build|push]" >&2
    exit 2
    ;;
esac

# shellcheck source=niks3-background-push.sh
source "$(dirname "${BASH_SOURCE[0]}")/niks3-background-push.sh"

# nix-fast-build defaults to one evaluator per CPU at 4 GiB each, more memory
# than the runner host has.
eval_workers="${NFB_EVAL_WORKERS:-4}"
# Each of the concurrent `nix build` clients gets its own max-jobs. 2 x 3 keeps
# the total at the 6 the runner's nix.conf allows a single client.
parallel_builds=2
max_jobs_per_build=3

args=(
  --flake "${NFB_FLAKE:-.#legacyPackages.x86_64-linux.ciBuilds.desktops}"
  --no-nom
  --eval-workers "$eval_workers"
  --eval-max-memory-size 4096
  -j "$parallel_builds"
  --option max-jobs "$max_jobs_per_build"
)

if [ "${NFB_FORCE:-false}" != true ]; then
  args+=(--skip-cached)
fi

tmp="${TMPDIR:-/tmp}"
work="$(mktemp -d "$tmp/nfb.XXXXXX")"
rooted=false
# shellcheck disable=SC2329 # invoked by the EXIT trap
cleanup() {
  rm -rf "$work"
  if [ "$rooted" = true ]; then
    niks3_gcroot_cleanup
  fi
  _niks3_remove_token_file
}
trap cleanup EXIT

if [ "$mode" = dry-run ]; then
  args+=(--dry-run)
elif [ -w "$NIKS3_GCROOT_DIR" ]; then
  # The host daemon only sees roots under /nix/var/nix/gcroots. TMPDIR holds
  # the evaluator's .drv roots, so it has to move there as well.
  rooted=true
  rm -rf "$work"
  work="$(mktemp -d "$NIKS3_GCROOT_DIR/${GITHUB_RUN_ID:-manual}-tmp.XXXXXX")"
  args+=(--out-link "$(niks3_gcroot_path nfb)")
fi

if [ "$mode" = push ]; then
  : "${NIKS3_SERVER_URL:?}"
  if ! command -v niks3 >/dev/null; then
    # nix-fast-build would fall back to an unpinned github:Mic92/niks3.
    echo "::error::niks3 is not on PATH" >&2
    exit 1
  fi
  _niks3_write_token_file
  trap cleanup EXIT
  # --push-build-closure keeps finished intermediates when a later build fails.
  args+=(--niks3-server "$NIKS3_SERVER_URL" --push-build-closure)
fi

result="${RUNNER_TEMP:-$tmp}/nix-fast-build-result.json"
args+=(--result-file "$result")

nfb="$(nix build --inputs-from . nixpkgs#nix-fast-build --no-link --print-out-paths)"

SECONDS=0
status=0
# niks3 writes presigned URLs to stderr, so everything goes through the redactor.
TMPDIR="$work" "$nfb/bin/nix-fast-build" "${args[@]}" 2>&1 | niks3_redact || status=$?
echo "nix-fast-build ($mode) exited $status after ${SECONDS}s"
if [ -s "$result" ]; then
  niks3_redact <"$result"
  echo
fi
exit "$status"
