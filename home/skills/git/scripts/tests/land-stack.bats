#!/usr/bin/env bats

# Drives land-stack.sh against a real bare origin and a fake `gh` that
# models GitHub's stacked-PR merge rule from the origin's refs: PR k
# (head layer k, base layer k-1 or main) reads MERGED once its recorded
# head reaches its base, and stays OPEN for good if its head branch moved
# before that (what the sandbox showed for an early base push).

load 'sandbox-path-helpers'

setup() {
  script_dir="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  script="$script_dir/../land-stack.sh"
  stage_fakes_and_export_path "$script_dir"

  export LS_FIX="$BATS_TEST_TMPDIR/ls-fixtures"
  mkdir -p "$LS_FIX/merged" "$LS_FIX/prhead" "$LS_FIX/base" "$LS_FIX/never_merge" "$LS_FIX/base_override"
  export LS_ORIGIN="$BATS_TEST_TMPDIR/origin.git"
  export LAND_STACK_CHECKS_REGISTER_TIMEOUT=1
  export LAND_STACK_MERGED_TIMEOUT=2
  export LAND_STACK_POLL_INTERVAL=0

  write_fake_gh

  git init -q --bare "$LS_ORIGIN"
  repo="$BATS_TEST_TMPDIR/repo"
  git clone -q "$LS_ORIGIN" "$repo"
  cd "$repo"
  git config user.email "test@example.com"
  git config user.name "Test User"
  git config commit.gpgsign false

  echo base >base.txt
  git add base.txt
  git commit -q -m base
  git branch -M main
  git push -q -u origin main
  git remote set-head origin main

  build_stack a b c
}

# A test-local gh, ahead of the shared fake on PATH, so the shared one
# stays as it is for the other scripts' tests.
write_fake_gh() {
  local dir="$BATS_TEST_TMPDIR/ls-fake"
  mkdir -p "$dir"
  {
    printf '#!%s\n' "$(command -v bash)"
    cat <<'EOF'
set -euo pipefail
fix="$LS_FIX"
echo "$*" >>"$fix/calls.log"
mapfile -t names <"$fix/branches.txt"

index_of() {
  local i
  for i in "${!names[@]}"; do
    [[ "${names[$i]}" == "$1" ]] && { echo "$i"; return 0; }
  done
  return 1
}
base_of() {
  if [[ -f "$fix/base_override/$1" ]]; then
    cat "$fix/base_override/$1"
  elif (($1 == 0)); then
    echo main
  else
    echo "${names[$(($1 - 1))]}"
  fi
}
origin_sha() { git --git-dir="$LS_ORIGIN" rev-parse -q --verify "refs/heads/$1" || true; }

# GitHub's rule, evaluated lazily: merged once the recorded head is in the
# base; never, once the head branch moved away from the recorded head.
pr_state() {
  local i="$1" n=$(($1 + 1)) b="${names[$1]}" recorded tip
  if [[ -e "$fix/never_merge/$n" ]]; then echo OPEN; return; fi
  if [[ -e "$fix/merged/$n" ]]; then echo MERGED; return; fi
  recorded="$(cat "$fix/prhead/$n")"
  tip="$(origin_sha "$b")"
  if [[ "$tip" == "$recorded" ]] &&
    git --git-dir="$LS_ORIGIN" merge-base --is-ancestor "$recorded" "refs/heads/$(base_of "$i")"; then
    touch "$fix/merged/$n"
    echo MERGED
  else
    echo OPEN
  fi
}

case "$1 ${2:-}" in
  "stack --help")
    [[ -e "$fix/no-extension" ]] && exit 1
    exit 0
    ;;
  "stack view")
    [[ -e "$fix/not-in-stack" ]] && exit 2
    [[ -f "$fix/view_rc" ]] && exit "$(cat "$fix/view_rc")"
    if [[ -f "$fix/view_json" ]]; then
      cat "$fix/view_json"
      exit 0
    fi
    {
      for i in "${!names[@]}"; do
        n=$((i + 1))
        merged=false
        [[ -e "$fix/merged/$n" ]] && merged=true
        needs=false
        [[ -e "$fix/needs-rebase" ]] && needs=true
        if [[ -e "$fix/no-pr-${names[$i]}" ]]; then pr=null; else pr="{\"number\":$n,\"state\":\"OPEN\"}"; fi
        printf '{"name":"%s","head":"%s","isMerged":%s,"needsRebase":%s,"pr":%s}\n' \
          "${names[$i]}" "$(git rev-parse "refs/heads/${names[$i]}")" "$merged" "$needs" "$pr"
      done
    } | jq -s '{trunk:"main",currentBranch:"x",branches:.}'
    ;;
  "stack rebase")
    [[ -e "$fix/rebase-conflict" ]] && exit 3
    [[ -f "$fix/rebase_rc" ]] && exit "$(cat "$fix/rebase_rc")"
    git fetch -q origin
    new="$(git rev-parse refs/remotes/origin/main)"
    for b in "${names[@]}"; do
      git rebase -q --onto "$new" "$(cat "$fix/base/$b")" "$b" >/dev/null
      echo "$new" >"$fix/base/$b"
      new="$(git rev-parse "refs/heads/$b")"
    done
    rm -f "$fix/needs-rebase"
    ;;
  "stack push")
    [[ -e "$fix/push_fail" ]] && exit 1
    git push -q --force origin "${names[@]}"
    for i in "${!names[@]}"; do
      n=$((i + 1))
      [[ -e "$fix/merged/$n" ]] || git rev-parse "refs/heads/${names[$i]}" >"$fix/prhead/$n"
    done
    ;;
  "api "*)
    if [[ "$2" == */check-runs ]]; then
      [[ -e "$fix/api_fail_checkruns" ]] && exit 1
      if [[ -e "$fix/checks-late" ]]; then
        rm "$fix/checks-late"
        echo 0
        exit 0
      fi
      cat "$fix/checks-count" 2>/dev/null || echo 1
    else
      [[ -e "$fix/api_fail_status" ]] && exit 1
      echo 0
    fi
    ;;
  "pr checks")
    [[ -e "$fix/checks-fail-$3" ]] && { echo "some checks failed"; exit 1; }
    echo "all checks passed"
    ;;
  "pr view")
    [[ -e "$fix/prview_fail" ]] && exit 1
    i=$(($3 - 1))
    printf '%s\t%s\n' "$(pr_state "$i")" "$(base_of "$i")"
    ;;
  *)
    echo "fake gh (land-stack): unexpected call: $*" >&2
    exit 2
    ;;
esac
EOF
  } >"$dir/gh"
  chmod +x "$dir/gh"
  export PATH="$dir:$PATH"
}

# Each layer gets one commit, is pushed, and records its PR's head.
build_stack() {
  local prev=main n=0 b
  : >"$LS_FIX/branches.txt"
  for b in "$@"; do
    n=$((n + 1))
    git switch -q -c "$b" "$prev"
    echo "$b" >"$b.txt"
    git add "$b.txt"
    git commit -q -m "add $b"
    git rev-parse "$prev" >"$LS_FIX/base/$b"
    echo "$b" >>"$LS_FIX/branches.txt"
    git push -q origin "$b"
    git rev-parse HEAD >"$LS_FIX/prhead/$n"
    prev="$b"
  done
}

origin_sha() { git --git-dir="$LS_ORIGIN" rev-parse "refs/heads/$1"; }

pr_merged() { [ -e "$LS_FIX/merged/$1" ]; }

reject_pushes_to() {
  local hook="$LS_ORIGIN/hooks/pre-receive"
  {
    printf '#!%s\n' "$(command -v bash)"
    echo 'while read -r old new ref; do'
    echo "  [[ \"\$ref\" == refs/heads/$1 ]] && { echo 'protected branch' >&2; exit 1; }"
    echo 'done; exit 0'
  } >"$hook"
  chmod +x "$hook"
}

@test "unknown argument prints usage and exits 1" {
  run bash "$script" --bogus
  [ "$status" -eq 1 ]
  [[ "$output" == *"usage:"* ]]
}

@test "--through without a branch prints usage and exits 1" {
  run bash "$script" --through
  [ "$status" -eq 1 ]
  [[ "$output" == *"usage:"* ]]
}

@test "outside a git repository errors clearly" {
  cd "$BATS_TEST_TMPDIR"
  mkdir plain && cd plain
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not inside a git repository"* ]]
}

@test "no origin remote errors clearly" {
  git remote remove origin
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'origin' remote"* ]]
}

@test "missing gh-stack extension errors clearly" {
  touch "$LS_FIX/no-extension"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"install the gh-stack extension"* ]]
}

@test "a branch outside any stack errors clearly" {
  touch "$LS_FIX/not-in-stack"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not in a stack"* ]]
}

@test "lands every layer: all PRs merged, trunk and bases hold the original heads" {
  a="$(git rev-parse a)" b="$(git rev-parse b)" c="$(git rev-parse c)"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"landed on main"* ]]
  pr_merged 1
  pr_merged 2
  pr_merged 3
  [ "$(origin_sha main)" = "$c" ]
  [ "$(origin_sha a)" = "$b" ]
  [ "$(origin_sha b)" = "$c" ]
  # Nothing was rewritten.
  [ "$(git rev-parse a)" = "$a" ]
  ! grep -q "stack rebase" "$LS_FIX/calls.log"
}

@test "--through lands only that layer and the ones below it" {
  b="$(git rev-parse b)"

  run bash "$script" --through b
  [ "$status" -eq 0 ]
  pr_merged 1
  pr_merged 2
  ! pr_merged 3
  [ "$(origin_sha main)" = "$b" ]
  [ "$(origin_sha b)" = "$(git rev-parse b)" ]
}

@test "--through a branch outside the stack errors and pushes nothing" {
  run bash "$script" --through nope
  [ "$status" -eq 1 ]
  [[ "$output" == *"'nope' is not a layer"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
}

@test "a re-run after a partial landing skips merged layers and lands the rest" {
  run bash "$script" --through a
  [ "$status" -eq 0 ]
  ! pr_merged 2

  run bash "$script"
  [ "$status" -eq 0 ]
  pr_merged 2
  pr_merged 3
  [ "$(origin_sha main)" = "$(git rev-parse c)" ]
}

@test "a re-run after the trunk push but before every PR merged finishes the landing" {
  git push -q origin c:main
  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"already contains c"* ]]
  pr_merged 1
  pr_merged 2
  pr_merged 3
  ! grep -q "stack rebase" "$LS_FIX/calls.log"
}

@test "nothing to land when every layer is merged" {
  run bash "$script"
  [ "$status" -eq 0 ]

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to land"* ]]
}

@test "a rejected trunk push prints the merge-commit fallback only" {
  reject_pushes_to main
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"direct push to main was rejected"* ]]
  [[ "$output" == *"user's OK"* ]]
  [[ "$output" != *"--yes --rebase"* ]]
  [[ "$output" == *"gh stack merge 3 --yes --merge"* ]]
  [[ "$output" == *"never --rebase (lands unsigned) or --squash"* ]]
  ! pr_merged 1
}

@test "a rejected base push stops with the re-run advice" {
  reject_pushes_to a
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"push of b onto a was rejected"* ]]
  [[ "$output" == *"re-run this script"* ]]
  pr_merged 1
  ! pr_merged 2
}

@test "no checks on a layer refuses to land" {
  echo 0 >"$LS_FIX/checks-count"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no checks registered on a"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
}

@test "checks that register after the first poll are waited for, then the stack lands" {
  touch "$LS_FIX/checks-late"
  run bash "$script"
  [ "$status" -eq 0 ]
  [ ! -e "$LS_FIX/checks-late" ]
  pr_merged 1
  pr_merged 2
}

@test "LAND_STACK_ALLOW_NO_CHECKS=1 lands a repository without CI" {
  echo 0 >"$LS_FIX/checks-count"
  LAND_STACK_ALLOW_NO_CHECKS=1 run bash "$script"
  [ "$status" -eq 0 ]
  pr_merged 3
  ! grep -q "pr checks" "$LS_FIX/calls.log"
}

@test "failing checks on an upper layer refuse before anything is pushed" {
  touch "$LS_FIX/checks-fail-2"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"PR #2's checks did not all pass"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
}

@test "a trunk that moved on is rebased onto locally, then landed" {
  git switch -q main
  echo other >other.txt
  git add other.txt
  git commit -q -m other
  git push -q origin main
  other="$(git rev-parse HEAD)"
  git switch -q c

  run bash "$script"
  [ "$status" -eq 0 ]
  grep -q "stack rebase --remote origin" "$LS_FIX/calls.log"
  grep -q "stack push --remote origin" "$LS_FIX/calls.log"
  git --git-dir="$LS_ORIGIN" merge-base --is-ancestor "$other" refs/heads/main
  [ "$(origin_sha main)" = "$(git rev-parse c)" ]
  pr_merged 3
}

@test "needsRebase from gh stack triggers the rebase" {
  touch "$LS_FIX/needs-rebase"
  run bash "$script"
  [ "$status" -eq 0 ]
  grep -q "stack rebase" "$LS_FIX/calls.log"
}

@test "a rebase conflict stops with the recovery steps" {
  touch "$LS_FIX/needs-rebase" "$LS_FIX/rebase-conflict"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"rebase conflict"* ]]
  [[ "$output" == *"gh stack rebase --continue"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
}

@test "a fixup commit in any layer refuses to land" {
  git switch -q b
  echo more >>b.txt
  git commit -q -am "fixup! add a"
  git push -q --force origin b
  git rebase -q b c
  git push -q --force origin c

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fold the fixup commit"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
}

@test "unsigned commits refuse to land when signing is on" {
  git config commit.gpgsign true
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"unsigned"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
}

@test "a local layer ahead of origin refuses to land" {
  git switch -q c
  echo more >>c.txt
  git commit -q -am "local only"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"local c"*"differs from origin"* ]]
}

@test "a layer without a PR refuses to land" {
  touch "$LS_FIX/no-pr-b"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"layer b has no PR"* ]]
}

@test "uncommitted changes to tracked files refuse to land" {
  echo dirty >>c.txt
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"uncommitted changes"* ]]
}

@test "gh stack view exit 9 reports stacked PRs unavailable and pushes nothing" {
  echo 9 >"$LS_FIX/view_rc"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"stacked PRs are unavailable for this repository"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
  ! pr_merged 1
}

@test "gh stack view unexpected exit code errors and pushes nothing" {
  echo 1 >"$LS_FIX/view_rc"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"'gh stack view --json' failed (exit 1)"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
  ! pr_merged 1
}

@test "gh stack view with null trunk errors and pushes nothing" {
  echo '{"trunk":null,"currentBranch":"a","branches":[{"name":"a"}]}' >"$LS_FIX/view_json"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"'gh stack view --json' returned no trunk or no branches"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
  ! pr_merged 1
}

@test "gh stack view with empty branches array errors and pushes nothing" {
  echo '{"trunk":"main","currentBranch":"a","branches":[]}' >"$LS_FIX/view_json"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"'gh stack view --json' returned no trunk or no branches"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
  ! pr_merged 1
}

@test "gh stack rebase non-conflict failure errors and pushes nothing" {
  touch "$LS_FIX/needs-rebase"
  echo 1 >"$LS_FIX/rebase_rc"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"'gh stack rebase' failed (exit 1)"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
  ! pr_merged 1
}

@test "gh stack push failure after rebase errors and pushes nothing to trunk" {
  touch "$LS_FIX/needs-rebase" "$LS_FIX/push_fail"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"'gh stack push' failed after the rebase"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
  ! pr_merged 1
}

@test "a layer branch missing from origin errors and pushes nothing" {
  git --git-dir="$LS_ORIGIN" update-ref -d refs/heads/b
  git update-ref -d refs/remotes/origin/b
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"local b"*"differs from origin (missing)"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
  ! pr_merged 1
}

@test "check-runs API failure errors and pushes nothing" {
  touch "$LS_FIX/api_fail_checkruns"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"couldn't query checks on a"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
  ! pr_merged 1
}

@test "status API failure errors and pushes nothing" {
  touch "$LS_FIX/api_fail_status"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"couldn't query checks on a"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
  ! pr_merged 1
}

@test "a PR that never reads MERGED times out and exits 1" {
  touch "$LS_FIX/never_merge/2"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"PR #2 did not read merged within"* ]]
  pr_merged 1
  ! pr_merged 2
}

@test "push succeeding without advancing origin ref errors and merges nothing" {
  local hook="$LS_ORIGIN/hooks/post-receive"
  {
    printf '#!%s\n' "$(command -v bash)"
    echo 'while read -r old new ref; do'
    echo '  [[ "$ref" == refs/heads/main ]] && git update-ref refs/heads/main "$old"'
    echo 'done'
  } >"$hook"
  chmod +x "$hook"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"push exited 0 but origin/main is not"* ]]
  [[ "$output" == *"direct push to main was rejected"* ]]
  [[ "$output" != *"did not read merged"* ]]
  [ "$(origin_sha main)" = "$(git rev-parse main)" ]
  ! pr_merged 1
}

@test "gh pr view failure during landing loop errors" {
  touch "$LS_FIX/prview_fail"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"couldn't read PR #1's state"* ]]
  ! pr_merged 1
}

@test "an upper PR targeting neither trunk nor the layer below errors" {
  echo zzz >"$LS_FIX/base_override/2"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"PR #3 targets zzz, not the layer below it"* ]]
  pr_merged 1
  pr_merged 2
  ! pr_merged 3
}

@test "the bottom PR targeting a branch other than trunk errors" {
  echo zzz >"$LS_FIX/base_override/0"
  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"PR #1 targets zzz, not the layer below it"* ]]
  ! pr_merged 1
}
