#!/usr/bin/env bats

load 'sandbox-path-helpers'
bats_require_minimum_version 1.5.0

setup() {
  script_dir="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  script="$script_dir/../merge-train.sh"
  if [[ -n "${MERGE_TRAIN_BIN:-}" ]]; then
    # Run the same cases against the Rust binary. The wrapper sits beside
    # symlinks to the helper scripts, as merge-train.sh sits beside them.
    rs_dir="$BATS_TEST_TMPDIR/rs"
    mkdir -p "$rs_dir"
    for helper in merge-train-gate.sh check-no-fixups.sh verify-signed.sh; do
      ln -sf "$script_dir/../$helper" "$rs_dir/$helper"
    done
    script="$rs_dir/merge-train.sh"
    printf '#!%s\nQUEUE_SCRIPT_DIR="$(dirname "$0")" exec %q "$@"\n' \
      "$(command -v bash)" "$MERGE_TRAIN_BIN" >"$script"
  fi
  stage_fakes_and_export_path "$script_dir"

  export MT_FIX="$BATS_TEST_TMPDIR/mt-fix"
  mkdir -p "$MT_FIX"
  echo '[]' >"$MT_FIX/prs.json"
  : >"$MT_FIX/calls.log"

  export MT_ORIGIN="$BATS_TEST_TMPDIR/origin.git"
  git init -q --bare "$MT_ORIGIN"

  export MT_REPO="$BATS_TEST_TMPDIR/repo"
  git clone -q "$MT_ORIGIN" "$MT_REPO"
  cd "$MT_REPO"
  git config user.email "test@example.com"
  git config user.name "Test User"
  git config commit.gpgsign false

  echo "initial" >base.txt
  git add base.txt
  git commit -q -m "initial commit"
  git branch -M main
  git push -q -u origin main
  git remote set-head origin main

  mt_fake="$BATS_TEST_TMPDIR/mt-fake"
  mkdir -p "$mt_fake"
  cat >"$mt_fake/gh" <<EOF
#!$(command -v bash)
set -euo pipefail

printf 'gh %s\n' "\$*" >>"\$MT_FIX/calls.log"

# gh-5xx-count: fail the next N "gh pr list" calls with a GitHub 504.
# gh-404: fail every "gh pr list" call with a 404, which is not transient.
if [[ "\${1:-}:\${2:-}" == "pr:list" ]]; then
  if [[ -f "\$MT_FIX/gh-404" ]]; then
    echo "HTTP 404: Not Found (https://api.github.com/graphql)" >&2
    exit 1
  fi
  if [[ -f "\$MT_FIX/gh-5xx-count" ]]; then
    left="\$(cat "\$MT_FIX/gh-5xx-count")"
    if ((left > 0)); then
      echo "\$((left - 1))" >"\$MT_FIX/gh-5xx-count"
      echo "HTTP 504: 504 Gateway Timeout (https://api.github.com/graphql)" >&2
      exit 1
    fi
  fi
fi

apply_jq() {
  local json="\$1" expr="\$2"
  if [[ -n "\$expr" ]]; then
    jq -r "\$expr" <<<"\$json"
  else
    printf '%s\n' "\$json"
  fi
}

jq_expr=""
args=("\$@")
for ((i = 0; i < \${#args[@]}; i++)); do
  if [[ "\${args[\$i]}" == "--jq" ]]; then
    jq_expr="\${args[\$((i + 1))]:-}"
  fi
done

cmd="\${1:-}"
sub="\${2:-}"

case "\$cmd:\$sub" in
  repo:view)
    owner="\$(cat "\$MT_FIX/owner" 2>/dev/null || echo "alisonjenkins")"
    repo_name="\$(cat "\$MT_FIX/repo" 2>/dev/null || echo "\$owner/sandbox")"
    json="\$(jq -n --arg nwo "\$repo_name" --arg login "\$owner" '{nameWithOwner: \$nwo, owner: {login: \$login}}')"
    apply_jq "\$json" "\$jq_expr"
    ;;

  pr:list)
    base_arg=""
    head_arg=""
    label_arg=""
    for ((i = 2; i < \${#args[@]}; i++)); do
      case "\${args[\$i]}" in
        --base) base_arg="\${args[\$((i + 1))]:-}" ;;
        --head) head_arg="\${args[\$((i + 1))]:-}" ;;
        --label) label_arg="\${args[\$((i + 1))]:-}" ;;
      esac
    done
    if [[ -n "\$head_arg" ]]; then
      if [[ -f "\$MT_FIX/train-pr" ]]; then
        tnum="\$(cat "\$MT_FIX/train-pr")"
        json="\$(jq -n --argjson n "\$tnum" '[{number: \$n}]')"
      else
        json='[]'
      fi
      apply_jq "\$json" "\$jq_expr"
    elif [[ -n "\$label_arg" ]]; then
      json="\$(jq --arg b "\$base_arg" --arg l "\$label_arg" '
        [ .[] | select((.baseRefName // "main") == \$b) | select([.labels[]?.name] | index(\$l) != null) ]
      ' "\$MT_FIX/prs.json")"
      apply_jq "\$json" "\$jq_expr"
    else
      json="\$(jq --arg b "\$base_arg" '[ .[] | select((.baseRefName // "main") == \$b) ]' "\$MT_FIX/prs.json")"
      apply_jq "\$json" "\$jq_expr"
    fi
    ;;

  pr:create)
    echo "100" >"\$MT_FIX/train-pr"
    echo "https://github.com/alisonjenkins/sandbox/pull/100"
    ;;

  pr:view)
    if [[ " \$* " == *" --json comments "* ]]; then
      json="\$(jq -Rs '{comments: (split("\u0000") | map(select(. != "") | {body: .}))}' "\$MT_FIX/comments-\$3" 2>/dev/null || echo '{"comments": []}')"
      apply_jq "\$json" "\$jq_expr"
      exit 0
    fi
    target="\${3:-}"
    if [[ "\$target" == "--json" || -z "\$target" ]]; then
      tnum="\$(cat "\$MT_FIX/train-pr" 2>/dev/null || echo 100)"
    elif [[ "\$target" =~ ^[0-9]+$ ]]; then
      tnum="\$target"
    else
      tnum="\$(cat "\$MT_FIX/train-pr" 2>/dev/null || echo 100)"
    fi
    json="\$(jq -n --argjson n "\$tnum" --arg u "https://github.com/alisonjenkins/sandbox/pull/\$tnum" '{number: \$n, url: \$u}')"
    apply_jq "\$json" "\$jq_expr"
    ;;

  pr:edit)
    num="\${3:-}"
    if [[ "\$num" =~ ^[0-9]+$ && -f "\$MT_FIX/prs.json" ]]; then
      for ((i = 3; i < \${#args[@]}; i++)); do
        case "\${args[\$i]}" in
          --add-label)
            lbl="\${args[\$((i + 1))]:-}"
            tmp="\$(jq --argjson n "\$num" --arg l "\$lbl" '
              map(if .number == \$n then .labels = ((.labels // []) + [{name: \$l}]) else . end)
            ' "\$MT_FIX/prs.json")"
            printf '%s\n' "\$tmp" >"\$MT_FIX/prs.json"
            ;;
          --remove-label)
            lbl="\${args[\$((i + 1))]:-}"
            tmp="\$(jq --argjson n "\$num" --arg l "\$lbl" '
              map(if .number == \$n then .labels = [(.labels // [])[] | select(.name != \$l)] else . end)
            ' "\$MT_FIX/prs.json")"
            printf '%s\n' "\$tmp" >"\$MT_FIX/prs.json"
            ;;
          --base)
            new_base="\${args[\$((i + 1))]:-}"
            if [[ ! -f "\$MT_FIX/retarget-noop" ]]; then
              tmp="\$(jq --argjson n "\$num" --arg b "\$new_base" '
                map(if .number == \$n then .baseRefName = \$b else . end)
              ' "\$MT_FIX/prs.json")"
              printf '%s\n' "\$tmp" >"\$MT_FIX/prs.json"
            fi
            ;;
        esac
      done
    fi
    ;;

  pr:comment)
    if [[ -f "\$MT_FIX/comment-403" && "\${5:-}" == "<!-- merge-train-skip"* ]]; then
      echo "HTTP 403: Resource not accessible (https://api.github.com/graphql)" >&2
      exit 1
    fi
    printf '%s\0' "\${5:-}" >>"\$MT_FIX/comments-\$3"
    # Mimics GitHub's "delete head branch on merge" setting.
    if [[ -f "\$MT_FIX/auto-delete-branches" && "\${5:-}" == "Merged in train"* ]]; then
      gone="\$(jq -r --argjson n "\$3" '.[] | select(.number == \$n) | .headRefName' "\$MT_FIX/prs.json")"
      git -C "\$MT_ORIGIN" update-ref -d "refs/heads/\$gone"
    fi
    ;;

  api:*)
    # REST lookups made by merge-train-gate.sh, answered from prs.json:
    # .user, .labelActor, .reviews and .commits (see make_pr).
    endpoint="\${*: -1}"
    gate_re='^repos/[{]owner[}]/[{]repo[}]/(pulls|issues)/([0-9]+)(/(events|commits|reviews))?\$'
    if [[ "\$endpoint" =~ \$gate_re ]]; then
      n="\${BASH_REMATCH[2]}"
      what="\${BASH_REMATCH[4]:-pull}"
      if [[ -f "\$MT_FIX/gate-404" ]]; then
        echo "HTTP 404: Not Found (https://api.github.com/\$endpoint)" >&2
        exit 1
      fi
      pr="\$(jq --argjson n "\$n" '.[] | select(.number == \$n)' "\$MT_FIX/prs.json")"
      case "\$what" in
        pull) jq '{number, user, head: {sha: .headRefOid}}' <<<"\$pr" ;;
        events) jq '[{event: "labeled", label: {name: "queue:ready"}, actor: .labelActor}]' <<<"\$pr" ;;
        reviews) jq '.reviews' <<<"\$pr" ;;
        commits) jq '.commits' <<<"\$pr" ;;
      esac
      exit 0
    fi
    endpoint="\${2:-}"
    sha="\${endpoint#*commits/}"
    sha="\${sha%/check-runs*}"

    train_sha="\$(git -C "\$MT_ORIGIN" rev-parse --verify -q refs/heads/queue/train 2>/dev/null || true)"
    is_train=false
    if [[ -n "\$train_sha" && "\$sha" == "\$train_sha" ]]; then
      is_train=true
    fi

    # late-prs.json: PRs labelled queue:ready while the first train's CI
    # runs. They join the queue the first time the train's checks are read.
    if \$is_train && [[ -f "\$MT_FIX/late-prs.json" ]]; then
      jq -s '.[0] + .[1]' "\$MT_FIX/prs.json" "\$MT_FIX/late-prs.json" >"\$MT_FIX/prs.json.new"
      mv "\$MT_FIX/prs.json.new" "\$MT_FIX/prs.json"
      rm -f "\$MT_FIX/late-prs.json"
    fi

    if \$is_train && [[ -f "\$MT_FIX/move-main-once" ]]; then
      rm -f "\$MT_FIX/move-main-once"
      side="\$BATS_TEST_TMPDIR/side-clone"
      rm -rf "\$side"
      git clone -q -b main "\$MT_ORIGIN" "\$side"
      git -C "\$side" config user.email "side@example.com"
      git -C "\$side" config user.name "Side User"
      git -C "\$side" config commit.gpgsign false
      echo "moved-main" >"\$side/moved-main.txt"
      git -C "\$side" add moved-main.txt
      git -C "\$side" commit -q -m "advance main during CI"
      git -C "\$side" push -q origin main
      # move-main-result: what the train's CI shows at the moment main moves
      # (pending or failure); without it the train's checks pass as before.
      if [[ -f "\$MT_FIX/move-main-result" ]]; then
        echo "\$sha \$(cat "\$MT_FIX/move-main-result")" >>"\$MT_FIX/forced-results"
      fi
    fi

    forced=""
    if [[ -f "\$MT_FIX/forced-results" ]]; then
      forced="\$(awk -v s="\$sha" '\$1 == s { print \$2 }' "\$MT_FIX/forced-results" | tail -1)"
    fi
    if [[ "\$forced" == "pending" ]]; then
      json='{"total_count": 1, "check_runs": [{"id": 4, "name": "ci", "status": "in_progress", "conclusion": null}]}'
      apply_jq "\$json" "\$jq_expr"
      exit 0
    elif [[ -n "\$forced" ]]; then
      json="\$(jq -n --arg c "\$forced" '{"total_count": 1, "check_runs": [{"id": 4, "name": "ci", "status": "completed", "conclusion": \$c}]}')"
      apply_jq "\$json" "\$jq_expr"
      exit 0
    fi

    # train-hijack-count: someone presses "Update branch" on the train PR N
    # times. Each press puts a commit on queue/train and cancels the CI of
    # the train the script pushed.
    if \$is_train && [[ -f "\$MT_FIX/train-hijack-count" ]]; then
      left="\$(cat "\$MT_FIX/train-hijack-count")"
      if ((left > 0)); then
        echo "\$((left - 1))" >"\$MT_FIX/train-hijack-count"
        echo "\$sha" >>"\$MT_FIX/cancelled-shas"
        hj="\$BATS_TEST_TMPDIR/hijack-clone"
        rm -rf "\$hj"
        git clone -q -b queue/train "\$MT_ORIGIN" "\$hj"
        git -C "\$hj" -c user.email=web@example.com -c user.name=web -c commit.gpgsign=false \
          commit -q --allow-empty -m "Merge branch 'main' into queue/train"
        git -C "\$hj" push -q origin queue/train
      fi
    fi
    # Cancelled while the hijack commit sits on top of it. A rebuild run in
    # the same second can recreate the same sha; once it is the tip again,
    # its CI runs afresh. (In real runs minutes pass, so the sha differs.)
    train_now="\$(git -C "\$MT_ORIGIN" rev-parse --verify -q refs/heads/queue/train 2>/dev/null || true)"
    if [[ "\$sha" != "\$train_now" && -f "\$MT_FIX/cancelled-shas" ]] && grep -qxF "\$sha" "\$MT_FIX/cancelled-shas"; then
      json='{"total_count": 1, "check_runs": [{"id": 3, "name": "ci", "status": "completed", "conclusion": "cancelled"}]}'
      apply_jq "\$json" "\$jq_expr"
      exit 0
    fi

    if [[ -f "\$MT_FIX/no-checks" ]] || ( \$is_train && [[ -f "\$MT_FIX/train-no-checks" ]] ); then
      json='{"total_count": 0, "check_runs": []}'
      apply_jq "\$json" "\$jq_expr"
      exit 0
    fi

    if [[ -f "\$MT_FIX/pending-forever" ]] || ( \$is_train && [[ -f "\$MT_FIX/train-pending-forever" ]] ); then
      json='{"total_count": 1, "check_runs": [{"name": "ci", "status": "in_progress", "conclusion": null}]}'
      apply_jq "\$json" "\$jq_expr"
      exit 0
    fi

    tree_files="\$(git -C "\$MT_ORIGIN" ls-tree -r --name-only "\$sha" 2>/dev/null || git -C "\$MT_REPO" ls-tree -r --name-only "\$sha" 2>/dev/null || true)"
    conclusion="success"

    if [[ -f "\$MT_FIX/bad-files" ]]; then
      while IFS= read -r bf; do
        [[ -z "\$bf" ]] && continue
        if grep -qxF "\$bf" <<<"\$tree_files"; then
          conclusion="failure"
          break
        fi
      done <"\$MT_FIX/bad-files"
    fi

    if [[ "\$conclusion" == "success" && -f "\$MT_FIX/bad-pairs" ]]; then
      while IFS=' ' read -r f1 f2; do
        [[ -z "\$f1" || -z "\$f2" ]] && continue
        if grep -qxF "\$f1" <<<"\$tree_files" && grep -qxF "\$f2" <<<"\$tree_files"; then
          conclusion="failure"
          break
        fi
      done <"\$MT_FIX/bad-pairs"
    fi

    if [[ "\$conclusion" == "success" && -f "\$MT_FIX/conclusion" ]]; then
      conclusion="\$(cat "\$MT_FIX/conclusion")"
    fi

    json="\$(jq -n --arg c "\$conclusion" '{"total_count": 1, "check_runs": [{"id": 2, "name": "ci", "status": "completed", "conclusion": \$c}]}')"
    if [[ -f "\$MT_FIX/superseded-cancel" ]]; then
      # An older run of the same check, cancelled by workflow concurrency
      # when a retarget or push started the run above.
      json="\$(jq '.total_count = 2 | .check_runs = [{"id": 1, "name": "ci", "status": "completed", "conclusion": "cancelled"}] + .check_runs' <<<"\$json")"
    fi
    apply_jq "\$json" "\$jq_expr"
    ;;

  run:list)
    json='[{"databaseId": 555, "conclusion": "failure"}]'
    apply_jq "\$json" "\$jq_expr"
    ;;

  run:rerun)
    ;;

  *)
    echo "mt-fake gh: unknown args: \$*" >&2
    exit 2
    ;;
esac
EOF
  chmod +x "$mt_fake/gh"
  export PATH="$mt_fake:$PATH"

  export QUEUE_WORKTREE="$MT_REPO"
  export QUEUE_REMOTE="origin"
  export QUEUE_BASE="main"
  export QUEUE_BATCH_MAX=8
  export QUEUE_ALLOWED_REPOS="alisonjenkins/sandbox"
  export QUEUE_POLL_INTERVAL=0
  export QUEUE_CHECKS_REGISTER_TIMEOUT=0
  export QUEUE_CI_TIMEOUT=0
  export QUEUE_MAX_REBUILDS=3
}

make_pr() {
  local num="$1" branch="$2" file="$3"
  local content="${4:-content-$num}"
  local author="${5:-alisonjenkins}"
  local is_draft="${6:-false}"
  local is_cross="${7:-false}"
  local extra_label="${8:-}"
  local base_branch="${9:-main}"

  git -C "$MT_REPO" checkout -q -B "$branch" "origin/$base_branch"
  printf '%s\n' "$content" >"$MT_REPO/$file"
  git -C "$MT_REPO" add "$file"
  git -C "$MT_REPO" commit -q -m "PR $num: add $file"
  git -C "$MT_REPO" push -q -u origin "$branch"
  local head_oid
  head_oid="$(git -C "$MT_REPO" rev-parse HEAD)"
  git -C "$MT_REPO" checkout -q main

  local tmp
  tmp="$(jq \
    --argjson num "$num" \
    --arg title "PR $num" \
    --arg branch "$branch" \
    --arg oid "$head_oid" \
    --arg author "$author" \
    --argjson draft "$is_draft" \
    --argjson cross "$is_cross" \
    --arg extra "$extra_label" \
    --arg base "$base_branch" \
    --argjson owner_user '{"login": "alisonjenkins", "id": 1176328, "type": "User"}' '
    . + [{
      number: $num,
      title: $title,
      headRefName: $branch,
      headRefOid: $oid,
      baseRefName: $base,
      isDraft: $draft,
      isCrossRepository: $cross,
      author: {login: $author, is_bot: ($author | endswith("[bot]"))},
      user: (if $author == "alisonjenkins" then $owner_user
             elif $author == "renovate[bot]" then {login: $author, id: 29139614, type: "Bot"}
             elif ($author | endswith("[bot]")) then {login: $author, id: 1000, type: "Bot"}
             else {login: $author, id: 4242, type: "User"} end),
      labelActor: $owner_user,
      reviews: [],
      labels: ([{name: "queue:ready"}] + (if $extra != "" then [{name: $extra}] else [] end))
    }]
    | (.[-1] |= (.commits = [{sha: $oid, author: .user}]))
  ' "$MT_FIX/prs.json")"
  printf '%s\n' "$tmp" >"$MT_FIX/prs.json"
}

origin_sha() {
  local ref="$1"
  local out
  out="$(git -C "$MT_ORIGIN" rev-parse --verify -q "$ref" 2>/dev/null || true)"
  printf '%s' "$out"
}

@test "1. usage: extra arg prints usage and exits 2" {
  run bash "$script" --bogus
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage:"* ]]
}

@test "2. empty QUEUE_ALLOWED_REPOS exits 1 without mutating origin or calling pr edit/comment" {
  make_pr 1 feat-1 a.txt
  before="$(origin_sha refs/heads/main)"
  export QUEUE_ALLOWED_REPOS=""

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: QUEUE_ALLOWED_REPOS is empty; refusing to run"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
  ! grep -E '^gh pr (edit|comment|create)' "$MT_FIX/calls.log"
}

@test "3. repo not in allowlist exits 1 and mutates nothing" {
  make_pr 1 feat-1 a.txt
  before="$(origin_sha refs/heads/main)"
  export QUEUE_ALLOWED_REPOS="alisonjenkins/other-repo"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error:"* ]]
  [[ "$output" == *"alisonjenkins/sandbox"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
  ! grep -E '^gh pr (edit|comment|create)' "$MT_FIX/calls.log"
}

@test "4. owner not alisonjenkins exits 1 and mutates nothing" {
  make_pr 1 feat-1 a.txt
  before="$(origin_sha refs/heads/main)"
  echo "someoneelse" >"$MT_FIX/owner"
  echo "someoneelse/sandbox" >"$MT_FIX/repo"
  export QUEUE_ALLOWED_REPOS="someoneelse/sandbox"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error:"* ]]
  [[ "$output" == *"someoneelse"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
  ! grep -E '^gh pr (edit|comment|create)' "$MT_FIX/calls.log"
}

@test "5. lock held exits 0 and mutates nothing" {
  make_pr 1 feat-1 a.txt
  before="$(origin_sha refs/heads/main)"
  lock_path="$(git -C "$MT_REPO" rev-parse --git-common-dir)/merge-train.lock"

  (
    exec {fd}>"$lock_path"
    flock "$fd"
    run bash "$script"
    [ "$status" -eq 0 ]
    [[ "$output" == *"another run holds the lock; exiting"* ]]
  )
  [ "$(origin_sha refs/heads/main)" = "$before" ]
  ! grep -E '^gh pr (edit|comment|create)' "$MT_FIX/calls.log"
}

@test "6. no queued PRs logs nothing to land and leaves main unchanged" {
  before="$(origin_sha refs/heads/main)"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to land"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
}

@test "7. three green PRs land in one train as merge commits and branches are cleaned up" {
  make_pr 1 feat-1 f1.txt
  make_pr 2 feat-2 f2.txt
  make_pr 3 feat-3 f3.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  sha3="$(jq -r '.[] | select(.number==3) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha3" "$main_tip"

  # main's tip is a merge commit (has 2 parents)
  parents="$(git -C "$MT_ORIGIN" rev-list --parents -n 1 "$main_tip")"
  [ "$(wc -w <<<"$parents")" -eq 3 ]

  # only one train PR created
  [ "$(grep -c '^gh pr create ' "$MT_FIX/calls.log")" -eq 1 ]

  for n in 1 2 3; do
    grep -q "^gh pr comment $n --body Merged in train #100" "$MT_FIX/calls.log"
    grep -q "^gh pr edit $n --remove-label queue:ready" "$MT_FIX/calls.log"
  done

  [ -z "$(origin_sha refs/heads/feat-1)" ]
  [ -z "$(origin_sha refs/heads/feat-2)" ]
  [ -z "$(origin_sha refs/heads/feat-3)" ]
  [ -z "$(origin_sha refs/heads/queue/train)" ]
}

@test "8. PRs with queue:hold, queue:conflict, or queue:failed labels are excluded" {
  make_pr 1 feat-hold f1.txt "c1" "alisonjenkins" false false "queue:hold"
  make_pr 2 feat-conflict f2.txt "c2" "alisonjenkins" false false "queue:conflict"
  make_pr 3 feat-failed f3.txt "c3" "alisonjenkins" false false "queue:failed"
  make_pr 4 feat-ok f4.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  sha3="$(jq -r '.[] | select(.number==3) | .headRefOid' "$MT_FIX/prs.json")"
  sha4="$(jq -r '.[] | select(.number==4) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha4" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha3" "$main_tip"
}

@test "9. draft, cross-repo, unapproved non-owner and other-bot PRs skipped; renovate[bot] PR included" {
  make_pr 1 feat-draft f1.txt "c1" "alisonjenkins" true false
  make_pr 2 feat-cross f2.txt "c2" "alisonjenkins" false true
  make_pr 3 feat-stranger f3.txt "c3" "mallory" false false
  make_pr 4 feat-renovate f4.txt "c4" "renovate[bot]" false false
  make_pr 5 feat-dependabot f5.txt "c5" "dependabot[bot]" false false
  sha5="$(jq -r '.[] | select(.number==5) | .headRefOid' "$MT_FIX/prs.json")"
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  sha3="$(jq -r '.[] | select(.number==3) | .headRefOid' "$MT_FIX/prs.json")"
  sha4="$(jq -r '.[] | select(.number==4) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PR #3: not authorised: no approving review from the repo owner; skipping"* ]]
  [[ "$output" == *"PR #5: not authorised: no approving review from the repo owner; skipping"* ]]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha4" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha3" "$main_tip"
  run git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha5" "$main_tip"
  [ "$status" -eq 1 ]
}

@test "10. PR whose own checks are failing is not picked" {
  echo "bad-own.txt" >"$MT_FIX/bad-files"
  make_pr 1 feat-bad bad-own.txt
  make_pr 2 feat-good good.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
}

@test "11. PR with a fixup! commit is not picked while others land" {
  make_pr 1 feat-fixup f1.txt
  git -C "$MT_REPO" checkout -q feat-fixup
  git -C "$MT_REPO" commit -q --allow-empty --fixup=HEAD
  git -C "$MT_REPO" push -q origin feat-fixup
  fixup_oid="$(git -C "$MT_REPO" rev-parse HEAD)"
  git -C "$MT_REPO" checkout -q main
  tmp="$(jq --arg oid "$fixup_oid" 'map(if .number == 1 then .headRefOid = $oid else . end)' "$MT_FIX/prs.json")"
  printf '%s\n' "$tmp" >"$MT_FIX/prs.json"

  make_pr 2 feat-clean f2.txt
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$fixup_oid" "$main_tip"
}

@test "12. unsigned PR when commit.gpgsign=true is not picked" {
  make_pr 1 feat-unsigned f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"

  git -C "$MT_REPO" config commit.gpgsign true
  git -C "$MT_REPO" config gpg.format ssh
  ssh-keygen -t ed25519 -N "" -f "$BATS_TEST_TMPDIR/key" -q
  git -C "$MT_REPO" config user.signingkey "$BATS_TEST_TMPDIR/key"
  git -C "$MT_REPO" config gpg.ssh.program ssh-keygen

  make_pr 2 feat-signed f2.txt
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
}

@test "13. conflicting second PR is labelled queue:conflict with a comment and first PR lands" {
  make_pr 1 feat-1 shared.txt "line-from-1"
  make_pr 2 feat-2 shared.txt "line-from-2"
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"

  grep -q '^gh pr edit 2 --add-label queue:conflict$' "$MT_FIX/calls.log"
  grep -q '^gh pr comment 2 --body The merge train could not merge this PR into `main` (conflict' "$MT_FIX/calls.log"
}

@test "14. split: incompatible pair causes bisect, good PRs land, culprit gets queue:failed" {
  make_pr 1 feat-1 a.txt
  make_pr 2 feat-2 b.txt
  make_pr 3 feat-3 c.txt
  make_pr 4 feat-4 d.txt
  echo "a.txt c.txt" >"$MT_FIX/bad-pairs"

  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  sha3="$(jq -r '.[] | select(.number==3) | .headRefOid' "$MT_FIX/prs.json")"
  sha4="$(jq -r '.[] | select(.number==4) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"train red; halving to 2"* ]]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha3" "$main_tip"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha4" "$main_tip"

  grep -q '^gh pr edit 3 --add-label queue:failed$' "$MT_FIX/calls.log"
  grep -q '^gh pr comment 3 --body Failed CI alone in merge train #100' "$MT_FIX/calls.log"
}

@test "15. single bad PR among 4 with QUEUE_BATCH_MAX=4 is isolated and labelled queue:failed while others land" {
  export QUEUE_BATCH_MAX=4
  # base.txt is already in main, so any commit with bad3.txt fails when paired with base.txt in bad-pairs,
  # wait: to pass its own check in eligible() and fail in the train, pair bad3.txt with f1.txt (from PR 1).
  make_pr 1 feat-1 f1.txt
  make_pr 2 feat-2 f2.txt
  make_pr 3 feat-3 bad3.txt
  make_pr 4 feat-4 f4.txt
  echo "f1.txt bad3.txt" >"$MT_FIX/bad-pairs"

  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  sha3="$(jq -r '.[] | select(.number==3) | .headRefOid' "$MT_FIX/prs.json")"
  sha4="$(jq -r '.[] | select(.number==4) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha3" "$main_tip"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha4" "$main_tip"

  grep -q '^gh pr edit 3 --add-label queue:failed$' "$MT_FIX/calls.log"
}

@test "16. rerun on first failure: run rerun appears in calls.log before the split" {
  make_pr 1 feat-1 a.txt
  make_pr 2 feat-2 c.txt
  echo "a.txt c.txt" >"$MT_FIX/bad-pairs"

  run bash "$script"
  [ "$status" -eq 0 ]
  grep -q '^gh run rerun 555 --failed$' "$MT_FIX/calls.log"
  [[ "$output" == *"train red; halving to 1"* ]]
}

@test "17. no checks register on train exits 1 without labelling any PR failed or changing main" {
  make_pr 1 feat-1 f1.txt
  touch "$MT_FIX/train-no-checks"
  before="$(origin_sha refs/heads/main)"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: no checks registered on the train"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
  ! grep -q -- '--add-label queue:failed' "$MT_FIX/calls.log"
}

@test "18. main moves during CI triggers rebuild and lands on top of moved main" {
  make_pr 1 feat-1 f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  touch "$MT_FIX/move-main-once"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"rebuilding train (rebuild 1/3)"* ]]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
  tree_files="$(git -C "$MT_ORIGIN" ls-tree -r --name-only "$main_tip")"
  grep -qxF "moved-main.txt" <<<"$tree_files"
  grep -qxF "f1.txt" <<<"$tree_files"

  # The rebuilt train does not post a second "joined" comment.
  [ "$(grep -c '^gh pr comment 1 --body In merge train' "$MT_FIX/calls.log")" -eq 1 ]
}

@test "19. protected main rejecting push exits 1 with gh pr merge --merge fallback and never --rebase warning" {
  make_pr 1 feat-1 f1.txt
  make_pr 2 feat-2 f2.txt

  mkdir -p "$MT_ORIGIN/hooks"
  cat >"$MT_ORIGIN/hooks/pre-receive" <<HOOK
#!$(command -v bash)
while read -r old new ref; do
  if [[ "\$ref" == "refs/heads/main" ]]; then
    echo "remote: protected branch" >&2
    exit 1
  fi
done
HOOK
  chmod +x "$MT_ORIGIN/hooks/pre-receive"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"direct push to main was rejected"* ]]
  [[ "$output" == *"gh pr merge"* ]]
  [[ "$output" == *"--merge"* ]]
  [[ "$output" == *"#1 #2"* ]]
  [[ "$output" == *"never --rebase"* ]]
  ! grep -q 'Merged in train' "$MT_FIX/calls.log"
  grep -q '^gh pr comment 100 --body error: direct push to main was rejected' "$MT_FIX/calls.log"
}

@test "20. child PR based on a member branch is retargeted to main and member branch is kept when child remains" {
  make_pr 1 feat-parent f1.txt
  make_pr 2 feat-child f2.txt "child-content" "alisonjenkins" false false "" "feat-parent"
  # Simulate child PR still remaining open on feat-parent after retarget attempt so branch is kept,
  # OR wait: let's check both retarget call and branch keeping!
  touch "$MT_FIX/retarget-noop"

  run bash "$script"
  [ "$status" -eq 0 ]

  grep -q '^gh pr edit 2 --base main$' "$MT_FIX/calls.log"
  [ -n "$(origin_sha refs/heads/feat-parent)" ]
}

@test "21. --dry-run exits 0 without pushing or calling pr edit/comment/create" {
  make_pr 1 feat-1 f1.txt
  before_main="$(origin_sha refs/heads/main)"
  before_feat="$(origin_sha refs/heads/feat-1)"

  run bash "$script" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"dry-run:"* ]]

  [ "$(origin_sha refs/heads/main)" = "$before_main" ]
  [ "$(origin_sha refs/heads/feat-1)" = "$before_feat" ]
  [ -z "$(origin_sha refs/heads/queue/train)" ]
  ! grep -E '^gh pr (edit|comment|create)' "$MT_FIX/calls.log"
}

@test "22. QUEUE_BATCH_MAX=2 with 3 green PRs runs two trains and lands all three" {
  export QUEUE_BATCH_MAX=2
  make_pr 1 feat-1 f1.txt
  make_pr 2 feat-2 f2.txt
  make_pr 3 feat-3 f3.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  sha3="$(jq -r '.[] | select(.number==3) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha3" "$main_tip"

  grep -q 'In merge train #100 with #1, #2\.' "$MT_FIX/calls.log"
  grep -q 'In merge train #100 with #3\.' "$MT_FIX/calls.log"
}

@test "23. existing train PR is reused without calling pr create" {
  echo "77" >"$MT_FIX/train-pr"
  make_pr 1 feat-1 f1.txt

  run bash "$script"
  [ "$status" -eq 0 ]

  ! grep -q '^gh pr create ' "$MT_FIX/calls.log"
  grep -q '^gh pr edit 77 --title Merge train: #1' "$MT_FIX/calls.log"
  grep -q '^gh pr comment 1 --body Merged in train #77' "$MT_FIX/calls.log"
}

@test "24. uncommitted changes in the worktree exit 1 before any PR is touched" {
  make_pr 1 feat-1 f1.txt
  before="$(origin_sha refs/heads/main)"
  echo "local edit" >>"$MT_REPO/base.txt"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"uncommitted changes"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
  ! grep -q '^gh pr ' "$MT_FIX/calls.log"
}

@test "25. a head branch GitHub already deleted does not stop the clean-up" {
  make_pr 1 feat-1 f1.txt
  make_pr 2 feat-2 f2.txt
  touch "$MT_FIX/auto-delete-branches"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not delete origin/feat-1"* ]]
  grep -q '^gh pr edit 2 --remove-label queue:ready' "$MT_FIX/calls.log"
  [ -z "$(origin_sha refs/heads/queue/train)" ]
}

@test "26. QUEUE_REQUIRED_CHECKS waits for every named check" {
  make_pr 1 feat-1 f1.txt
  before="$(origin_sha refs/heads/main)"

  QUEUE_REQUIRED_CHECKS="ci flake-check" run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"checks state is 'pending'"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]

  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  QUEUE_REQUIRED_CHECKS="ci" run bash "$script"
  [ "$status" -eq 0 ]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$(origin_sha refs/heads/main)"
}

@test "27. a PR whose remote branch moved past headRefOid is skipped" {
  make_pr 1 feat-1 f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  tmp="$(jq 'map(if .number == 1 then .headRefOid = "0000000000000000000000000000000000000001" else . end)' "$MT_FIX/prs.json")"
  printf '%s\n' "$tmp" >"$MT_FIX/prs.json"
  before="$(origin_sha refs/heads/main)"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PR #1: origin/feat-1"*"skipping"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
  ! grep -q '^gh pr \(edit\|comment\)' "$MT_FIX/calls.log"
}

@test "28. with QUEUE_REQUIRED_CHECKS, skipped and neutral pass but cancelled fails" {
  make_pr 1 feat-1 f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  before="$(origin_sha refs/heads/main)"

  echo cancelled >"$MT_FIX/conclusion"
  QUEUE_REQUIRED_CHECKS="ci" run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"checks state is 'failing'"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]

  echo neutral >"$MT_FIX/conclusion"
  QUEUE_REQUIRED_CHECKS="ci" run bash "$script"
  [ "$status" -eq 0 ]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$(origin_sha refs/heads/main)"

  make_pr 2 feat-2 f2.txt
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  echo skipped >"$MT_FIX/conclusion"
  QUEUE_REQUIRED_CHECKS="ci" run bash "$script"
  [ "$status" -eq 0 ]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$(origin_sha refs/heads/main)"
}

@test "29. a green train lands without rerunning any workflow" {
  make_pr 1 feat-1 f1.txt

  run bash "$script"
  [ "$status" -eq 0 ]
  ! grep -q '^gh run' "$MT_FIX/calls.log"
}

@test "30. a missing helper script stops the run instead of skipping every PR as a fixup" {
  make_pr 1 feat-1 f1.txt
  before="$(origin_sha refs/heads/main)"
  lone="$BATS_TEST_TMPDIR/lone"
  mkdir -p "$lone"
  cp "$script" "$lone/merge-train.sh"

  run bash "$lone/merge-train.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: helper script missing or not executable: $lone/merge-train-gate.sh"* ]]
  [[ "$output" != *"skipping"* ]]

  cp "$(dirname "$script")/merge-train-gate.sh" "$lone/"
  run bash "$lone/merge-train.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: helper script missing or not executable: $lone/check-no-fixups.sh"* ]]
  [[ "$output" != *"contains fixup"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
  ! grep -E '^gh pr (edit|comment|create)' "$MT_FIX/calls.log"
}

@test "31. a GitHub 504 on a gh call is retried and the train still lands" {
  export QUEUE_GH_RETRY_DELAY=0
  make_pr 1 feat-1 f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  echo 2 >"$MT_FIX/gh-5xx-count"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"transient GitHub error (attempt 1/"* ]]
  [[ "$output" == *"transient GitHub error (attempt 2/"* ]]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$(origin_sha refs/heads/main)"
}

@test "32. a GitHub 504 that outlasts QUEUE_GH_RETRIES stops the run without landing" {
  export QUEUE_GH_RETRY_DELAY=0 QUEUE_GH_RETRIES=2
  make_pr 1 feat-1 f1.txt
  before="$(origin_sha refs/heads/main)"
  echo 99 >"$MT_FIX/gh-5xx-count"

  run bash "$script"
  [ "$status" -ne 0 ]
  [ "$(grep -c '^gh pr list ' "$MT_FIX/calls.log")" -eq 3 ]
  [[ "$output" == *"504 Gateway Timeout"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
}

@test "33. a non-transient gh failure is not retried" {
  export QUEUE_GH_RETRY_DELAY=0
  make_pr 1 feat-1 f1.txt
  touch "$MT_FIX/gh-404"

  run bash "$script"
  [ "$status" -ne 0 ]
  [ "$(grep -c '^gh pr list ' "$MT_FIX/calls.log")" -eq 1 ]
  [[ "$output" != *"transient GitHub error"* ]]
}

@test "34. a cancelled run superseded by a newer passing run of the same check does not block" {
  touch "$MT_FIX/superseded-cancel"
  make_pr 1 feat-1 f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" != *"checks state is 'failing'"* ]]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$(origin_sha refs/heads/main)"

  make_pr 2 feat-2 f2.txt
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  QUEUE_REQUIRED_CHECKS="ci" run bash "$script"
  [ "$status" -eq 0 ]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$(origin_sha refs/heads/main)"
}

@test "35. a newest run that was cancelled still marks the PR failing" {
  touch "$MT_FIX/superseded-cancel"
  echo cancelled >"$MT_FIX/conclusion"
  make_pr 1 feat-1 f1.txt
  before="$(origin_sha refs/heads/main)"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"checks state is 'failing'"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
}

pr_head_of() { jq -r --argjson n "$1" '.[] | select(.number==$n) | .headRefOid' "$MT_FIX/prs.json"; }

# set_pr <num> <jq update applied to that PR>
set_pr() {
  local tmp
  tmp="$(jq --argjson n "$1" "map(if .number == \$n then $2 else . end)" "$MT_FIX/prs.json")"
  printf '%s\n' "$tmp" >"$MT_FIX/prs.json"
}

owner_review() {
  printf '.reviews = [{id: 1, user: {login: "alisonjenkins", id: 1176328, type: "User"}, state: "APPROVED", commit_id: "%s", submitted_at: "2026-11-30T10:00:00Z"}]' "$1"
}

@test "36. an outsider PR lands once the owner approves its head" {
  make_pr 1 feat-1 f1.txt "c1" "mallory"
  sha1="$(pr_head_of 1)"
  set_pr 1 "$(owner_review "$sha1")"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PR #1: authorised: approved by the repo owner at $sha1"* ]]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$(origin_sha refs/heads/main)"
}

@test "37. an outsider PR approved at an older commit is skipped while others land" {
  old_sha=2222222222222222222222222222222222222222
  make_pr 1 feat-1 f1.txt "c1" "mallory"
  make_pr 2 feat-2 f2.txt
  sha1="$(pr_head_of 1)"
  sha2="$(pr_head_of 2)"
  set_pr 1 "$(owner_review "$old_sha")"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PR #1: not authorised: the repo owner approved $old_sha, not head $sha1; skipping"* ]]
  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  run git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
  [ "$status" -eq 1 ]
}

@test "38. an owner PR labelled by someone else is skipped" {
  make_pr 1 feat-1 f1.txt
  set_pr 1 '.labelActor = {login: "mallory", id: 4242, type: "User"}'
  before="$(origin_sha refs/heads/main)"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PR #1: not authorised: queue:ready was applied by mallory, not the repo owner; skipping"* ]]
  [[ "$output" == *"nothing to land"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
}

@test "39. a failed authorisation lookup skips the PR instead of landing it" {
  make_pr 1 feat-1 f1.txt
  touch "$MT_FIX/gate-404"
  before="$(origin_sha refs/heads/main)"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PR #1: authorisation lookup failed: gh api repos/{owner}/{repo}/pulls/1; skipping"* ]]
  [[ "$output" == *"nothing to land"* ]]
  [ "$(origin_sha refs/heads/main)" = "$before" ]
}

# Signs commits in the sandbox repo with a throwaway SSH key.
enable_sandbox_signing() {
  git -C "$MT_REPO" config commit.gpgsign true
  git -C "$MT_REPO" config gpg.format ssh
  ssh-keygen -t ed25519 -N "" -f "$BATS_TEST_TMPDIR/key" -q
  git -C "$MT_REPO" config user.signingkey "$BATS_TEST_TMPDIR/key"
  git -C "$MT_REPO" config gpg.ssh.program ssh-keygen
}

@test "40. QUEUE_REQUIRE_SIGNED=true skips an unsigned PR even when commit.gpgsign is false" {
  make_pr 1 feat-unsigned f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  enable_sandbox_signing
  make_pr 2 feat-signed f2.txt
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  # Signing stays off for the train's own merge commits.
  git -C "$MT_REPO" config commit.gpgsign false

  QUEUE_REQUIRE_SIGNED=true run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PR #1: contains unsigned commits; skipping"* ]]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
}

@test "41. QUEUE_REQUIRE_SIGNED=false lands an unsigned PR even when commit.gpgsign is true" {
  make_pr 1 feat-unsigned f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  enable_sandbox_signing

  QUEUE_REQUIRE_SIGNED=false run bash "$script"
  [ "$status" -eq 0 ]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$(origin_sha refs/heads/main)"
}

@test "42. an invalid QUEUE_REQUIRE_SIGNED stops the run before any PR is read" {
  make_pr 1 feat-1 f1.txt
  before="$(origin_sha refs/heads/main)"

  QUEUE_REQUIRE_SIGNED=yes run bash "$script"
  [ "$status" -ne 0 ]
  [[ "$output" == *"QUEUE_REQUIRE_SIGNED must be 'true', 'false' or unset, got 'yes'"* ]]
  ! grep -q '^gh pr list ' "$MT_FIX/calls.log"
  [ "$(origin_sha refs/heads/main)" = "$before" ]
}

@test "43. a train whose branch is changed outside it is rebuilt, not blamed on its PR" {
  make_pr 1 feat-1 f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  echo 1 >"$MT_FIX/train-hijack-count"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"queue/train was changed outside the train while CI ran"* ]]
  ! grep -q -- '--add-label queue:failed' "$MT_FIX/calls.log"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$(origin_sha refs/heads/main)"
}

@test "44. a train branch changed outside the train on every attempt stops after QUEUE_MAX_REBUILDS" {
  export QUEUE_MAX_REBUILDS=1
  make_pr 1 feat-1 f1.txt
  before="$(origin_sha refs/heads/main)"
  echo 5 >"$MT_FIX/train-hijack-count"

  run bash "$script"
  [ "$status" -ne 0 ]
  [[ "$output" == *"queue/train was changed outside the train more than QUEUE_MAX_REBUILDS (1) times"* ]]
  ! grep -q -- '--add-label queue:failed' "$MT_FIX/calls.log"
  [ "$(origin_sha refs/heads/main)" = "$before" ]
}

@test "45. the train PR body warns against updating the train branch" {
  make_pr 1 feat-1 f1.txt
  run bash "$script"
  [ "$status" -eq 0 ]
  grep -q 'Do not push to this branch or press "Update branch"' "$MT_FIX/calls.log"
}

@test "46. main moving while the train's CI is still running rebuilds the train at once" {
  make_pr 1 feat-1 f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  touch "$MT_FIX/move-main-once"
  echo pending >"$MT_FIX/move-main-result"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"before train #100 finished CI; its result would be stale, so no PR is blamed"* ]]
  [[ "$output" != *"timed out waiting for checks"* ]]
  ! grep -q -- '--add-label queue:failed' "$MT_FIX/calls.log"

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
  grep -qxF "moved-main.txt" <<<"$(git -C "$MT_ORIGIN" ls-tree -r --name-only "$main_tip")"
}

@test "47. a red train whose base moved is retested on the new main, not blamed on its PR" {
  make_pr 1 feat-1 f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  touch "$MT_FIX/move-main-once"
  echo failure >"$MT_FIX/move-main-result"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"its result would be stale, so no PR is blamed"* ]]
  [[ "$output" != *"rerunning failed workflows"* ]]
  ! grep -q -- '--add-label queue:failed' "$MT_FIX/calls.log"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$(origin_sha refs/heads/main)"
}

@test "48. a train that keeps falling behind stops after QUEUE_MAX_REBUILDS without blaming its PR" {
  export QUEUE_MAX_REBUILDS=0
  make_pr 1 feat-1 f1.txt
  touch "$MT_FIX/move-main-once"
  echo pending >"$MT_FIX/move-main-result"

  run bash "$script"
  [ "$status" -ne 0 ]
  [[ "$output" == *"main moved during CI more than QUEUE_MAX_REBUILDS (0) times; the next run starts a fresh train"* ]]
  ! grep -q -- '--add-label queue:failed' "$MT_FIX/calls.log"
}

skip_notices() {
  grep -c "^gh pr comment $1 --body <!-- merge-train-skip" "$MT_FIX/calls.log" || true
}

sign_new_commits() {
  git -C "$MT_REPO" config commit.gpgsign true
  git -C "$MT_REPO" config gpg.format ssh
  ssh-keygen -t ed25519 -N "" -f "$BATS_TEST_TMPDIR/key" -q
  git -C "$MT_REPO" config user.signingkey "$BATS_TEST_TMPDIR/key"
  git -C "$MT_REPO" config gpg.ssh.program ssh-keygen
}

@test "49. an unsigned PR is told why it is skipped, once per head" {
  make_pr 1 feat-unsigned f1.txt
  sign_new_commits

  run bash "$script"
  [ "$status" -eq 0 ]
  [ "$(skip_notices 1)" -eq 1 ]
  grep -q "unsigned" "$MT_FIX/comments-1"

  run bash "$script"
  [ "$status" -eq 0 ]
  [ "$(skip_notices 1)" -eq 1 ]

  git -C "$MT_REPO" config commit.gpgsign false
  git -C "$MT_REPO" checkout -q feat-unsigned
  git -C "$MT_REPO" commit -q --allow-empty -m "still unsigned"
  git -C "$MT_REPO" push -q origin feat-unsigned
  new_oid="$(git -C "$MT_REPO" rev-parse HEAD)"
  git -C "$MT_REPO" checkout -q main
  git -C "$MT_REPO" config commit.gpgsign true
  tmp="$(jq --arg oid "$new_oid" 'map(if .number == 1 then .headRefOid = $oid | .commits += [{sha: $oid, author: .user}] else . end)' "$MT_FIX/prs.json")"
  printf '%s\n' "$tmp" >"$MT_FIX/prs.json"

  run bash "$script"
  [ "$status" -eq 0 ]
  [ "$(skip_notices 1)" -eq 2 ]
}

@test "50. a PR with a fixup! commit is told why it is skipped" {
  make_pr 1 feat-fixup f1.txt
  git -C "$MT_REPO" checkout -q feat-fixup
  git -C "$MT_REPO" commit -q --allow-empty --fixup=HEAD
  git -C "$MT_REPO" push -q origin feat-fixup
  fixup_oid="$(git -C "$MT_REPO" rev-parse HEAD)"
  git -C "$MT_REPO" checkout -q main
  tmp="$(jq --arg oid "$fixup_oid" 'map(if .number == 1 then .headRefOid = $oid | .commits += [{sha: $oid, author: .user}] else . end)' "$MT_FIX/prs.json")"
  printf '%s\n' "$tmp" >"$MT_FIX/prs.json"

  run bash "$script"
  [ "$status" -eq 0 ]
  [ "$(skip_notices 1)" -eq 1 ]
  grep -q "fixup" "$MT_FIX/comments-1"
}

@test "51. a PR with failing checks is told why; one with pending checks is not" {
  echo "bad-own.txt" >"$MT_FIX/bad-files"
  make_pr 1 feat-bad bad-own.txt
  make_pr 2 feat-pending p.txt
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  echo "$sha2 pending" >"$MT_FIX/forced-results"

  run bash "$script"
  [ "$status" -eq 0 ]
  [ "$(skip_notices 1)" -eq 1 ]
  grep -q "failing" "$MT_FIX/comments-1"
  [ "$(skip_notices 2)" -eq 0 ]
}

@test "52. --dry-run does not comment on a skipped PR" {
  make_pr 1 feat-unsigned f1.txt
  sign_new_commits

  run bash "$script" --dry-run
  [ "$status" -eq 0 ]
  [ "$(skip_notices 1)" -eq 0 ]
}

@test "53. a skip notice that cannot be posted does not stop the train" {
  make_pr 1 feat-unsigned f1.txt
  sign_new_commits
  make_pr 2 feat-signed f2.txt
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  touch "$MT_FIX/comment-403"

  run bash "$script"
  [ "$status" -eq 0 ]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$(origin_sha refs/heads/main)"
}

@test "54. a run that dies on a failed command logs the command and its line" {
  [[ -z "${MERGE_TRAIN_BIN:-}" ]] || skip "bash ERR trap; the Rust binary names the failed command in its error"
  make_pr 1 feat-1 f1.txt
  touch "$MT_FIX/gh-404"

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" =~ merge-train:\ error:\ exit\ 1\ at\ line\ [0-9]+:\ .*gh\ pr\ list ]]
}

@test "55. a skipped PR and a clean exit log no error line" {
  echo "bad-own.txt" >"$MT_FIX/bad-files"
  make_pr 1 feat-bad bad-own.txt

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" != *"error: exit"* ]]
}

# make_late_pr <make_pr args...>: like make_pr, but the PR only becomes
# ready once the first train's CI is running.
make_late_pr() {
  make_pr "$@"
  jq '[.[-1]]' "$MT_FIX/prs.json" >"$MT_FIX/late-prs.json"
  jq '.[:-1]' "$MT_FIX/prs.json" >"$MT_FIX/prs.json.new"
  mv "$MT_FIX/prs.json.new" "$MT_FIX/prs.json"
}

@test "56. a PR that becomes ready during a train's CI boards the next train in the same run" {
  make_pr 1 feat-1 f1.txt
  make_late_pr 2 feat-2 f2.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  sha2="$(jq -r '.[0].headRefOid' "$MT_FIX/late-prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]

  main_tip="$(origin_sha refs/heads/main)"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$main_tip"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$main_tip"
  grep -q 'In merge train #100 with #1\.' "$MT_FIX/calls.log"
  grep -q 'In merge train #100 with #2\.' "$MT_FIX/calls.log"
  [[ "$output" == *"reading the queue again"* ]]
  [[ "$output" == *"nothing more to land"* ]]
  # PR 1 is on main by then, so the second pass does not land it again.
  [ "$(grep -c '^gh pr comment 1 --body Merged in train' "$MT_FIX/calls.log")" -eq 1 ]
}

@test "57. QUEUE_MAX_PASSES=1 leaves a late PR for the next run" {
  export QUEUE_MAX_PASSES=1
  make_pr 1 feat-1 f1.txt
  make_late_pr 2 feat-2 f2.txt
  sha2="$(jq -r '.[0].headRefOid' "$MT_FIX/late-prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"the next run picks up anything left"* ]]
  run ! git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$(origin_sha refs/heads/main)"

  run bash "$script"
  [ "$status" -eq 0 ]
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$(origin_sha refs/heads/main)"
}

@test "58. a run whose only pass lands nothing does not read the queue again" {
  # PR 1 edits base.txt, and so does main after it branched: a conflict.
  make_pr 1 feat-1 base.txt "pr side"
  echo "main side" >"$MT_REPO/base.txt"
  git -C "$MT_REPO" commit -q -am "main edits base.txt"
  git -C "$MT_REPO" push -q origin main

  run bash "$script"
  [ "$status" -eq 0 ]
  grep -q "^gh pr edit 1 --add-label queue:conflict" "$MT_FIX/calls.log"
  [[ "$output" != *"reading the queue again"* ]]
  [ "$(grep -c '^gh pr list --base main --state open --label queue:ready' "$MT_FIX/calls.log")" -eq 1 ]
}

@test "60. a ready PR whose head is already on main is skipped, not landed again" {
  # Landed earlier (by an earlier pass, or by hand) but GitHub has not yet
  # closed it or dropped its label, and its branch is still there.
  make_pr 1 feat-1 f1.txt
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"
  git -C "$MT_REPO" push -q origin "$sha1:refs/heads/main"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PR #1: $sha1 is already on main; skipping"* ]]
  [[ "$output" == *"nothing to land"* ]]
  run ! grep -q '^gh pr comment 1' "$MT_FIX/calls.log"
}

@test "59. an invalid QUEUE_MAX_PASSES stops the run before any PR is read" {
  export QUEUE_MAX_PASSES=0
  make_pr 1 feat-1 f1.txt

  run bash "$script"
  [ "$status" -eq 1 ]
  [[ "$output" == *"QUEUE_MAX_PASSES must be a positive number"* ]]
  run ! grep -q '^gh pr list' "$MT_FIX/calls.log"
}

@test "61. a PR that clashes only with a PR ahead of it waits for the next train, then conflicts on the new main" {
  make_pr 1 feat-1 shared.txt "line-from-1"
  make_pr 2 feat-2 shared.txt "line-from-2"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PR #2: conflicts with a PR ahead of it in this train but not with main; leaving it queued for the next train"* ]]
  [[ "$output" == *"PR #2: merge conflict with main; labelling queue:conflict"* ]]

  # The label comes only once PR 1 is on main: the first train built without PR 2.
  landed_line="$(grep -n '^gh pr comment 1 --body Merged in train' "$MT_FIX/calls.log" | head -1 | cut -d: -f1)"
  label_line="$(grep -n '^gh pr edit 2 --add-label queue:conflict$' "$MT_FIX/calls.log" | head -1 | cut -d: -f1)"
  [ -n "$landed_line" ]
  [ -n "$label_line" ]
  [ "$landed_line" -lt "$label_line" ]
}

@test "62. a red train that left a clashing PR out does not label it conflicted before the PR ahead of it lands" {
  export QUEUE_BATCH_MAX=4
  make_pr 1 feat-1 shared.txt "line-from-1"
  make_pr 2 feat-2 shared.txt "line-from-2"
  make_pr 3 feat-3 other.txt
  # PR 3 passes its own checks but fails in any train that holds PR 1 with it.
  echo "shared.txt other.txt" >"$MT_FIX/bad-pairs"
  sha1="$(jq -r '.[] | select(.number==1) | .headRefOid' "$MT_FIX/prs.json")"

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PR #2: conflicts with a PR ahead of it in this train but not with main"* ]]
  [[ "$output" == *"train red; halving"* ]]

  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha1" "$(origin_sha refs/heads/main)"
  grep -q '^gh pr edit 3 --add-label queue:failed$' "$MT_FIX/calls.log"
  landed_line="$(grep -n '^gh pr comment 1 --body Merged in train' "$MT_FIX/calls.log" | head -1 | cut -d: -f1)"
  label_line="$(grep -n '^gh pr edit 2 --add-label queue:conflict$' "$MT_FIX/calls.log" | head -1 | cut -d: -f1)"
  [ "$landed_line" -lt "$label_line" ]
}

@test "63. a PR that conflicts with main itself is labelled at once and the comment names the files" {
  printf 'base-version\n' >"$MT_REPO/shared.txt"
  git -C "$MT_REPO" add shared.txt
  git -C "$MT_REPO" commit -q -m "add shared.txt"
  git -C "$MT_REPO" push -q origin main
  make_pr 1 feat-1 shared.txt "line-from-1"
  printf 'changed-on-main\n' >"$MT_REPO/shared.txt"
  git -C "$MT_REPO" commit -q -am "change shared.txt on main"
  git -C "$MT_REPO" push -q origin main
  make_pr 2 feat-2 other.txt

  run bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" != *"leaving it queued for the next train"* ]]

  grep -q '^gh pr edit 1 --add-label queue:conflict$' "$MT_FIX/calls.log"
  grep -q '^gh pr comment 1 --body The merge train could not merge this PR into `main` (conflict in: `shared.txt`)\. Merge `main` into it' "$MT_FIX/calls.log"
  sha2="$(jq -r '.[] | select(.number==2) | .headRefOid' "$MT_FIX/prs.json")"
  git -C "$MT_ORIGIN" merge-base --is-ancestor "$sha2" "$(origin_sha refs/heads/main)"
}
