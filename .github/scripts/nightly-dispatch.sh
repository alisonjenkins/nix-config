#!/usr/bin/env bash
# Starts the nightly flake update (update.yaml) with a workflow_dispatch.
# Run at 02:00 UK time by the nightly-update-trigger systemd timer on the home
# builder (modules/nightly-update-trigger): GitHub's own cron started the
# 02:00 run 7-10 hours late, outside the 00:30-05:30 cheap-power window the
# home runners are kept to.
#
# It authenticates as a dispatch-only GitHub App (permission "Actions: read
# and write", nothing else): it signs a JWT with the App's private key, asks
# for an installation token limited to REPO and actions: write (valid for an
# hour), starts the workflow with it, then revokes the token.
#
# Environment:
#   APP_ID      the App's ID (or client ID), from its settings page
#   KEY_FILE    the App's private key (PEM)
#   REPO        owner/repo (default alisonjenkins/nix-config)
#   WORKFLOW    workflow file name (default update.yaml)
#   REF         branch to run on (default main)
#   API_URL     GitHub API base (default https://api.github.com; tests override)
#
# Exit status: 0 dispatched, 1 GitHub refused (the message says why), 2 could
# not run. A missed night is also reported by update-shepherd.yaml.
set -euo pipefail

: "${APP_ID:?APP_ID (the dispatch App ID) is not set}"
: "${KEY_FILE:?KEY_FILE (path to the dispatch App private key) is not set}"
REPO="${REPO:-alisonjenkins/nix-config}"
WORKFLOW="${WORKFLOW:-update.yaml}"
REF="${REF:-main}"
API_URL="${API_URL:-https://api.github.com}"

say() { echo "nightly-dispatch: $*" >&2; }

if [ ! -r "$KEY_FILE" ] || [ ! -s "$KEY_FILE" ]; then
  say "cannot read the App private key $KEY_FILE (missing or empty)"
  exit 2
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# GitHub allows at most 10 minutes; iat is set back 60s for clock skew.
now="$(date +%s)"
unsigned="$(printf '{"alg":"RS256","typ":"JWT"}' | b64url).$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' \
  "$((now - 60))" "$((now + 540))" "$APP_ID" | b64url)"
if ! sig="$(printf '%s' "$unsigned" | openssl dgst -sha256 -sign "$KEY_FILE" -binary 2>"$work/err" | b64url)" \
    || [ -z "$sig" ]; then
  say "could not sign with $KEY_FILE; is it the App's PEM private key? ($(head -c 300 "$work/err"))"
  exit 2
fi
jwt="$unsigned.$sig"

# api METHOD PATH CREDENTIAL [JSON]: prints the HTTP status, body in
# $work/body. The credential goes in through a config on stdin, never argv.
api() {
  local data=()
  if [ -n "${4:-}" ]; then data=(--data "$4"); fi
  printf 'header = "Authorization: Bearer %s"\n' "$3" | curl --silent --show-error \
    --max-time 60 --retry 3 --retry-delay 10 --retry-all-errors \
    --config - \
    --header "Accept: application/vnd.github+json" \
    --header "X-GitHub-Api-Version: 2022-11-28" \
    --output "$work/body" --write-out '%{http_code}' \
    --request "$1" "${data[@]}" "$API_URL$2"
}

# refused STEP STATUS HINT: report a refusal and exit 1.
refused() {
  say "$1: GitHub answered HTTP $2: $3"
  if [ -s "$work/body" ]; then say "response: $(head -c 500 "$work/body")"; fi
  exit 1
}

unreachable() { say "could not reach $API_URL (curl failed, see above)"; exit 2; }

# 1. Which installation of the App covers REPO.
status="$(api GET "/repos/$REPO/installation" "$jwt")" || unreachable
case "$status" in
  200) installation="$(jq -r '.id // empty' "$work/body")" ;;
  401) refused "App login" "$status" "APP_ID ($APP_ID) does not match the private key, or the key was revoked" ;;
  404) refused "App login" "$status" "the App is not installed on $REPO; install it from the App's settings page" ;;
  *) refused "App login" "$status" "unexpected response" ;;
esac
if [ -z "$installation" ]; then refused "App login" "$status" "no installation id in the answer"; fi

# 2. A token for REPO only, with actions: write only, whatever else the App holds.
status="$(api POST "/app/installations/$installation/access_tokens" "$jwt" \
  "{\"repositories\":[\"${REPO#*/}\"],\"permissions\":{\"actions\":\"write\"}}")" || unreachable
case "$status" in
  201) token="$(jq -r '.token // empty' "$work/body")" ;;
  422) refused "token" "$status" "the App does not have \"Actions: read and write\"; set it in the App's permissions and accept the change on the installation" ;;
  *) refused "token" "$status" "unexpected response" ;;
esac
if [ -z "$token" ]; then refused "token" "$status" "no token in the answer"; fi
# Revoke it on the way out; it would expire within the hour anyway.
trap 'api DELETE /installation/token "$token" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT

# 3. Start the workflow.
status="$(api POST "/repos/$REPO/actions/workflows/$WORKFLOW/dispatches" "$token" "{\"ref\":\"$REF\"}")" || unreachable
case "$status" in
  204)
    echo "nightly-dispatch: started $WORKFLOW on $REPO@$REF"
    exit 0
    ;;
  403) refused "dispatch" "$status" "the token lacks \"Actions: read and write\" on $REPO, or the workflow is disabled" ;;
  404) refused "dispatch" "$status" "$REPO or .github/workflows/$WORKFLOW was not found" ;;
  422) refused "dispatch" "$status" "does $WORKFLOW still have a workflow_dispatch trigger, and does branch $REF exist?" ;;
  *) refused "dispatch" "$status" "unexpected response" ;;
esac
