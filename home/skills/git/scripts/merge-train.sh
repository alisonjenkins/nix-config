#!/usr/bin/env bash
# A batching merge queue ("merge train") for a user-owned GitHub repository.
#
# Picks every ready PR, merges them into one train branch, has CI test the
# train once through a train PR, then fast-forwards the default branch to the
# tested train head. No PR commit is rewritten, so commit signatures survive;
# train merge commits follow local commit.gpgsign configuration.
#
# Usage: merge-train.sh [--dry-run]
set -euo pipefail

usage() {
  echo "usage: $0 [--dry-run]" >&2
}

dry_run=false
if [[ "${1:-}" == "--dry-run" && $# -eq 1 ]]; then
  dry_run=true
elif [[ $# -ne 0 ]]; then
  usage
  exit 2
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

worktree="${QUEUE_WORKTREE:-$(git rev-parse --show-toplevel 2>/dev/null || true)}"
remote="${QUEUE_REMOTE:-origin}"
base="${QUEUE_BASE:-main}"
batch_max="${QUEUE_BATCH_MAX:-8}"
allowed_repos="${QUEUE_ALLOWED_REPOS:-}"
required_checks="${QUEUE_REQUIRED_CHECKS:-}"
train_branch="${QUEUE_TRAIN_BRANCH:-queue/train}"
poll_interval="${QUEUE_POLL_INTERVAL:-30}"
checks_register_timeout="${QUEUE_CHECKS_REGISTER_TIMEOUT:-600}"
ci_timeout="${QUEUE_CI_TIMEOUT:-10800}"
max_rebuilds="${QUEUE_MAX_REBUILDS:-3}"
max_passes="${QUEUE_MAX_PASSES:-5}"
gh_retries="${QUEUE_GH_RETRIES:-4}"
gh_retry_delay="${QUEUE_GH_RETRY_DELAY:-15}"
# "true": every PR commit must carry a signature. "false": no signature
# check. Unset: follow commit.gpgsign, as on a workstation where the same
# setting signs the train's own merge commits.
require_signed="${QUEUE_REQUIRE_SIGNED:-}"

readonly required_owner="alisonjenkins"
readonly ready_label="queue:ready"
readonly hold_label="queue:hold"
readonly conflict_label="queue:conflict"
readonly failed_label="queue:failed"

log() {
  printf '%s merge-train: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"
}

die() {
  echo "error: $*" >&2
  exit 1
}

# set -e ends the run at the first failed command and says nothing. Name
# the command and its line, so the log shows where a run died.
set -E
trap 'rc=$?; log "error: exit $rc at line $LINENO: $BASH_COMMAND" >&2' ERR

# GitHub answers 502/503/504 now and then. Under set -e one of those kills a
# train that may have waited hours on CI, so retry gh calls that fail with a
# server-side error. Any other failure (4xx, bad args) still stops the run.
gh() {
  local attempt=1 rc err_file
  err_file="$(mktemp)"
  while :; do
    rc=0
    command gh "$@" 2>"$err_file" || rc=$?
    if ((rc == 0)); then
      cat "$err_file" >&2
      rm -f "$err_file"
      return 0
    fi
    if ((attempt > gh_retries)) ||
      ! grep -Eq 'HTTP 5[0-9][0-9]|status code: 5[0-9][0-9]|Gateway Timeout|Bad Gateway|Service Unavailable' "$err_file"; then
      cat "$err_file" >&2
      rm -f "$err_file"
      return "$rc"
    fi
    log "gh $1 ${2:-}: transient GitHub error (attempt $attempt/$gh_retries); retrying in $((gh_retry_delay * attempt))s: $(head -c 200 "$err_file" | tr '\n' ' ')" >&2
    sleep $((gh_retry_delay * attempt))
    attempt=$((attempt + 1))
  done
}

# 1. Work-safety guards
# The PR gates run these helpers and read only their exit status, so a
# missing one would read as "this PR has fixups" for every PR. Stop instead.
for helper in merge-train-gate.sh check-no-fixups.sh verify-signed.sh; do
  if [[ ! -x "$script_dir/$helper" ]]; then
    die "helper script missing or not executable: $script_dir/$helper (install merge-train.sh together with its scripts directory)"
  fi
done

if [[ -z "$worktree" ]] || ! cd "$worktree" 2>/dev/null; then
  die "QUEUE_WORKTREE is not a valid directory: ${worktree:-<empty>}"
fi

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  die "not inside a git repository: $worktree"
fi

if ! git remote get-url "$remote" >/dev/null 2>&1; then
  die "no '$remote' remote configured in $worktree"
fi

# The run checks out detached trains, so it needs a checkout of its own.
if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
  die "$worktree has uncommitted changes; the merge train needs a dedicated clean checkout"
fi

if [[ ! "$max_passes" =~ ^[1-9][0-9]*$ ]]; then
  die "QUEUE_MAX_PASSES must be a positive number, got '$max_passes'"
fi

if [[ -z "$allowed_repos" ]]; then
  die "QUEUE_ALLOWED_REPOS is empty; refusing to run"
fi

case "$require_signed" in
  true | false) ;;
  "") require_signed="$(git config --type=bool --get commit.gpgsign || echo false)" ;;
  *) die "QUEUE_REQUIRE_SIGNED must be 'true', 'false' or unset, got '$require_signed'" ;;
esac

repo="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
owner="$(gh repo view --json owner --jq .owner.login)"

if [[ "$owner" != "$required_owner" ]]; then
  die "repository owner '$owner' is not '$required_owner'; refusing to run"
fi

repo_allowed=false
for allowed in $allowed_repos; do
  if [[ "$allowed" == "$repo" ]]; then
    repo_allowed=true
    break
  fi
done
if ! $repo_allowed; then
  die "repository '$repo' is not in QUEUE_ALLOWED_REPOS ($allowed_repos); refusing to run"
fi

lock_file="$(git rev-parse --git-common-dir)/merge-train.lock"
exec {lock_fd}>"$lock_file"
if ! flock --nonblock "$lock_fd"; then
  log "another run holds the lock; exiting"
  exit 0
fi

# Print "ok", "pending", "failing" or "none" for the checks on a commit.
# Only the newest run of each check counts: a run that a later push or
# retarget cancelled (workflow concurrency) is superseded by its rerun,
# and must not mark the commit failing once that rerun passes.
# GitHub reports a skipped job before the slower workflows register, so
# without QUEUE_REQUIRED_CHECKS skipped runs alone count as "none".
checks_state() {
  local sha="$1"
  if [[ -z "$required_checks" ]]; then
    # shellcheck disable=SC2016 # jq variables, not shell ones
    gh api "repos/{owner}/{repo}/commits/$sha/check-runs?per_page=100" \
      --jq '
        (.check_runs | group_by(.name) | map(max_by(.id))) as $runs
        | if all($runs[]; .conclusion == "skipped") then "none"
          elif any($runs[]; .status != "completed") then "pending"
          elif all($runs[]; .conclusion == "success" or .conclusion == "skipped" or .conclusion == "neutral") then "ok"
          else "failing" end'
  else
    local req_json
    local -a req=()
    read -ra req <<<"$required_checks"
    req_json="$(jq -n '$ARGS.positional' --args "${req[@]}")"
    # shellcheck disable=SC2016 # jq variables, not shell ones
    gh api "repos/{owner}/{repo}/commits/$sha/check-runs?per_page=100" | jq -r --argjson req "$req_json" '
      (.check_runs | group_by(.name) | map(max_by(.id))) as $runs
      | if ($runs | length) == 0 then "none"
        else
          ($runs | map(select(.name as $n | ($req | index($n) != null)))) as $rel
          | if ($rel | length) == 0 then "pending"
            elif any($req[]; . as $r | ([ $rel[] | select(.name == $r) ] | length) == 0) then "pending"
            elif any($rel[]; .status != "completed") then "pending"
            elif all($rel[]; .conclusion == "success" or .conclusion == "skipped" or .conclusion == "neutral") then "ok"
            else "failing" end
        end'
  fi
}

declare -A pr_title=()
declare -A pr_branch=()
declare -A pr_head=()

# Tell a PR why the train passes over it, once per head commit and reason.
# Only for reasons that last until someone acts on the PR; without this the
# reason is in the runner's log alone and the PR waits unseen.
notify_skip() {
  local number="$1" head="$2" reason="$3" message="$4"
  local marker="<!-- merge-train-skip $reason $head -->"
  if $dry_run; then
    return 0
  fi
  local seen
  if ! seen="$(gh pr view "$number" --json comments --jq '.comments[].body')"; then
    log "PR #$number: could not read its comments; skip notice not posted"
    return 0
  fi
  if grep -qF -- "$marker" <<<"$seen"; then
    return 0
  fi
  local body
  printf -v body '%s\nThe merge train is skipping this PR at %s: %s\n\nIt stays queued and boards once that is fixed.' \
    "$marker" "${head:0:9}" "$message"
  if ! gh pr comment "$number" --body "$body" >/dev/null; then
    log "PR #$number: could not post the skip notice"
  fi
}

eligible() {
  local number="$1"
  local branch="${pr_branch[$number]}"
  local head="${pr_head[$number]}"
  local remote_head state

  # Already on the default branch: landed by an earlier pass of this run,
  # before GitHub marked it merged (a branch kept for stacked PRs survives).
  if git merge-base --is-ancestor "$head" "refs/remotes/$remote/$base" 2>/dev/null; then
    log "PR #$number: $head is already on $base; skipping"
    return 1
  fi

  remote_head="$(git rev-parse --verify -q "refs/remotes/$remote/$branch" 2>/dev/null || true)"
  if [[ "$remote_head" != "$head" ]]; then
    log "PR #$number: $remote/$branch ($remote_head) != headRefOid ($head); skipping"
    return 1
  fi

  # Who may put a PR on the train (decision git/0005). A failed lookup
  # skips the PR this run rather than landing it unchecked.
  local verdict
  if ! verdict="$("$script_dir/merge-train-gate.sh" "$number" "$head" 2>&1)"; then
    log "$verdict; skipping"
    return 1
  fi
  log "$verdict"

  state="$(checks_state "$head")"
  if [[ "$state" != "ok" ]]; then
    log "PR #$number: checks state is '$state' on $head; skipping"
    if [[ "$state" == "failing" ]]; then
      notify_skip "$number" "$head" checks-failing \
        "its checks are failing. Fix them, or rerun them if the failure was a flake."
    fi
    return 1
  fi

  if ! "$script_dir/check-no-fixups.sh" "$remote/$base..$head" >/dev/null 2>&1; then
    log "PR #$number: contains fixup/squash/amend commits; skipping"
    notify_skip "$number" "$head" fixups \
      "it contains fixup!, squash! or amend! commits. Fold them in with \`git rebase -i --autosquash $remote/$base\` and force-push."
    return 1
  fi

  if [[ "$require_signed" == "true" ]]; then
    if ! "$script_dir/verify-signed.sh" "$remote/$base..$head" >/dev/null 2>&1; then
      log "PR #$number: contains unsigned commits; skipping"
      notify_skip "$number" "$head" unsigned \
        "it contains unsigned commits. Sign them with \`git rebase --exec 'git commit --amend --no-edit -S' $remote/$base\` and force-push."
      return 1
    fi
  fi

  return 0
}

# 2. Pick candidates: every open, ready PR that passes eligible(), in
# number order, into pending.
declare -a pending=()
pick_candidates() {
  local raw_prs candidate_rows num branch head title
  pending=()
  git fetch --quiet --prune "$remote"

  raw_prs="$(gh pr list --base "$base" --state open --label "$ready_label" --limit 100 \
    --json number,title,headRefName,headRefOid,isDraft,labels,isCrossRepository)"

  # shellcheck disable=SC2016 # jq expressions
  candidate_rows="$(jq -r \
    --arg hold "$hold_label" \
    --arg conflict "$conflict_label" \
    --arg failed "$failed_label" '
    sort_by(.number)
    | .[]
    | select(.isDraft | not)
    | select(.isCrossRepository | not)
    | [.labels[]?.name] as $names
    | select(($names | index($hold)) == null
        and ($names | index($conflict)) == null
        and ($names | index($failed)) == null)
    | [.number, .headRefName, .headRefOid, (.title | gsub("[\t\r\n]+"; " "))]
    | @tsv
  ' <<<"$raw_prs")"

  while IFS=$'\t' read -r num branch head title; do
    [[ -z "$num" ]] && continue
    pr_branch["$num"]="$branch"
    pr_head["$num"]="$head"
    pr_title["$num"]="$title"
    if eligible "$num"; then
      pending+=("$num")
    fi
  done <<<"$candidate_rows"
}

remove_from_pending() {
  local drop="$1"
  local -a next=()
  local item
  for item in "${pending[@]}"; do
    if [[ "$item" != "$drop" ]]; then
      next+=("$item")
    fi
  done
  pending=("${next[@]}")
}

train_base=""
train_head=""
declare -a built_members=()
declare -a conflicted_members=()
declare -a deferred_members=()

# True when PR head $1 merges into the fresh default branch on its own, with
# no other PR in the way. Any other answer (a conflict, or a git too old for
# merge-tree --write-tree) reads as "does not", so the caller labels the PR
# as before rather than leave a PR queued that may never merge.
merges_alone_onto_base() {
  git merge-tree --write-tree "refs/remotes/$remote/$base" "$1" >/dev/null 2>&1
}

# The files PR head $1 and the fresh default branch both changed, one per line.
conflicting_files_with_base() {
  local out
  out="$(git merge-tree --write-tree --name-only "refs/remotes/$remote/$base" "$1" 2>/dev/null || true)"
  # The first line is the result tree; the file names follow, up to a blank line.
  sed -n '2,/^$/p' <<<"$out" | sed '/^$/d'
}

# 3. Build a train
build_train() {
  local -a requested=("$@")
  built_members=()
  conflicted_members=()
  deferred_members=()
  train_base="$(git rev-parse "refs/remotes/$remote/$base")"
  git checkout --quiet --detach "refs/remotes/$remote/$base"

  local num head title files file file_list
  for num in "${requested[@]}"; do
    head="${pr_head[$num]}"
    title="${pr_title[$num]}"
    if ! git merge --quiet --no-ff --no-edit -m "Merge PR #$num: $title" "$head" 2>/dev/null; then
      git merge --abort 2>/dev/null || true
      # A PR that fits the default branch but clashes with one ahead of it in
      # this train is not conflicted: it waits for the next train, which is
      # built on a default branch that holds the PR it clashed with, or that
      # PR failed and left the queue. Only a PR that clashes with the default
      # branch itself is labelled, and only then it needs its author.
      if ((${#built_members[@]} > 0)) && merges_alone_onto_base "$head"; then
        log "PR #$num: conflicts with a PR ahead of it in this train but not with $base; leaving it queued for the next train"
        deferred_members+=("$num")
        continue
      fi
      log "PR #$num: merge conflict with $base; labelling $conflict_label"
      files="$(conflicting_files_with_base "$head")"
      file_list=""
      while IFS= read -r file; do
        [[ -z "$file" ]] && continue
        file_list+="${file_list:+, }\`$file\`"
      done <<<"$files"
      if [[ -n "$file_list" ]]; then
        file_list=" in: $file_list"
      fi
      gh pr edit "$num" --add-label "$conflict_label"
      gh pr comment "$num" --body "The merge train could not merge this PR into \`$base\` (conflict${file_list}). Merge \`$base\` into it, resolve the conflict and remove the \`$conflict_label\` label to queue it again."
      conflicted_members+=("$num")
    else
      built_members+=("$num")
    fi
  done
  train_head="$(git rev-parse HEAD)"
}

format_hash_list() {
  local out="" num
  for num in "$@"; do
    if [[ -z "$out" ]]; then
      out="#$num"
    else
      out="$out, #$num"
    fi
  done
  printf '%s' "$out"
}

format_space_hash_list() {
  local out="" num
  for num in "$@"; do
    if [[ -z "$out" ]]; then
      out="#$num"
    else
      out="$out #$num"
    fi
  done
  printf '%s' "$out"
}

format_train_body() {
  local num
  for num in "$@"; do
    printf -- '- #%s: %s\n' "$num" "${pr_title[$num]}"
  done
  printf '\nOpened by the merge train. Do not push to this branch or press "Update branch": that cancels its CI and the train rebuilds.\n'
}

# True when the default branch on the remote is no longer the commit this
# train was built on (a nightly lock update or another merge landed).
base_moved() {
  local line sha
  line="$(git ls-remote "$remote" "refs/heads/$base")"
  sha="${line%%[[:space:]]*}"
  [[ -n "$sha" && "$sha" != "$train_base" ]]
}

wait_for_train_checks() {
  local sha="$1"
  local start_sec=$SECONDS
  local reg_deadline=$((start_sec + checks_register_timeout))
  local ci_deadline=$((start_sec + ci_timeout))
  local state

  while :; do
    state="$(checks_state "$sha")"
    if [[ "$state" == "ok" ]]; then
      echo "ok"
      return 0
    fi
    # The train fell behind: a result against the old base is stale either
    # way, so stop waiting and let the caller rebuild on the new base.
    if base_moved; then
      echo "base-moved"
      return 0
    fi
    case "$state" in
      failing)
        echo "failing"
        return 0
        ;;
      none)
        if ((SECONDS >= reg_deadline)); then
          die "no checks registered on the train ($sha) within ${checks_register_timeout}s"
        fi
        ;;
      pending)
        if ((SECONDS >= ci_deadline)); then
          die "timed out waiting for checks on the train ($sha) after ${ci_timeout}s"
        fi
        ;;
    esac
    sleep "$poll_interval"
  done
}

# True when the remote train branch no longer points at the train this run
# pushed: someone pressed "Update branch" on the train PR or pushed to it.
# That push cancels the train's CI, which must not be blamed on its PRs.
train_branch_moved() {
  local line sha
  line="$(git ls-remote "$remote" "refs/heads/$train_branch")"
  sha="${line%%[[:space:]]*}"
  [[ "$sha" != "$train_head" ]]
}

# 4. Test the train once (with flaky retry)
train_pr_num=""
train_pr_url=""
declare -A joined=()

test_train() {
  local hash_list title body
  hash_list="$(format_hash_list "${built_members[@]}")"
  title="Merge train: $hash_list"
  body="$(format_train_body "${built_members[@]}")"

  git push --quiet --force "$remote" "HEAD:refs/heads/$train_branch"

  train_pr_num="$(gh pr list --head "$train_branch" --base "$base" --state open --json number --jq '.[0].number // empty')"
  if [[ -z "$train_pr_num" ]]; then
    gh pr create --base "$base" --head "$train_branch" --title "$title" --body "$body" >/dev/null
    train_pr_num="$(gh pr view "$train_branch" --json number --jq .number)"
  else
    gh pr edit "$train_pr_num" --title "$title" --body "$body"
  fi
  train_pr_url="$(gh pr view "$train_pr_num" --json url --jq .url)"

  local num
  for num in "${built_members[@]}"; do
    [[ -n "${joined[$num]:-}" ]] && continue
    joined["$num"]=1
    gh pr comment "$num" --body "In merge train #$train_pr_num with $hash_list. CI: $train_pr_url"
  done

  local result
  result="$(wait_for_train_checks "$train_head")"
  if [[ "$result" == "failing" ]] && train_branch_moved; then
    train_test_result="moved"
    return 0
  fi
  if [[ "$result" == "base-moved" ]]; then
    train_test_result="base-moved"
    return 0
  fi
  if [[ "$result" == "failing" ]]; then
    log "train #$train_pr_num failed on first attempt ($train_head); rerunning failed workflows once"
    local run_id
    while IFS= read -r run_id; do
      [[ -z "$run_id" ]] && continue
      log "rerunning failed workflow run $run_id"
      gh run rerun "$run_id" --failed
    done < <(gh run list --commit "$train_head" --json databaseId,conclusion --jq '.[] | select(.conclusion=="failure") | .databaseId')
    result="$(wait_for_train_checks "$train_head")"
    if [[ "$result" == "failing" ]] && train_branch_moved; then
      result="moved"
    fi
  fi

  train_test_result="$result"
}

# 5. Green: land
land_train() {
  local push_err=""
  if ! push_err="$(git push --quiet "$remote" "$train_head:refs/heads/$base" 2>&1)"; then
    local space_list msg
    space_list="$(format_space_hash_list "${built_members[@]}")"
    msg="direct push to $base was rejected — likely branch protection requires a pull request
  fallback, only with the user's OK (decision git/0003): gh pr merge <n> --merge for each PR in train order: $space_list
  never --rebase (lands unsigned) or --squash"
    if [[ -n "$push_err" ]]; then
      echo "$push_err" >&2
    fi
    echo "error: $msg" >&2
    gh pr comment "$train_pr_num" --body "error: $msg" || true
    exit 1
  fi

  local remote_line remote_sha
  remote_line="$(git ls-remote "$remote" "refs/heads/$base")"
  remote_sha="${remote_line%%[[:space:]]*}"
  if [[ "$remote_sha" != "$train_head" ]]; then
    die "push exited 0 but $base is not $train_head (got ${remote_sha:-<empty>})"
  fi

  local short_sha num branch child left
  short_sha="$(git rev-parse --short "$train_head")"
  for num in "${built_members[@]}"; do
    branch="${pr_branch[$num]}"
    # main already holds the PR, so a failed clean-up step must not stop the run.
    gh pr comment "$num" --body "Merged in train #$train_pr_num at \`$short_sha\`." ||
      log "PR #$num: could not post the landed comment"
    gh pr edit "$num" --remove-label "$ready_label" ||
      log "PR #$num: could not remove $ready_label"

    while IFS= read -r child; do
      [[ -z "$child" ]] && continue
      log "PR #$child: retargeting base from $branch to $base"
      gh pr edit "$child" --base "$base" ||
        log "PR #$child: could not retarget to $base"
    done < <(gh pr list --base "$branch" --state open --json number --jq '.[].number')

    left="$(gh pr list --base "$branch" --state open --json number --jq '[.[].number] | join(" ")')"
    if [[ -n "$left" ]]; then
      log "PR #$num: keeping branch $branch (still base of open PRs: $left)"
    else
      git push --quiet "$remote" --delete "$branch" ||
        log "PR #$num: could not delete $remote/$branch (already gone?)"
    fi
  done

  git push --quiet "$remote" --delete "$train_branch" ||
    log "could not delete $remote/$train_branch"

  for num in "${built_members[@]}"; do
    remove_from_pending "$num"
  done
  landed=$((landed + 1))
}

# 6. Main train loop (with red split and base-moved rebuild). After a pass
# lands anything, the queue is read again: a PR that became ready while the
# train's CI ran boards the next train now, not at the next scheduled run.
# QUEUE_MAX_PASSES bounds how long one run keeps going (1: one pass only).
pass=0
while :; do
  pass=$((pass + 1))
  pick_candidates
  if ((${#pending[@]} == 0)); then
    if ((pass == 1)); then
      log "nothing to land"
    else
      log "nothing more to land"
    fi
    exit 0
  fi

  if $dry_run; then
    local_cap="$batch_max"
    if ((${#pending[@]} < local_cap)); then
      local_cap="${#pending[@]}"
    fi
    dry_members=("${pending[@]:0:local_cap}")
    log "dry-run: first train would include PRs: ${dry_members[*]}"
    exit 0
  fi

  landed=0
  cap="$batch_max"
  while ((${#pending[@]} > 0)); do
    size="$cap"
    if ((${#pending[@]} < size)); then
      size="${#pending[@]}"
    fi
    members=("${pending[@]:0:size}")

    rebuilds=0
    while :; do
      build_train "${members[@]}"
      if ((${#conflicted_members[@]} > 0)); then
        for c_num in "${conflicted_members[@]}"; do
          remove_from_pending "$c_num"
        done
      fi
      members=("${built_members[@]}")

      if ((${#members[@]} == 0)); then
        break
      fi

      train_test_result=""
      test_train

      if [[ "$train_test_result" == "ok" ]]; then
        git fetch --quiet "$remote"
        current_base="$(git rev-parse "refs/remotes/$remote/$base")"
        if [[ "$current_base" != "$train_base" ]]; then
          rebuilds=$((rebuilds + 1))
          if ((rebuilds > max_rebuilds)); then
            die "$base moved during CI more than QUEUE_MAX_REBUILDS ($max_rebuilds) times"
          fi
          log "$base moved from $train_base to $current_base; rebuilding train (rebuild $rebuilds/$max_rebuilds)"
          continue
        fi

        # Keep a halved cap after a green half lands: the culprit is still queued.
        land_train
        break
      elif [[ "$train_test_result" == "base-moved" ]]; then
        rebuilds=$((rebuilds + 1))
        if ((rebuilds > max_rebuilds)); then
          die "$base moved during CI more than QUEUE_MAX_REBUILDS ($max_rebuilds) times; the next run starts a fresh train"
        fi
        git fetch --quiet "$remote"
        log "$base moved to $(git rev-parse --short "refs/remotes/$remote/$base") before train #$train_pr_num finished CI; its result would be stale, so no PR is blamed; rebuilding on the new $base (rebuild $rebuilds/$max_rebuilds)"
        continue
      elif [[ "$train_test_result" == "moved" ]]; then
        rebuilds=$((rebuilds + 1))
        if ((rebuilds > max_rebuilds)); then
          die "$train_branch was changed outside the train more than QUEUE_MAX_REBUILDS ($max_rebuilds) times; do not push to it or press \"Update branch\" on the train PR"
        fi
        log "$train_branch was changed outside the train while CI ran (no longer $train_head); its CI result does not count against the PRs; rebuilding (rebuild $rebuilds/$max_rebuilds)"
        git fetch --quiet "$remote"
        continue
      else
        if ((${#members[@]} == 1)); then
          bad_num="${members[0]}"
          log "PR #$bad_num: failed CI alone in train #$train_pr_num; labelling $failed_label"
          gh pr edit "$bad_num" --add-label "$failed_label"
          gh pr comment "$bad_num" --body "Failed CI alone in merge train #$train_pr_num: $train_pr_url. Fix it and remove the \`$failed_label\` label to queue it again."
          remove_from_pending "$bad_num"
          cap="$batch_max"
        else
          cap=$(( ${#members[@]} / 2 ))
          if ((cap < 1)); then
            cap=1
          fi
          log "train red; halving to $cap"
        fi
        break
      fi
    done
  done

  if ((landed == 0)); then
    exit 0
  fi
  if ((pass >= max_passes)); then
    log "landed trains in $pass passes (QUEUE_MAX_PASSES); the next run picks up anything left"
    exit 0
  fi
  log "landed; reading the queue again for PRs that became ready during CI"
done
