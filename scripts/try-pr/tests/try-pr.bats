#!/usr/bin/env bats
# try-pr.sh against a local git "origin", a fake gh serving REST fixtures, and
# fake nix/sudo/hostname/nice/ionice that only log what they were asked.

bats_require_minimum_version 1.5.0

readonly OWNER='{"login":"alisonjenkins","id":1176328,"type":"User"}'
readonly WEBFLOW='{"login":"web-flow","id":19864447,"type":"User"}'
readonly STRANGER='{"login":"mallory","id":4242,"type":"User"}'
readonly REPO=alisonjenkins/nix-config

setup() {
  script="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)/try-pr.sh"
  export FIX="$BATS_TEST_TMPDIR/fix" LOG="$BATS_TEST_TMPDIR/calls.log"
  mkdir -p "$FIX"
  : >"$LOG"

  fakes="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$fakes"
  local bash_path
  bash_path="$(command -v bash)"

  # gh: serves repos/<repo>/<path> from $FIX/<path with / as _>.json; logs
  # every call; a POST is only logged.
  cat >"$fakes/gh" <<EOF
#!$bash_path
set -euo pipefail
printf 'gh %s\n' "\$*" >>"\$LOG"
endpoint=""
for a in "\$@"; do [[ "\$a" == repos/* ]] && endpoint="\$a"; done
[[ " \$* " == *" POST "* ]] && exit "\${GH_POST_RC:-0}"
path="\${endpoint#repos/$REPO/}"
file="\$FIX/\${path//\//_}.json"
[[ -f "\$file" ]] || { echo "HTTP 404: Not Found" >&2; exit 1; }
cat "\$file"
EOF
  # nix: logs, fails when NIX_FAIL is set, prints a store path.
  cat >"$fakes/nix" <<EOF
#!$bash_path
printf 'nix %s\n' "\$*" >>"\$LOG"
[[ -z "\${NIX_FAIL:-}" ]] || { echo "error: builder failed" >&2; exit 1; }
echo /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system
EOF
  cat >"$fakes/sudo" <<EOF
#!$bash_path
printf 'sudo %s\n' "\$*" >>"\$LOG"
[[ -z "\${SUDO_FAIL:-}" ]] || exit 1
EOF
  printf '#!%s\necho "${FAKE_HOSTNAME:-ali-desktop}"\n' "$bash_path" >"$fakes/hostname"
  printf '#!%s\necho 16\n' "$bash_path" >"$fakes/nproc"
  # nice -n N cmd... / ionice -c N cmd...: log, drop the option, run cmd.
  printf '#!%s\nprintf "nice %%s\\n" "$*" >>"$LOG"; shift 2; exec "$@"\n' "$bash_path" >"$fakes/nice"
  printf '#!%s\nprintf "ionice %%s\\n" "$*" >>"$LOG"; shift 2; exec "$@"\n' "$bash_path" >"$fakes/ionice"
  chmod +x "$fakes"/*
  export PATH="$fakes:$PATH"

  # Only the fixture repos below, never a repository the caller's
  # environment points at.
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE \
    GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CEILING_DIRECTORIES

  # A bare origin with main and the PR's head ref, and the try clone of it.
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig"
  git config --global init.defaultBranch main
  git config --global commit.gpgsign false
  origin="$BATS_TEST_TMPDIR/origin.git"
  work="$BATS_TEST_TMPDIR/work"
  git init --quiet --bare "$origin"
  git init --quiet "$work"
  echo base >"$work/shared.txt"
  git -C "$work" add -A && git -C "$work" commit --quiet -m base
  git -C "$work" remote add origin "$origin"
  git -C "$work" push --quiet origin main
  git -C "$work" checkout --quiet -b fix
  echo fix >"$work/fix.txt"
  git -C "$work" add -A && git -C "$work" commit --quiet -m "the fix"
  git -C "$work" push --quiet origin "fix:refs/pull/7/head"
  HEAD_SHA="$(git -C "$work" rev-parse fix)"
  export TRY_PR_CLONE="$BATS_TEST_TMPDIR/try-clone"
  git clone --quiet "$origin" "$TRY_PR_CLONE"
  export TRY_PR_REPO="$REPO"
  export TMPDIR="$BATS_TEST_TMPDIR"
}

# pull [state] [merged] [head-repo] [base-branch]
pull() {
  jq -n --arg s "${1:-open}" --argjson m "${2:-false}" --arg r "${3:-$REPO}" --arg h "$HEAD_SHA" --arg b "${4:-main}" \
    '{state: $s, merged: $m, base: {ref: $b}, head: {sha: $h, repo: {full_name: $r}}}' \
    >"$FIX/pulls_7.json"
}

# commit <verified> <committer-json> [author-json] [sha]; appends one page.
commit() {
  jq -n --argjson v "$1" --argjson c "$2" --argjson a "${3:-$2}" --arg h "${4:-$HEAD_SHA}" \
    '[{sha: $h, committer: $c, author: $a, commit: {message: "the fix\nbody", verification: {verified: $v}}}]' \
    >>"$FIX/pulls_7_commits.json"
}

# review <user-json> <state> <commit-sha> <submitted_at>; appends one page.
review() {
  jq -n --argjson u "$1" --arg s "$2" --arg c "$3" --arg t "$4" \
    '[{user: $u, state: $s, commit_id: $c, submitted_at: $t}]' >>"$FIX/pulls_7_reviews.json"
}

main_moves() {
  git -C "$work" checkout --quiet main
  echo "${1:-other}" >"$work/${2:-other.txt}"
  git -C "$work" add -A && git -C "$work" commit --quiet -m "main moves"
  git -C "$work" push --quiet origin main
}

try() { run bash "$script" "$@"; }

@test "owner-signed PR is built and activated with test, no boot entry" {
  pull
  commit true "$OWNER"
  try 7
  [ "$status" -eq 0 ]
  [[ "$output" == *"all 1 commit(s) are GitHub-verified and committed by the owner"* ]]
  [[ "$output" == *"running PR #7 at ${HEAD_SHA:0:12} merged onto main"* ]]
  grep -q "nix build .*#nixosConfigurations.ali-desktop.config.system.build.toplevel" "$LOG"
  grep -q "sudo /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system/bin/switch-to-configuration test" "$LOG"
  run ! grep -q "nix-env" "$LOG"
}

@test "builds are niced and bounded to a quarter of the CPUs and two jobs" {
  pull
  commit true "$OWNER"
  try 7
  [ "$status" -eq 0 ]
  grep -q "^nice -n 19 ionice" "$LOG"
  grep -q "^ionice -c 3 nix build" "$LOG"
  grep -q "nix build --out-link $BATS_TEST_TMPDIR/try-pr-root-7\.[A-Za-z0-9]*/result --print-out-paths --cores 4 --max-jobs 2 " "$LOG"
}

@test "--cores and --jobs override the defaults" {
  pull
  commit true "$OWNER"
  try --cores 2 --jobs 1 7
  [ "$status" -eq 0 ]
  grep -q -- "--cores 2 --max-jobs 1 " "$LOG"
}

@test "--switch sets the system profile before switching" {
  pull
  commit true "$OWNER"
  try --switch 7
  [ "$status" -eq 0 ]
  run grep -n "sudo" "$LOG"
  [[ "${lines[0]}" == *"nix-env --profile /nix/var/nix/profiles/system --set /nix/store/"* ]]
  [[ "${lines[1]}" == *"switch-to-configuration switch"* ]]
}

@test "--boot sets the profile and only installs the boot entry" {
  pull
  commit true "$OWNER"
  try --boot 7
  [ "$status" -eq 0 ]
  grep -q "switch-to-configuration boot" "$LOG"
  grep -q "statuses/$HEAD_SHA -f state=success -f context=host-tested/ali-desktop -f description=boot entry set on ali-desktop; active after reboot" "$LOG"
  run ! grep -q "description=running on" "$LOG"
}

@test "--build activates nothing and may name another host" {
  pull
  commit true "$OWNER"
  try --build --host home-k8s-master-1 7
  [ "$status" -eq 0 ]
  grep -q "#nixosConfigurations.home-k8s-master-1.config" "$LOG"
  run ! grep -q "^sudo" "$LOG"
  grep -q "statuses/$HEAD_SHA -f state=success -f context=host-built/home-k8s-master-1" "$LOG"
  run ! grep -q "context=host-tested/" "$LOG"
}

@test "activating another host's config is refused before any lookup" {
  try --host home-k8s-master-1 7
  [ "$status" -eq 1 ]
  [[ "$output" == *"activates on this machine (ali-desktop), not home-k8s-master-1"* ]]
  [ ! -s "$LOG" ]
}

@test "success sets the host-tested status on the PR head" {
  pull
  commit true "$OWNER"
  try 7
  [ "$status" -eq 0 ]
  grep -q "gh api --silent -X POST repos/$REPO/statuses/$HEAD_SHA -f state=success -f context=host-tested/ali-desktop" "$LOG"
}

@test "--no-report sets no status" {
  pull
  commit true "$OWNER"
  try --no-report 7
  [ "$status" -eq 0 ]
  run ! grep -q "statuses" "$LOG"
}

@test "a failed status write is a warning, not a failure" {
  pull
  commit true "$OWNER"
  GH_POST_RC=1 try 7
  [ "$status" -eq 0 ]
  [[ "$output" == *"warning: could not set the host-tested/ali-desktop status"* ]]
}

@test "a web-flow commit authored by the owner (Update branch) is vouched for" {
  pull
  commit true "$OWNER"
  commit true "$WEBFLOW" "$OWNER"
  try --no-report 7
  [ "$status" -eq 0 ]
}

@test "a web-flow commit authored by someone else is not" {
  pull
  commit true "$WEBFLOW" "$STRANGER"
  echo '[]' >"$FIX/pulls_7_reviews.json"
  try 7
  [ "$status" -eq 1 ]
  run ! grep -q "nix build" "$LOG"
}

@test "an unverified commit is refused and named, and nothing is built" {
  pull
  commit false "$OWNER"
  echo '[]' >"$FIX/pulls_7_reviews.json"
  try 7
  [ "$status" -eq 1 ]
  [[ "$output" == *"${HEAD_SHA:0:12} the fix"* ]]
  [[ "$output" == *"re-sign them on a device"* ]]
  run ! grep -q "nix build" "$LOG"
  run ! grep -q "statuses" "$LOG"
}

@test "someone else's signed commit is refused without an owner approval" {
  pull
  commit true "$STRANGER"
  echo '[]' >"$FIX/pulls_7_reviews.json"
  try 7
  [ "$status" -eq 1 ]
}

@test "an owner approval of exactly the head lets unsigned commits through" {
  pull
  commit false "$STRANGER"
  review "$OWNER" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z
  try --no-report 7
  [ "$status" -eq 0 ]
  [[ "$output" == *"the owner approved head ${HEAD_SHA:0:12}"* ]]
}

@test "an owner approval of an older head does not count" {
  pull
  commit false "$STRANGER"
  review "$OWNER" APPROVED 2222222222222222222222222222222222222222 2026-11-30T10:00:00Z
  try 7
  [ "$status" -eq 1 ]
}

@test "a later change request by the owner overrides her approval" {
  pull
  commit false "$STRANGER"
  review "$OWNER" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z
  review "$OWNER" CHANGES_REQUESTED "$HEAD_SHA" 2026-11-30T11:00:00Z
  try 7
  [ "$status" -eq 1 ]
}

@test "someone else's approval does not count" {
  pull
  commit false "$STRANGER"
  review "$STRANGER" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z
  try 7
  [ "$status" -eq 1 ]
}

@test "a merged PR is refused" {
  pull closed true
  try 7
  [ "$status" -eq 1 ]
  [[ "$output" == *"already merged; switch from main instead"* ]]
}

@test "a closed PR is refused" {
  pull closed false
  try 7
  [ "$status" -eq 1 ]
  [[ "$output" == *"PR #7 is closed"* ]]
}

@test "a fork PR is refused" {
  pull open false mallory/nix-config
  try 7
  [ "$status" -eq 1 ]
  [[ "$output" == *"comes from mallory/nix-config"* ]]
}

@test "a PR that moved after the check is refused" {
  pull
  commit true "$OWNER"
  git -C "$work" checkout --quiet fix
  echo more >>"$work/fix.txt"
  git -C "$work" commit --quiet -am "pushed after the check"
  git -C "$work" push --quiet --force origin "fix:refs/pull/7/head"
  try 7
  [ "$status" -eq 1 ]
  [[ "$output" == *"moved to"*"after it was checked at ${HEAD_SHA:0:12}"* ]]
  run ! grep -q "nix build" "$LOG"
}

@test "the build includes main's newer commits by default" {
  pull
  commit true "$OWNER"
  main_moves
  # The fake nix records the flake path; check the worktree had both files
  # by making nix list them.
  cat >"$fakes/nix" <<EOF
#!$(command -v bash)
printf 'nix %s\n' "\$*" >>"\$LOG"
flake="\${*: -1}"; flake="\${flake%%#*}"
ls "\$flake" >>"\$LOG"
echo /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system
EOF
  try --no-report 7
  [ "$status" -eq 0 ]
  grep -qx "fix.txt" "$LOG"
  grep -qx "other.txt" "$LOG"
}

@test "--as-is builds the PR head alone" {
  pull
  commit true "$OWNER"
  main_moves
  cat >"$fakes/nix" <<EOF
#!$(command -v bash)
flake="\${*: -1}"; flake="\${flake%%#*}"
ls "\$flake" >>"\$LOG"
echo /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system
EOF
  try --no-report --as-is 7
  [ "$status" -eq 0 ]
  grep -qx "fix.txt" "$LOG"
  run ! grep -qx "other.txt" "$LOG"
  [[ "$output" != *"merged onto"* ]]
}

@test "a PR that conflicts with main is refused" {
  pull
  commit true "$OWNER"
  first="$HEAD_SHA"
  git -C "$work" checkout --quiet fix
  echo pr-side >"$work/shared.txt"
  git -C "$work" commit --quiet -am "pr edits shared"
  git -C "$work" push --quiet --force origin "fix:refs/pull/7/head"
  HEAD_SHA="$(git -C "$work" rev-parse fix)"
  pull
  : >"$FIX/pulls_7_commits.json"
  commit true "$OWNER" "$OWNER" "$first"
  commit true "$OWNER"
  main_moves main-side shared.txt
  try 7
  [ "$status" -eq 1 ]
  [[ "$output" == *"does not merge cleanly onto main"* ]]
}

@test "a failed build reports failure, activates nothing and exits 3" {
  pull
  commit true "$OWNER"
  NIX_FAIL=1 try 7
  [ "$status" -eq 3 ]
  [[ "$output" == *"nothing was activated"* ]]
  run ! grep -q "^sudo" "$LOG"
  grep -q "state=failure" "$LOG"
}

@test "a failed activation exits 4 and reports failure" {
  pull
  commit true "$OWNER"
  SUDO_FAIL=1 try 7
  [ "$status" -eq 4 ]
  grep -q "state=failure" "$LOG"
  [[ "$output" != *"boot default"* ]]
}

@test "a failed --switch says the new generation is the boot default and how to roll back" {
  pull
  commit true "$OWNER"
  SUDO_FAIL=1 try --switch 7
  [ "$status" -eq 4 ]
  [[ "$output" == *"so it is the boot default"* ]]
  [[ "$output" == *"nix-env --profile /nix/var/nix/profiles/system --rollback"* ]]
}

@test "the worktree and refs are cleaned up afterwards" {
  pull
  commit true "$OWNER"
  try --no-report 7
  [ "$status" -eq 0 ]
  run git -C "$TRY_PR_CLONE" worktree list
  [ "${#lines[@]}" -eq 1 ]
  run git -C "$TRY_PR_CLONE" for-each-ref refs/try-pr
  [ -z "$output" ]
}

@test "the try clone's own checkout is never touched" {
  pull
  commit true "$OWNER"
  main_moves
  before="$(git -C "$TRY_PR_CLONE" rev-parse HEAD)"
  try --no-report 7
  [ "$status" -eq 0 ]
  [ "$(git -C "$TRY_PR_CLONE" rev-parse HEAD)" = "$before" ]
  [ -z "$(git -C "$TRY_PR_CLONE" status --porcelain)" ]
}

@test "a GitHub lookup failure exits 2" {
  try 7
  [ "$status" -eq 2 ]
  [[ "$output" == *"could not read PR #7"* ]]
}

@test "bad arguments print usage and exit 2" {
  try
  [ "$status" -eq 2 ]
  try abc
  [ "$status" -eq 2 ]
  try --cores 0 7
  [ "$status" -eq 2 ]
  try --frobnicate 7
  [ "$status" -eq 2 ]
  [[ "$output" == *"Usage: try-pr.sh"* ]]
}

@test "a PR based on another branch is refused unless --as-is" {
  git -C "$work" push --quiet origin main:refs/heads/other
  pull open false "$REPO" other
  commit true "$OWNER"
  try 7
  [ "$status" -eq 1 ]
  [[ "$output" == *"targets other; the default build merges onto main"* ]]
  run ! grep -q "nix build" "$LOG"
  try --no-report --as-is 7
  [ "$status" -eq 0 ]
}

@test "--as-is on another branch refuses commits that branch has beyond main" {
  git -C "$work" checkout --quiet -b other main
  echo unchecked >"$work/other.txt"
  git -C "$work" add -A && git -C "$work" commit --quiet -m "unchecked base change"
  git -C "$work" push --quiet origin other
  git -C "$work" checkout --quiet fix
  git -C "$work" rebase --quiet other
  git -C "$work" push --quiet --force origin "fix:refs/pull/7/head"
  HEAD_SHA="$(git -C "$work" rev-parse fix)"
  pull open false "$REPO" other
  commit true "$OWNER"
  review "$OWNER" APPROVED "$(git -C "$work" rev-parse fix~1)" 2026-11-30T09:00:00Z
  try --no-report --as-is 7
  [ "$status" -eq 1 ]
  [[ "$output" == *"brings commits GitHub did not list for it"* ]]
  run ! grep -q "nix build" "$LOG"
  # The owner approving that exact head is enough, even though every listed
  # commit is the owner's.
  review "$OWNER" APPROVED "$HEAD_SHA" 2026-11-30T10:00:00Z
  try --no-report --as-is 7
  [ "$status" -eq 0 ]
  [[ "$output" == *"the owner approved head ${HEAD_SHA:0:12}"* ]]
  grep -q "nix build" "$LOG"
}

@test "the build result is a GC root until the run ends" {
  pull
  commit true "$OWNER"
  try --no-report 7
  [ "$status" -eq 0 ]
  grep -q "nix build --out-link $BATS_TEST_TMPDIR/try-pr-root-7\\." "$LOG"
  run compgen -G "$BATS_TEST_TMPDIR/try-pr-root-7.*"
  [ "$status" -ne 0 ]
}

@test "a GIT_DIR in the caller's environment is ignored" {
  pull
  commit true "$OWNER"
  # Git would fail on every command if it used this.
  GIT_DIR="$BATS_TEST_TMPDIR/not-a-repo" GIT_INDEX_FILE="$BATS_TEST_TMPDIR/not-an-index" try --no-report 7
  [ "$status" -eq 0 ]
  grep -q "switch-to-configuration test" "$LOG"
  [ ! -e "$BATS_TEST_TMPDIR/not-an-index" ]
}

@test "a commit list that ends at another head is refused" {
  pull
  commit true "$OWNER" "$OWNER" 3333333333333333333333333333333333333333
  try 7
  [ "$status" -eq 1 ]
  [[ "$output" == *"moved to 333333333333 while it was being checked"* ]]
  run ! grep -q "nix build" "$LOG"
}

@test "a head that brings commits GitHub did not list is refused" {
  # Two commits on the PR, but the list vouches only for the head.
  first="$HEAD_SHA"
  git -C "$work" checkout --quiet fix
  echo more >>"$work/fix.txt"
  git -C "$work" commit --quiet -am "second commit"
  git -C "$work" push --quiet --force origin "fix:refs/pull/7/head"
  HEAD_SHA="$(git -C "$work" rev-parse fix)"
  pull
  commit true "$OWNER"
  : >"$FIX/pulls_7_reviews.json"
  try 7
  [ "$status" -eq 1 ]
  [[ "$output" == *"brings commits GitHub did not list for it: ${first:0:12}"* ]]
  run ! grep -q "nix build" "$LOG"
}

@test "a head whose every commit is listed and vouched for is built" {
  first="$HEAD_SHA"
  git -C "$work" checkout --quiet fix
  echo more >>"$work/fix.txt"
  git -C "$work" commit --quiet -am "second commit"
  git -C "$work" push --quiet --force origin "fix:refs/pull/7/head"
  HEAD_SHA="$(git -C "$work" rev-parse fix)"
  pull
  commit true "$OWNER" "$OWNER" "$first"
  commit true "$OWNER"
  try --no-report 7
  [ "$status" -eq 0 ]
  [[ "$output" == *"all 2 commit(s) are GitHub-verified and committed by the owner"* ]]
}

@test "run refs are unique to the run" {
  pull
  commit true "$OWNER"
  # A ref a concurrent run of the same PR holds must survive this run.
  git -C "$TRY_PR_CLONE" update-ref refs/try-pr/7-1 "$HEAD_SHA"
  try --no-report 7
  [ "$status" -eq 0 ]
  git -C "$TRY_PR_CLONE" rev-parse --verify -q refs/try-pr/7-1
}
