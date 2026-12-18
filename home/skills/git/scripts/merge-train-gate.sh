#!/usr/bin/env bash
# Decides whether the merge train may land a PR at a given head commit
# (decision git/0005). Identities are matched on GitHub's numeric account id
# and account type, never on a login, a display name or a branch name.
#
# A PR is authorised when the latest queue:ready label was applied by the
# repo owner (or by Renovate on its own PR), and either:
#   - the PR author is the repo owner, who cannot approve her own PRs;
#   - the PR author is Renovate and every commit is authored by Renovate;
#   - the repo owner's latest review is an approval of exactly <head-sha>.
#
# Usage: merge-train-gate.sh <pr-number> <head-sha>
# Exit 0: authorised (reason on stdout).
# Exit 1: not authorised (reason on stderr).
# Exit 2: bad usage, or a GitHub lookup failed. Callers treat it as exit 1.
set -euo pipefail
shopt -s inherit_errexit

readonly owner_id=1176328 # alisonjenkins
readonly renovate_id=29139614 # renovate[bot]
readonly ready_label="queue:ready"

usage() {
  echo "usage: $0 <pr-number> <head-sha>" >&2
  exit 2
}

if [[ $# -ne 2 || ! "$1" =~ ^[0-9]+$ || ! "$2" =~ ^[0-9a-f]{40}$ ]]; then
  usage
fi
pr="$1"
head="$2"

deny() {
  echo "PR #$pr: not authorised: $*" >&2
  exit 1
}

lookup_failed() {
  echo "PR #$pr: authorisation lookup failed: $*" >&2
  exit 2
}

# Every page of a list endpoint as one JSON array. Per-page jq would pick
# the "latest" item from each page instead of from the whole list.
fetch_all() {
  local endpoint="$1" raw
  raw="$(gh api --paginate "$endpoint")" || lookup_failed "gh api $endpoint"
  jq -s 'add // []' <<<"$raw" || lookup_failed "unreadable JSON from $endpoint"
}

pull="$(gh api "repos/{owner}/{repo}/pulls/$pr")" ||
  lookup_failed "gh api repos/{owner}/{repo}/pulls/$pr"

# shellcheck disable=SC2016 # jq variables, not shell ones
author="$(jq -r --argjson o "$owner_id" --argjson r "$renovate_id" '
  if .user.id == $o and .user.type == "User" then "owner"
  elif .user.id == $r and .user.type == "Bot" then "renovate"
  else "other" end' <<<"$pull")" || lookup_failed "unreadable JSON from pulls/$pr"

api_head="$(jq -r '.head.sha // ""' <<<"$pull")"
if [[ "$api_head" != "$head" ]]; then
  deny "GitHub reports head ${api_head:-<none>}, not $head"
fi

events="$(fetch_all "repos/{owner}/{repo}/issues/$pr/events")"
# shellcheck disable=SC2016 # jq variables, not shell ones
labeller="$(jq -r --arg l "$ready_label" --argjson o "$owner_id" --argjson r "$renovate_id" '
  [ .[] | select((.event == "labeled" or .event == "unlabeled") and .label.name == $l) ]
  | last
  | if . == null or .event != "labeled" then "none"
    elif .actor.id == $o and .actor.type == "User" then "owner"
    elif .actor.id == $r and .actor.type == "Bot" then "renovate"
    else "other:\(.actor.login // "?")" end' <<<"$events")"

case "$labeller:$author" in
  owner:*) ;;
  renovate:renovate) ;;
  none:*) deny "no $ready_label label event found" ;;
  renovate:*) deny "$ready_label was applied by Renovate on a PR it did not author" ;;
  *) deny "$ready_label was applied by ${labeller#other:}, not the repo owner" ;;
esac

if [[ "$author" == "owner" ]]; then
  echo "PR #$pr: authorised: authored and labelled by the repo owner"
  exit 0
fi

if [[ "$author" == "renovate" ]]; then
  commits="$(fetch_all "repos/{owner}/{repo}/pulls/$pr/commits")"
  # shellcheck disable=SC2016 # jq variables, not shell ones
  if jq -e --argjson r "$renovate_id" 'length > 0 and all(.[]; .author.id == $r)' <<<"$commits" >/dev/null; then
    echo "PR #$pr: authorised: Renovate PR with only Renovate commits"
    exit 0
  fi
fi

reviews="$(fetch_all "repos/{owner}/{repo}/pulls/$pr/reviews")"
# shellcheck disable=SC2016 # jq variables, not shell ones
verdict="$(jq -r --argjson o "$owner_id" '
  [ .[] | select(.user.id == $o and .user.type == "User")
        | select(.state != "COMMENTED" and .state != "PENDING") ]
  | sort_by(.submitted_at, .id)
  | last
  | if . == null then "none" else "\(.state) \(.commit_id)" end' <<<"$reviews")"

case "$verdict" in
  "APPROVED $head")
    echo "PR #$pr: authorised: approved by the repo owner at $head"
    exit 0
    ;;
  none) deny "no approving review from the repo owner" ;;
  "APPROVED "*) deny "the repo owner approved ${verdict#APPROVED }, not head $head" ;;
  *) deny "the repo owner's latest review is ${verdict%% *}" ;;
esac
