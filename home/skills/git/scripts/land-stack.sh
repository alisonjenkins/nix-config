#!/usr/bin/env bash
# Lands a gh stack (GitHub stacked PRs) on its trunk without any
# server-side merge, so the commits keep the signatures made locally
# (decision git/0002). GitHub marks a PR merged when its head reaches its
# base branch, and every layer has a different base, so this pushes the
# top head to the trunk and then, layer by layer, each head onto the
# branch below once the PR below reads merged.
#
# Gates on fixups, signatures and every layer's checks first. Safe to
# re-run after a partial landing: merged layers are skipped.
#
# The check and merged-state waits take minutes; run it in the background.
set -euo pipefail
shopt -s inherit_errexit

usage() {
  echo "usage: $0 [--through <branch>]" >&2
  echo "  lands every unmerged layer of the current stack, bottom to top," >&2
  echo "  or only up to and including <branch>." >&2
}

through=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --through)
      if [[ $# -lt 2 || -z "$2" ]]; then
        usage
        exit 1
      fi
      through="$2"
      shift 2
      ;;
    *)
      usage
      exit 1
      ;;
  esac
done

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "error: not inside a git repository" >&2
  exit 1
fi

if ! git remote get-url origin >/dev/null 2>&1; then
  echo "error: no 'origin' remote configured" >&2
  exit 1
fi

if ! gh stack --help >/dev/null 2>&1; then
  echo "error: 'gh stack' is not available — install the gh-stack extension (0.3.0 or later)" >&2
  exit 1
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Polling knobs. GitHub registers checks and recomputes merged state
# asynchronously after a push; these bound how long to wait for each.
checks_register_timeout="${LAND_STACK_CHECKS_REGISTER_TIMEOUT:-120}"
merged_timeout="${LAND_STACK_MERGED_TIMEOUT:-300}"
poll_interval="${LAND_STACK_POLL_INTERVAL:-5}"

read_stack() {
  local rc=0
  stack_json="$(gh stack view --json 2>/dev/null)" || rc=$?
  case "$rc" in
    0) ;;
    2)
      echo "error: the current branch is not in a stack — check out one of its layers first" >&2
      exit 1
      ;;
    9)
      echo "error: stacked PRs are unavailable for this repository" >&2
      exit 1
      ;;
    *)
      echo "error: 'gh stack view --json' failed (exit $rc)" >&2
      exit 1
      ;;
  esac
}

read_stack
trunk="$(jq -r '.trunk' <<<"$stack_json")"
mapfile -t names < <(jq -r '.branches[].name' <<<"$stack_json")
if [[ -z "$trunk" || "$trunk" == "null" || ${#names[@]} -eq 0 ]]; then
  echo "error: 'gh stack view --json' returned no trunk or no branches" >&2
  exit 1
fi

last=$((${#names[@]} - 1))
if [[ -n "$through" ]]; then
  last=-1
  for i in "${!names[@]}"; do
    if [[ "${names[$i]}" == "$through" ]]; then
      last=$i
    fi
  done
  if ((last < 0)); then
    echo "error: '$through' is not a layer of this stack (layers: ${names[*]})" >&2
    exit 1
  fi
fi

# First layer still open; everything below it already landed.
first=-1
for ((i = 0; i <= last; i++)); do
  if [[ "$(jq -r ".branches[$i].isMerged" <<<"$stack_json")" != "true" ]]; then
    first=$i
    break
  fi
done
if ((first < 0)); then
  echo "== nothing to land: every layer up to ${names[$last]} is already merged"
  exit 0
fi

for ((i = first; i <= last; i++)); do
  if [[ "$(jq -r ".branches[$i].pr.number // empty" <<<"$stack_json")" == "" ]]; then
    echo "error: layer ${names[$i]} has no PR — run 'gh stack submit --auto' first" >&2
    exit 1
  fi
done

if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
  echo "error: uncommitted changes to tracked files — commit or stash them first" >&2
  exit 1
fi

top="${names[$last]}"
git fetch --quiet origin

needs_rebase=0
if git merge-base --is-ancestor "refs/heads/$top" "refs/remotes/origin/$trunk"; then
  # A partial landing already put the whole stack on the trunk; rebasing
  # now would rewrite the heads the open PRs still point at.
  needs_rebase=0
elif [[ "$(jq -r "[.branches[$first:$((last + 1))][].needsRebase] | any" <<<"$stack_json")" == "true" ]]; then
  needs_rebase=1
elif ! git merge-base --is-ancestor "refs/remotes/origin/$trunk" "refs/heads/$top"; then
  needs_rebase=1
fi

if ((needs_rebase)); then
  echo "== rebasing the stack onto origin/$trunk (locally, so commits stay signed) =="
  rc=0
  gh stack rebase --remote origin || rc=$?
  if ((rc == 3)); then
    echo "error: rebase conflict — resolve it, 'git add' the files, then 'gh stack rebase --continue'; re-run this afterwards" >&2
    exit 1
  elif ((rc != 0)); then
    echo "error: 'gh stack rebase' failed (exit $rc)" >&2
    exit 1
  fi
  if ! gh stack push --remote origin; then
    echo "error: 'gh stack push' failed after the rebase" >&2
    exit 1
  fi
  git fetch --quiet origin
  read_stack
fi

range="refs/remotes/origin/$trunk..refs/heads/$top"
if ! "$script_dir/check-no-fixups.sh" "$range"; then
  echo "error: refusing to land — fold the fixup commit(s) into their targets first (see above)" >&2
  exit 1
fi
if [[ "$(git config --get commit.gpgsign || echo false)" == "true" ]]; then
  if ! "$script_dir/verify-signed.sh" "$range"; then
    echo "error: refusing to land — commit(s) in the stack are unsigned (see above)" >&2
    exit 1
  fi
fi

declare -a heads prs
for ((i = first; i <= last; i++)); do
  heads[i]="$(git rev-parse "refs/heads/${names[$i]}")"
  prs[i]="$(jq -r ".branches[$i].pr.number" <<<"$stack_json")"
  remote_head="$(git rev-parse -q --verify "refs/remotes/origin/${names[$i]}" || true)"
  if [[ "$remote_head" != "${heads[$i]}" ]]; then
    echo "error: local ${names[$i]} (${heads[$i]}) differs from origin (${remote_head:-missing}) — run 'gh stack push' first" >&2
    exit 1
  fi
done

count_checks() {
  local check_runs statuses
  check_runs="$(gh api "repos/{owner}/{repo}/commits/$1/check-runs" --jq .total_count)" || return 1
  statuses="$(gh api "repos/{owner}/{repo}/commits/$1/status" --jq .total_count)" || return 1
  echo $((check_runs + statuses))
}

# Unlike merge-onto-default.sh, a layer with no checks is an error: an
# unchecked upper layer would otherwise land unreviewed by CI.
for ((i = first; i <= last; i++)); do
  echo "== waiting up to ${checks_register_timeout}s for checks on ${names[$i]} (PR #${prs[$i]}) =="
  deadline=$((SECONDS + checks_register_timeout))
  n=""
  while :; do
    if n="$(count_checks "${heads[$i]}")" && ((n > 0)); then
      break
    fi
    if ((SECONDS >= deadline)); then
      break
    fi
    sleep "$poll_interval"
  done
  if [[ -z "$n" ]]; then
    echo "error: couldn't query checks on ${names[$i]} (see gh errors above)" >&2
    exit 1
  fi
  if ((n == 0)) && [[ "${LAND_STACK_ALLOW_NO_CHECKS:-0}" != "1" ]]; then
    echo "error: no checks registered on ${names[$i]} after ${checks_register_timeout}s" >&2
    echo "  set LAND_STACK_ALLOW_NO_CHECKS=1 only if this repository has no CI" >&2
    exit 1
  fi
  if ((n > 0)) && ! gh pr checks "${prs[$i]}" --watch; then
    echo "error: refusing to land — PR #${prs[$i]}'s checks did not all pass (see above)" >&2
    exit 1
  fi
done

pr_state() {
  gh pr view "$1" --json state,baseRefName --jq '[.state,.baseRefName]|@tsv' 2>/dev/null
}

wait_merged() {
  local pr="$1" deadline=$((SECONDS + merged_timeout)) state base
  while :; do
    if IFS=$'\t' read -r state base < <(pr_state "$pr") && [[ "$state" == "MERGED" ]]; then
      return 0
    fi
    if ((SECONDS >= deadline)); then
      echo "error: PR #$pr did not read merged within ${merged_timeout}s (state: ${state:-unknown})" >&2
      return 1
    fi
    sleep "$poll_interval"
  done
}

push_ref() {
  local sha="$1" branch="$2" output
  if ! output="$(git push origin "$sha:refs/heads/$branch" 2>&1)"; then
    echo "$output" >&2
    return 1
  fi
  git fetch --quiet origin "+refs/heads/$branch:refs/remotes/origin/$branch"
  if [[ "$(git rev-parse "refs/remotes/origin/$branch")" != "$sha" ]]; then
    echo "error: push exited 0 but origin/$branch is not $sha" >&2
    return 1
  fi
}

if git merge-base --is-ancestor "${heads[$last]}" "refs/remotes/origin/$trunk"; then
  echo "== origin/$trunk already contains $top; continuing a partial landing =="
else
  echo "== pushing $top (${heads[$last]}) onto origin/$trunk (fast-forward) =="
  if ! push_ref "${heads[$last]}" "$trunk"; then
    echo "error: direct push to $trunk was rejected — likely branch protection requires merging via a pull request" >&2
    echo "  fallback, only with the user's OK (decision git/0003):" >&2
    echo "    gh stack merge ${prs[$last]} --yes --merge    (keeps the commits signed; adds a merge commit)" >&2
    echo "  never --rebase (lands unsigned) or --squash" >&2
    exit 1
  fi
fi

for ((i = first; i <= last; i++)); do
  if ! IFS=$'\t' read -r state base < <(pr_state "${prs[$i]}"); then
    echo "error: couldn't read PR #${prs[$i]}'s state" >&2
    exit 1
  fi
  if [[ "$state" == "MERGED" ]]; then
    echo "== PR #${prs[$i]} (${names[$i]}) is merged"
    continue
  fi
  if [[ "$base" != "$trunk" ]]; then
    if ((i == 0)) || [[ "$base" != "${names[$((i - 1))]}" ]]; then
      echo "error: PR #${prs[$i]} targets $base, not the layer below it" >&2
      exit 1
    fi
    # The layer below already reads merged (previous iteration, or it
    # was merged before this run). Pushing its branch any earlier would
    # move that PR's head, and GitHub then leaves it open.
    if ! git merge-base --is-ancestor "${heads[$i]}" "refs/remotes/origin/$base" 2>/dev/null; then
      echo "== pushing ${names[$i]} (${heads[$i]}) onto $base =="
      if ! push_ref "${heads[$i]}" "$base"; then
        echo "error: push of ${names[$i]} onto $base was rejected; origin/$trunk already holds the whole stack" >&2
        echo "  re-run this script once the cause is fixed: it skips merged layers" >&2
        exit 1
      fi
    fi
  fi
  wait_merged "${prs[$i]}"
  echo "== PR #${prs[$i]} (${names[$i]}) is merged"
done

echo "== done: ${names[$first]}..$top landed on $trunk, signatures intact"
echo "  clean up local branches with: gh stack sync --prune"
