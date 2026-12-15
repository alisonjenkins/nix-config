#!/usr/bin/env bats
# merge-train-gate.sh against a fake gh that serves REST fixtures (git/0005).

load 'sandbox-path-helpers'
bats_require_minimum_version 1.5.0

readonly HEAD_SHA=1111111111111111111111111111111111111111
readonly OLD_SHA=2222222222222222222222222222222222222222

setup() {
  script_dir="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  script="$script_dir/../merge-train-gate.sh"
  stage_fakes_and_export_path "$script_dir"

  export GATE_FIX="$BATS_TEST_TMPDIR/gate-fix"
  mkdir -p "$GATE_FIX"
  : >"$GATE_FIX/calls.log"

  # Serves repos/{owner}/{repo}/<path> from $GATE_FIX/<path with / as _>.json.
  # A list fixture may hold several arrays back to back, as gh --paginate
  # prints one array per page. A missing fixture is a 404.
  gate_fake="$BATS_TEST_TMPDIR/gate-fake"
  mkdir -p "$gate_fake"
  cat >"$gate_fake/gh" <<EOF
#!$(command -v bash)
set -euo pipefail
printf 'gh %s\n' "\$*" >>"\$GATE_FIX/calls.log"
[[ "\${1:-}" == "api" ]] || { echo "fake gh: unsupported: \$*" >&2; exit 64; }
endpoint="\${*: -1}"
path="\${endpoint#repos/\{owner\}/\{repo\}/}"
file="\$GATE_FIX/\${path//\//_}.json"
if [[ ! -f "\$file" ]]; then
  echo "HTTP 404: Not Found (https://api.github.com/\$endpoint)" >&2
  exit 1
fi
cat "\$file"
EOF
  chmod +x "$gate_fake/gh"
  export PATH="$gate_fake:$PATH"

  owner_user='{"login":"alisonjenkins","id":1176328,"type":"User"}'
  renovate_user='{"login":"renovate[bot]","id":29139614,"type":"Bot"}'
  stranger_user='{"login":"mallory","id":4242,"type":"User"}'
}

# pull <user-json> [head-sha]
pull() {
  jq -n --argjson u "$1" --arg h "${2:-$HEAD_SHA}" \
    '{number: 7, user: $u, head: {sha: $h}}' >"$GATE_FIX/pulls_7.json"
}

# label_event <labeled|unlabeled> <actor-json> [label]; appends one page.
label_event() {
  jq -n --arg e "$1" --argjson a "$2" --arg l "${3:-queue:ready}" \
    '[{event: $e, actor: $a, label: {name: $l}}]' >>"$GATE_FIX/issues_7_events.json"
}

# review <user-json> <state> <commit> <submitted_at> [id]; appends one page.
review() {
  jq -n --argjson u "$1" --arg s "$2" --arg c "$3" --arg t "$4" --argjson i "${5:-1}" \
    '[{id: $i, user: $u, state: $s, commit_id: $c, submitted_at: $t}]' >>"$GATE_FIX/pulls_7_reviews.json"
}

# commit_by <author-json-or-null>; appends one page.
commit_by() {
  jq -n --argjson a "$1" '[{sha: "c", author: $a}]' >>"$GATE_FIX/pulls_7_commits.json"
}

no_reviews() { echo '[]' >"$GATE_FIX/pulls_7_reviews.json"; }

gate() { run bash "$script" 7 "$HEAD_SHA"; }

@test "owner PR labelled by the owner is authorised without a review" {
  pull "$owner_user"
  label_event labeled "$owner_user"
  gate
  [ "$status" -eq 0 ]
  [ "$output" = "PR #7: authorised: authored and labelled by the repo owner" ]
  run ! grep -q reviews "$GATE_FIX/calls.log"
}

@test "owner PR labelled by someone else is denied" {
  pull "$owner_user"
  label_event labeled "$stranger_user"
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: queue:ready was applied by mallory, not the repo owner" ]
}

@test "owner PR relabelled by someone else after the owner's label is denied" {
  pull "$owner_user"
  label_event labeled "$owner_user"
  label_event unlabeled "$stranger_user"
  label_event labeled "$stranger_user"
  gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"applied by mallory"* ]]
}

@test "label removed after the owner applied it is denied" {
  pull "$owner_user"
  label_event labeled "$owner_user"
  label_event unlabeled "$owner_user"
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: no queue:ready label event found" ]
}

@test "no label events at all is denied" {
  pull "$owner_user"
  echo '[]' >"$GATE_FIX/issues_7_events.json"
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: no queue:ready label event found" ]
}

@test "other labels do not count as the queue:ready label" {
  pull "$owner_user"
  label_event labeled "$owner_user"
  label_event labeled "$stranger_user" "queue:hold"
  gate
  [ "$status" -eq 0 ]
  label_event labeled "$stranger_user" "queue:ready-ish"
  gate
  [ "$status" -eq 0 ]
}

@test "label actor is matched on id and type, not login" {
  pull "$owner_user"
  label_event labeled '{"login":"alisonjenkins","id":9999,"type":"User"}'
  gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"applied by alisonjenkins, not the repo owner"* ]]
  : >"$GATE_FIX/issues_7_events.json"
  label_event labeled '{"login":"alisonjenkins","id":1176328,"type":"Bot"}'
  gate
  [ "$status" -eq 1 ]
}

@test "label events across pages: the last page wins" {
  pull "$owner_user"
  label_event labeled "$stranger_user"
  label_event labeled "$owner_user"
  gate
  [ "$status" -eq 0 ]
}

@test "Renovate PR with only Renovate commits is authorised when Renovate labels it" {
  pull "$renovate_user"
  label_event labeled "$renovate_user"
  commit_by "$renovate_user"
  commit_by "$renovate_user"
  gate
  [ "$status" -eq 0 ]
  [ "$output" = "PR #7: authorised: Renovate PR with only Renovate commits" ]
}

@test "Renovate PR labelled by the owner is authorised" {
  pull "$renovate_user"
  label_event labeled "$owner_user"
  commit_by "$renovate_user"
  gate
  [ "$status" -eq 0 ]
}

@test "Renovate PR labelled by a stranger is denied" {
  pull "$renovate_user"
  label_event labeled "$stranger_user"
  commit_by "$renovate_user"
  gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"applied by mallory"* ]]
}

@test "Renovate cannot authorise a PR it did not author by labelling it" {
  pull "$stranger_user"
  label_event labeled "$renovate_user"
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: queue:ready was applied by Renovate on a PR it did not author" ]
}

@test "Renovate PR with a foreign commit needs the owner's approval" {
  pull "$renovate_user"
  label_event labeled "$renovate_user"
  commit_by "$renovate_user"
  commit_by "$stranger_user"
  no_reviews
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: no approving review from the repo owner" ]
  review "$owner_user" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z
  gate
  [ "$status" -eq 0 ]
  [ "$output" = "PR #7: authorised: approved by the repo owner at $HEAD_SHA" ]
}

@test "Renovate PR with an unlinked commit author needs the owner's approval" {
  pull "$renovate_user"
  label_event labeled "$owner_user"
  commit_by null
  no_reviews
  gate
  [ "$status" -eq 1 ]
}

@test "Renovate PR with no commits needs the owner's approval" {
  pull "$renovate_user"
  label_event labeled "$owner_user"
  echo '[]' >"$GATE_FIX/pulls_7_commits.json"
  no_reviews
  gate
  [ "$status" -eq 1 ]
}

@test "a User account named renovate[bot] is not Renovate" {
  pull '{"login":"renovate[bot]","id":29139614,"type":"User"}'
  label_event labeled "$owner_user"
  no_reviews
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: no approving review from the repo owner" ]
  run ! grep -q commits "$GATE_FIX/calls.log"
}

@test "a Bot with Renovate's login but another id is not Renovate" {
  pull '{"login":"renovate[bot]","id":1,"type":"Bot"}'
  label_event labeled "$owner_user"
  no_reviews
  gate
  [ "$status" -eq 1 ]
}

@test "other bots need the owner's approval" {
  pull '{"login":"dependabot[bot]","id":49699333,"type":"Bot"}'
  label_event labeled "$owner_user"
  no_reviews
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: no approving review from the repo owner" ]
}

@test "PR authored by a User with the owner's login but another id needs approval" {
  pull '{"login":"alisonjenkins","id":5,"type":"User"}'
  label_event labeled "$owner_user"
  no_reviews
  gate
  [ "$status" -eq 1 ]
}

@test "outsider PR approved by the owner at head is authorised" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  review "$owner_user" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z
  gate
  [ "$status" -eq 0 ]
  [ "$output" = "PR #7: authorised: approved by the repo owner at $HEAD_SHA" ]
}

@test "outsider PR labelled by the outsider is denied even when approved" {
  pull "$stranger_user"
  label_event labeled "$stranger_user"
  review "$owner_user" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z
  gate
  [ "$status" -eq 1 ]
}

@test "approval of an older commit is denied" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  review "$owner_user" APPROVED "$OLD_SHA" 2026-11-30T10:00:00Z
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: the repo owner approved $OLD_SHA, not head $HEAD_SHA" ]
}

@test "changes requested after an approval is denied" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  review "$owner_user" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z 1
  review "$owner_user" CHANGES_REQUESTED "$HEAD_SHA" 2026-11-30T11:00:00Z 2
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: the repo owner's latest review is CHANGES_REQUESTED" ]
}

@test "dismissed approval is denied" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  review "$owner_user" DISMISSED "$HEAD_SHA" 2026-11-30T10:00:00Z
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: the repo owner's latest review is DISMISSED" ]
}

@test "approval after changes requested is authorised" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  review "$owner_user" CHANGES_REQUESTED "$OLD_SHA" 2026-11-30T09:00:00Z 1
  review "$owner_user" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z 2
  gate
  [ "$status" -eq 0 ]
}

@test "reviews are ordered by time, not by list position" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  review "$owner_user" CHANGES_REQUESTED "$HEAD_SHA" 2026-11-30T11:00:00Z 2
  review "$owner_user" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z 1
  gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"latest review is CHANGES_REQUESTED"* ]]
}

@test "a comment after the approval does not withdraw it" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  review "$owner_user" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z 1
  review "$owner_user" COMMENTED "$OLD_SHA" 2026-11-30T11:00:00Z 2
  review "$owner_user" PENDING "$OLD_SHA" 2026-11-30T12:00:00Z 3
  gate
  [ "$status" -eq 0 ]
}

@test "a comment alone is not an approval" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  review "$owner_user" COMMENTED "$HEAD_SHA" 2026-11-30T10:00:00Z
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: no approving review from the repo owner" ]
}

@test "approval by another account with the owner's login is ignored" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  review '{"login":"alisonjenkins","id":5,"type":"User"}' APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z
  review "$stranger_user" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z 2
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: no approving review from the repo owner" ]
}

@test "a later review on another page withdraws the approval" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  review "$owner_user" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z 1
  review "$stranger_user" COMMENTED "$HEAD_SHA" 2026-11-30T10:30:00Z 2
  review "$owner_user" CHANGES_REQUESTED "$HEAD_SHA" 2026-11-30T11:00:00Z 3
  [ "$(jq -s length "$GATE_FIX/pulls_7_reviews.json")" -eq 3 ]
  gate
  [ "$status" -eq 1 ]
}

@test "head moved since the train read it is denied" {
  pull "$owner_user" "$OLD_SHA"
  label_event labeled "$owner_user"
  gate
  [ "$status" -eq 1 ]
  [ "$output" = "PR #7: not authorised: GitHub reports head $OLD_SHA, not $HEAD_SHA" ]
}

@test "pull lookup failure exits 2" {
  gate
  [ "$status" -eq 2 ]
  [[ "$output" == *"PR #7: authorisation lookup failed: gh api repos/{owner}/{repo}/pulls/7"* ]]
}

@test "events lookup failure exits 2" {
  pull "$owner_user"
  gate
  [ "$status" -eq 2 ]
  [[ "$output" == *"authorisation lookup failed: gh api repos/{owner}/{repo}/issues/7/events"* ]]
}

@test "reviews lookup failure exits 2" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  gate
  [ "$status" -eq 2 ]
  [[ "$output" == *"lookup failed: gh api repos/{owner}/{repo}/pulls/7/reviews"* ]]
}

@test "commits lookup failure exits 2" {
  pull "$renovate_user"
  label_event labeled "$renovate_user"
  gate
  [ "$status" -eq 2 ]
  [[ "$output" == *"lookup failed: gh api repos/{owner}/{repo}/pulls/7/commits"* ]]
}

@test "unreadable pull JSON exits 2" {
  echo 'not json' >"$GATE_FIX/pulls_7.json"
  gate
  [ "$status" -eq 2 ]
  [[ "$output" == *"unreadable JSON from pulls/7"* ]]
}

@test "unreadable list JSON exits 2" {
  pull "$owner_user"
  echo 'not json' >"$GATE_FIX/issues_7_events.json"
  gate
  [ "$status" -eq 2 ]
  [[ "$output" == *"unreadable JSON from repos/{owner}/{repo}/issues/7/events"* ]]
}

@test "list endpoints are fetched with --paginate" {
  pull "$stranger_user"
  label_event labeled "$owner_user"
  review "$owner_user" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z
  gate
  [ "$status" -eq 0 ]
  grep -qx 'gh api --paginate repos/{owner}/{repo}/issues/7/events' "$GATE_FIX/calls.log"
  grep -qx 'gh api --paginate repos/{owner}/{repo}/pulls/7/reviews' "$GATE_FIX/calls.log"
}

@test "usage errors exit 2" {
  run bash "$script"
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage:"* ]]
  run bash "$script" 7
  [ "$status" -eq 2 ]
  run bash "$script" 7 "$HEAD_SHA" extra
  [ "$status" -eq 2 ]
  run bash "$script" 7x "$HEAD_SHA"
  [ "$status" -eq 2 ]
  run bash "$script" 7 abc123
  [ "$status" -eq 2 ]
  run bash "$script" 7 "${HEAD_SHA}0"
  [ "$status" -eq 2 ]
  run bash "$script" "x7" "$HEAD_SHA"
  [ "$status" -eq 2 ]
  [ ! -s "$GATE_FIX/calls.log" ]
}
