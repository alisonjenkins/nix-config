#!/usr/bin/env bash
# Builds a nix-config pull request for this machine and activates it, before
# the PR has merged. A broken host can run a fix as soon as it builds,
# without waiting for the merge train (docs/try-pr.md).
#
# Nothing on GitHub changes except an optional commit status. Main's gates
# (merge train, CVE scan) are untouched: this only decides what one machine
# runs, the same as switching from a local branch.
#
# Before building, the PR must be one the owner vouches for:
#   - every commit is GitHub-verified and committed by the owner (or a
#     GitHub web-flow commit authored by the owner, such as "Update branch");
#   - or the owner's latest review approves exactly the current head.
# The commit that is built is the head GitHub reported, checked after the
# fetch, so a push between the check and the build cannot slip in.
#
# By default the PR is merged onto the current main in a throwaway worktree,
# as the merge train would, so the machine does not lose changes that landed
# on main since the PR branched. --as-is builds the PR head alone.
#
# Usage: try-pr.sh [options] <pr-number>
#   --test        activate now, no boot entry; a reboot reverts (default)
#   --switch      activate now and make it the boot default
#   --boot        make it the boot default, activate on next boot
#   --build       build only, activate nothing (any --host)
#   --host NAME   nixosConfigurations entry (default: this machine's hostname)
#   --as-is       build the PR head without merging main into it
#   --cores N     cores per build job (default: a quarter of the CPUs)
#   --jobs N      parallel build jobs (default: 2)
#   --no-report   do not set the host-tested/<host> commit status on the PR
#
# Environment:
#   TRY_PR_REPO   owner/name on GitHub (default alisonjenkins/nix-config)
#   TRY_PR_CLONE  dedicated clone to fetch into and add worktrees from
#                 (default ~/git/merge-trains/try/nix-config). It is never
#                 a working copy you edit: only fetches and worktrees.
#   TRY_PR_CORES, TRY_PR_JOBS  defaults for --cores and --jobs
#
# Exit: 0 done; 1 refused (PR not vouched for, closed, conflict); 2 usage or
# a lookup failed; 3 build failed; 4 activation failed.
set -euo pipefail

# Work only on the try clone, never on a repository the caller's environment
# points git at.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE \
  GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE
shopt -s inherit_errexit

readonly owner_id=1176328 # alisonjenkins
readonly webflow_id=19864447 # GitHub's web-flow committer

usage() {
  sed -n '/^# Usage:/,/^# Exit:/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

say() { printf 'try-pr: %s\n' "$*" >&2; }
refuse() {
  say "refused: $*"
  exit 1
}
lookup_failed() {
  say "error: $*"
  exit 2
}

mode="test"
host=""
as_is=false
report=true
cores="${TRY_PR_CORES:-}"
jobs="${TRY_PR_JOBS:-2}"
pr=""

while (($# > 0)); do
  case "$1" in
    --test | --switch | --boot | --build) mode="${1#--}" ;;
    --host)
      [[ $# -ge 2 ]] || usage
      host="$2"
      shift
      ;;
    --cores)
      [[ $# -ge 2 ]] || usage
      cores="$2"
      shift
      ;;
    --jobs)
      [[ $# -ge 2 ]] || usage
      jobs="$2"
      shift
      ;;
    --as-is) as_is=true ;;
    --no-report) report=false ;;
    -h | --help) usage ;;
    -*) say "unknown option: $1" && usage ;;
    *)
      [[ -z "$pr" ]] || usage
      pr="$1"
      ;;
  esac
  shift
done

[[ "$pr" =~ ^[1-9][0-9]*$ ]] || usage
[[ -z "$cores" || "$cores" =~ ^[1-9][0-9]*$ ]] || { say "--cores must be a positive number" && usage; }
[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || { say "--jobs must be a positive number" && usage; }
if [[ -z "$cores" ]]; then
  cores=$(($(nproc) / 4))
  ((cores >= 1)) || cores=1
fi

this_host="$(hostname)"
host="${host:-$this_host}"
[[ "$host" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { say "bad host name: $host" && usage; }
if [[ "$mode" != build && "$host" != "$this_host" ]]; then
  refuse "--$mode activates on this machine ($this_host), not $host; use --build for another host"
fi

repo="${TRY_PR_REPO:-alisonjenkins/nix-config}"
clone="${TRY_PR_CLONE:-$HOME/git/merge-trains/try/nix-config}"

# --- Who vouches for the PR -------------------------------------------------

pull="$(gh api "repos/$repo/pulls/$pr")" || lookup_failed "could not read PR #$pr from $repo"

read -r state merged head_sha head_repo base_ref < <(jq -r '
  [.state, (.merged // false), .head.sha, (.head.repo.full_name // "<deleted>"), .base.ref]
  | @tsv' <<<"$pull") || lookup_failed "unreadable JSON for PR #$pr"

if [[ "$merged" == true ]]; then
  refuse "PR #$pr has already merged; switch from $base_ref instead"
fi
[[ "$state" == open ]] || refuse "PR #$pr is $state"
[[ "$head_repo" == "$repo" ]] || refuse "PR #$pr comes from $head_repo, not $repo"
[[ "$head_sha" =~ ^[0-9a-f]{40}$ ]] || lookup_failed "PR #$pr has no head commit"
[[ "$base_ref" =~ ^[A-Za-z0-9._][A-Za-z0-9._/-]*$ ]] || lookup_failed "PR #$pr has an unexpected base branch name"
# Merging onto a base other than main would build that base's commits, which
# nothing here vetted. --as-is builds only the PR's own commits.
[[ "$as_is" == true || "$base_ref" == main ]] ||
  refuse "PR #$pr targets $base_ref; the default build merges onto main, so retarget it or use --as-is"

commits="$(gh api --paginate "repos/$repo/pulls/$pr/commits" | jq -s 'add // []')" ||
  lookup_failed "could not list PR #$pr's commits"
count="$(jq length <<<"$commits")"
# GitHub lists at most 250 commits for a PR; a longer one cannot be checked.
((count > 0 && count < 250)) || refuse "PR #$pr has $count commits; cannot check them all"
# The list must describe the head that was read above: if the PR moved in
# between, the vouch below would be about other commits.
list_head="$(jq -r '.[-1].sha // ""' <<<"$commits")"
[[ "$list_head" == "$head_sha" ]] ||
  refuse "PR #$pr moved to ${list_head:0:12} while it was being checked at ${head_sha:0:12}; run again"

# shellcheck disable=SC2016 # jq variables, not shell ones
not_vouched="$(jq -r --argjson o "$owner_id" --argjson w "$webflow_id" '
  .[]
  | select(
      (.commit.verification.verified != true)
      or ((.committer.id // null) != $o
          and (((.committer.id // null) == $w and (.author.id // null) == $o) | not))
    )
  | "\(.sha[0:12]) \(.commit.message | split("\n")[0])"' <<<"$commits")" ||
  lookup_failed "unreadable commit list for PR #$pr"

# Whether the owner's latest deciding review approves exactly head_sha.
owner_approved_head() {
  local reviews approved
  reviews="$(gh api --paginate "repos/$repo/pulls/$pr/reviews" | jq -s 'add // []')" ||
    lookup_failed "could not list PR #$pr's reviews"
  # shellcheck disable=SC2016 # jq variables, not shell ones
  approved="$(jq -r --argjson o "$owner_id" --arg h "$head_sha" '
    [ .[] | select(.user.id == $o and (.state == "APPROVED" or .state == "CHANGES_REQUESTED" or .state == "DISMISSED")) ]
    | sort_by(.submitted_at) | last
    | if . != null and .state == "APPROVED" and .commit_id == $h then "yes" else "no" end' <<<"$reviews")" ||
    lookup_failed "unreadable review list for PR #$pr"
  [[ "$approved" == yes ]]
}

if [[ -z "$not_vouched" ]]; then
  say "PR #$pr: all $count commit(s) are GitHub-verified and committed by the owner (or owner-authored via GitHub web-flow)"
else
  if ! owner_approved_head; then
    say "PR #$pr: these commits are not GitHub-verified commits by the owner:"
    printf '  %s\n' "${not_vouched//$'\n'/$'\n'  }" >&2
    refuse "re-sign them on a device (git commit -S), or approve the PR at ${head_sha:0:12}"
  fi
  say "PR #$pr: not all commits are the owner's, but the owner approved head ${head_sha:0:12}"
fi

# --- Fetch exactly the vouched-for commit ------------------------------------

if [[ ! -d "$clone/.git" ]]; then
  say "creating the try clone at $clone"
  mkdir -p "$(dirname "$clone")"
  git clone --quiet --filter=blob:none --no-checkout "https://github.com/$repo.git" "$clone" ||
    lookup_failed "could not clone $repo into $clone"
fi

# Refs unique to this run, so a concurrent run's clean-up cannot remove them.
head_ref="refs/try-pr/$pr-$$"
base_ref_local="refs/try-pr/base-$pr-$$"
main_ref_local="refs/try-pr/main-$pr-$$"
worktree=""
rootdir=""
cleanup() {
  if [[ -n "$worktree" ]]; then
    git -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || rm -rf "$worktree"
  fi
  git -C "$clone" update-ref -d "$head_ref" >/dev/null 2>&1 || true
  git -C "$clone" update-ref -d "$base_ref_local" >/dev/null 2>&1 || true
  git -C "$clone" update-ref -d "$main_ref_local" >/dev/null 2>&1 || true
  [[ -z "$rootdir" ]] || rm -rf "$rootdir"
}
trap cleanup EXIT

git -C "$clone" fetch --quiet --no-tags origin \
  "+refs/pull/$pr/head:$head_ref" "+refs/heads/$base_ref:$base_ref_local" \
  "+refs/heads/main:$main_ref_local" ||
  lookup_failed "could not fetch PR #$pr"
fetched="$(git -C "$clone" rev-parse "$head_ref")"
if [[ "$fetched" != "$head_sha" ]]; then
  refuse "PR #$pr moved to ${fetched:0:12} after it was checked at ${head_sha:0:12}; run again"
fi
# Every commit the build has beyond main must be one the check above looked
# at (unless the owner approved the head as a whole). Measured from main, not
# the PR's base, so an --as-is build of a PR on another branch cannot bring
# that branch's unchecked commits with it.
if [[ -z "$not_vouched" ]]; then
  unchecked="$(comm -23 \
    <(git -C "$clone" rev-list "$main_ref_local..$head_sha" | sort) \
    <(jq -r '.[].sha' <<<"$commits" | sort))"
  if [[ -n "$unchecked" ]]; then
    owner_approved_head ||
      refuse "PR #$pr's head brings commits GitHub did not list for it: $(head -c 12 <<<"$unchecked")...; approve the PR at ${head_sha:0:12} to build it anyway"
    say "PR #$pr: the head has commits beyond main that the check did not list, but the owner approved head ${head_sha:0:12}"
  fi
fi

worktree="$(mktemp -d "${TMPDIR:-/tmp}/try-pr-$pr.XXXXXX")"
rmdir "$worktree"
git -C "$clone" worktree add --quiet --detach "$worktree" "$head_sha" ||
  lookup_failed "could not check out PR #$pr"

built_desc="PR #$pr at ${head_sha:0:12}"
if [[ "$as_is" == false ]]; then
  base_sha="$(git -C "$clone" rev-parse "$base_ref_local")"
  if ! git -C "$worktree" -c user.name=try-pr -c user.email=try-pr@localhost \
    -c commit.gpgsign=false merge --quiet --no-ff --no-edit \
    -m "try-pr: PR #$pr onto $base_ref" "$base_sha" >/dev/null 2>&1; then
    refuse "PR #$pr does not merge cleanly onto $base_ref (${base_sha:0:12}); rebase it, or use --as-is"
  fi
  built_desc="PR #$pr at ${head_sha:0:12} merged onto $base_ref ${base_sha:0:12}"
fi

# --- Report back to the PR ----------------------------------------------------

# A build-only run reports under host-built/<host>, so it never marks a host
# as tested, or overwrites an activation result, without running on it.
status_context="host-tested/$host"
[[ "$mode" == build ]] && status_context="host-built/$host"

set_status() {
  [[ "$report" == true ]] || return 0
  local st="$1" desc="$2"
  gh api --silent -X POST "repos/$repo/statuses/$head_sha" \
    -f state="$st" -f context="$status_context" -f description="$desc" ||
    say "warning: could not set the $status_context status (the run itself is unaffected)"
}

# --- Build and activate ------------------------------------------------------

say "building $host from $built_desc (cores $cores, jobs $jobs)"
# nice/ionice cover evaluation in this process; --cores and --max-jobs bound
# the builds the nix-daemon runs for us, which is what keeps a machine that
# is streaming to a headset responsive.
# The result link is a GC root, so a garbage collection while sudo waits for
# a password cannot delete the system before it is activated. cleanup()
# removes it on exit.
rootdir="$(mktemp -d "${TMPDIR:-/tmp}/try-pr-root-$pr.XXXXXX")"
if ! out="$(nice -n 19 ionice -c 3 nix build --out-link "$rootdir/result" --print-out-paths \
  --cores "$cores" --max-jobs "$jobs" \
  "$worktree#nixosConfigurations.$host.config.system.build.toplevel")"; then
  set_status failure "build failed on $this_host"
  say "build of $host failed for $built_desc; nothing was activated"
  exit 3
fi
out="$(tail -n 1 <<<"$out")"
say "built $out"

if [[ "$mode" == build ]]; then
  set_status success "built for $host on $this_host"
  say "done: built only, nothing activated"
  exit 0
fi

activate() {
  if [[ "$mode" != test ]]; then
    sudo nix-env --profile /nix/var/nix/profiles/system --set "$out" || return 1
  fi
  sudo "$out/bin/switch-to-configuration" "$mode"
}

if ! activate; then
  set_status failure "switch-to-configuration $mode failed on $host"
  say "activation ($mode) failed on $host"
  if [[ "$mode" != test ]]; then
    say "the system profile already points at the new generation, so it is the boot default;"
    say "to go back: sudo nix-env --profile /nix/var/nix/profiles/system --rollback && sudo /nix/var/nix/profiles/system/bin/switch-to-configuration boot"
  fi
  exit 4
fi

if [[ "$mode" == boot ]]; then
  set_status success "boot entry set on $host; active after reboot"
else
  set_status success "running on $host ($mode)"
fi
case "$mode" in
  test) say "done: $host is running $built_desc until the next reboot or switch from main" ;;
  switch) say "done: $host is running $built_desc and boots it by default; switch from main once the PR lands" ;;
  boot) say "done: $host boots $built_desc next time" ;;
esac
