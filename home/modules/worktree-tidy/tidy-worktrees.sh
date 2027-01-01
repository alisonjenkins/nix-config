#!/usr/bin/env bash
# Usage: tidy-worktrees [--list] [--idle-hours N] [--exclude GLOB]... ROOT...
#
# Finds every repository under each ROOT that has linked worktrees, fetches
# it, and runs `worktree-tidy --clean` on it. With --list nothing is fetched
# or removed. One repository's failure never stops the others; the exit
# status is 1 when any failed.
set -euo pipefail

fetch_timeout="${TIDY_FETCH_TIMEOUT:-300}"
idle_hours=48
mode=clean
prune=()
roots=()

log() { printf 'ts=%s %s\n' "$(date -u +%FT%TZ)" "$*" >&2; }
usage() {
  printf 'usage: tidy-worktrees [--list] [--idle-hours N] [--exclude GLOB]... ROOT...\n' >&2
  exit 2
}

while (($#)); do
  case "$1" in
    --list) mode=list; shift ;;
    --idle-hours) (($# >= 2)) || usage; idle_hours="$2"; shift 2 ;;
    --exclude) (($# >= 2)) || usage; prune+=(-path "$2" -prune -o); shift 2 ;;
    -*) usage ;;
    *) roots+=("$1"); shift ;;
  esac
done
((${#roots[@]})) || usage

failed=0
repos=()
for root in "${roots[@]}"; do
  if [[ ! -d "$root" ]]; then
    log "event=find status=failed reason=no-such-directory root=$(printf %q "$root")"
    failed=1
    continue
  fi
  # find exits non-zero on any unreadable folder, which is common in build
  # trees and does not make the rest of its answer wrong. -H follows a ROOT
  # that is itself a symlink, and no others.
  while IFS= read -r -d '' dir; do
    repos+=("${dir%/.git/worktrees}")
  done < <(find -H "$root" "${prune[@]}" -path '*/.git/worktrees' -type d -prune ! -empty -print0 2>/dev/null || true)
done
log "event=find status=ok repos=${#repos[@]}"

# Nobody is there to answer a prompt.
export GIT_TERMINAL_PROMPT=0 SSH_ASKPASS_REQUIRE=never

for repo in "${repos[@]}"; do
  name="$(printf %q "$repo")"
  if ! git -C "$repo" remote get-url origin >/dev/null 2>&1; then
    log "event=tidy status=skipped reason=no-origin repo=$name"
    continue
  fi

  args=(--idle-hours "$idle_hours")
  if [[ "$mode" == clean ]]; then
    # An old origin/main hides what has landed since.
    if ! timeout "$fetch_timeout" git -C "$repo" fetch --quiet origin </dev/null; then
      log "event=fetch status=failed repo=$name"
      failed=1
      continue
    fi
    # A plain fetch keeps the old origin/HEAD when the remote's default branch
    # changes, and work only on the old default would then look landed.
    if ! timeout "$fetch_timeout" git -C "$repo" remote set-head origin --auto </dev/null >/dev/null; then
      log "event=default-branch status=failed repo=$name"
      failed=1
      continue
    fi
    args+=(--clean)
  fi

  if worktree-tidy "${args[@]}" "$repo" </dev/null; then
    log "event=tidy status=ok mode=$mode repo=$name"
  else
    log "event=tidy status=failed mode=$mode repo=$name"
    failed=1
  fi
done

exit "$failed"
