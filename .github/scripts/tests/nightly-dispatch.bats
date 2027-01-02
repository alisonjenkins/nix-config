#!/usr/bin/env bats
# Tests for .github/scripts/nightly-dispatch.sh. `curl` is a stub on PATH: it
# logs each call (method, URL, data, the Authorization header from its stdin
# config, and its argv) and answers by URL from STUB_* variables. openssl is
# real, with a throwaway key, so the JWT signature is checked too.
#
# Run from repo root:
#   nix run nixpkgs#bats -- .github/scripts/tests/nightly-dispatch.bats

SCRIPT="${BATS_TEST_DIRNAME}/../nightly-dispatch.sh"

setup() {
  WORK="$(mktemp -d)"
  mkdir -p "$WORK/bin"
  cat >"$WORK/bin/curl" <<EOF
#!$BASH
[ -z "\${STUB_CURL_FAIL:-}" ] || { echo "curl: (6) Could not resolve host" >&2; exit 6; }
auth="\$(sed -n 's/^header = "Authorization: Bearer \(.*\)"\$/\1/p')"
out="" method="" data="" url="" prev=""
for a in "\$@"; do
  case "\$prev" in
    --output) out="\$a" ;;
    --request) method="\$a" ;;
    --data) data="\$a" ;;
  esac
  prev="\$a"
  url="\$a"
done
printf '%s %s %s\n' "\$method" "\$url" "\$data" >>"\$WORK/calls"
printf '%s\n' "\$auth" >>"\$WORK/auths"
printf '%s\n' "\$@" >>"\$WORK/argv"
case "\$method \$url" in
  "GET "*/installation) code="\${STUB_INST_STATUS:-200}" body='{"id":4242}' ;;
  "POST "*/access_tokens) code="\${STUB_TOKEN_STATUS:-201}" body='{"token":"ghs_installtoken"}' ;;
  "POST "*/dispatches) code="\${STUB_DISPATCH_STATUS:-204}" body="\${STUB_BODY:-}" ;;
  "DELETE "*/installation/token) code=204 body="" ;;
  *) code=599 body="" ;;
esac
[ "\$code" -lt 300 ] || body="\${STUB_BODY:-\$body}"
printf '%s' "\$body" >"\$out"
printf '%s' "\$code"
EOF
  chmod +x "$WORK/bin/curl"
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$WORK/key.pem" 2>/dev/null
  openssl pkey -in "$WORK/key.pem" -pubout -out "$WORK/pub.pem" 2>/dev/null
  export PATH="$WORK/bin:$PATH" WORK APP_ID=123456 KEY_FILE="$WORK/key.pem"
}

teardown() {
  rm -rf "$WORK"
}

b64url_decode() {
  local s="$1"
  s="$(printf '%s' "$s" | tr -- '-_' '+/')"
  while [ $(( ${#s} % 4 )) -ne 0 ]; do s="$s="; done
  printf '%s' "$s" | openssl base64 -d -A
}

@test "logs in as the App, gets a narrow token, dispatches with it and revokes it" {
  run "$BASH" "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"started update.yaml on alisonjenkins/nix-config@main"* ]]
  [ "$(sed -n 1p "$WORK/calls")" = "GET https://api.github.com/repos/alisonjenkins/nix-config/installation " ]
  [ "$(sed -n 2p "$WORK/calls")" = 'POST https://api.github.com/app/installations/4242/access_tokens {"repositories":["nix-config"],"permissions":{"actions":"write"}}' ]
  [ "$(sed -n 3p "$WORK/calls")" = 'POST https://api.github.com/repos/alisonjenkins/nix-config/actions/workflows/update.yaml/dispatches {"ref":"main"}' ]
  [ "$(sed -n 4p "$WORK/calls")" = "DELETE https://api.github.com/installation/token " ]
  [ "$(sed -n 3p "$WORK/auths")" = ghs_installtoken ]
  [ "$(sed -n 4p "$WORK/auths")" = ghs_installtoken ]
}

@test "the JWT is RS256, signed by the key, issued by APP_ID and short-lived" {
  run "$BASH" "$SCRIPT"
  [ "$status" -eq 0 ]
  jwt="$(sed -n 1p "$WORK/auths")"
  IFS=. read -r h p s <<<"$jwt"
  [ "$(b64url_decode "$h")" = '{"alg":"RS256","typ":"JWT"}' ]
  payload="$(b64url_decode "$p")"
  [ "$(jq -r .iss <<<"$payload")" = 123456 ]
  [ $(( $(jq .exp <<<"$payload") - $(jq .iat <<<"$payload") )) -le 600 ]
  b64url_decode "$s" >"$WORK/sig"
  printf '%s.%s' "$h" "$p" | openssl dgst -sha256 -verify "$WORK/pub.pem" -signature "$WORK/sig"
  # The token exchange uses the same JWT.
  [ "$(sed -n 2p "$WORK/auths")" = "$jwt" ]
}

@test "no credential ever appears in curl's argv" {
  run "$BASH" "$SCRIPT"
  ! grep -qF ghs_installtoken "$WORK/argv"
  ! grep -qF "$(sed -n 1p "$WORK/auths")" "$WORK/argv"
  ! grep -q 'Authorization' "$WORK/argv"
}

@test "repo, workflow, ref and API URL can be overridden" {
  REPO=o/r WORKFLOW=w.yaml REF=dev API_URL=http://api run "$BASH" "$SCRIPT"
  [ "$status" -eq 0 ]
  grep -qxF "GET http://api/repos/o/r/installation " "$WORK/calls"
  grep -qF '{"repositories":["r"],' "$WORK/calls"
  grep -qxF 'POST http://api/repos/o/r/actions/workflows/w.yaml/dispatches {"ref":"dev"}' "$WORK/calls"
}

@test "each refusal names its step and likely cause and shows GitHub's message" {
  for case in "INST:401:does not match the private key" "INST:404:not installed on" \
      "TOKEN:422:Actions: read and write" \
      "DISPATCH:403:lacks" "DISPATCH:404:was not found" "DISPATCH:422:workflow_dispatch trigger" "DISPATCH:500:unexpected response"; do
    step="${case%%:*}"; rest="${case#*:}"; code="${rest%%:*}"; want="${rest#*:}"
    rm -f "$WORK/calls"
    env "STUB_${step}_STATUS=$code" STUB_BODY='{"message":"nope"}' "$BASH" "$SCRIPT" >"$WORK/out" 2>&1 && rc=0 || rc=$?
    [ "$rc" -eq 1 ]
    grep -qF "GitHub answered HTTP $code: " "$WORK/out"
    grep -qF "$want" "$WORK/out"
    grep -qF 'response: {"message":"nope"}' "$WORK/out"
  done
}

@test "a token obtained before a refused dispatch is still revoked" {
  STUB_DISPATCH_STATUS=422 run "$BASH" "$SCRIPT"
  [ "$status" -eq 1 ]
  grep -qF "DELETE https://api.github.com/installation/token" "$WORK/calls"
}

@test "an unreachable API exits 2" {
  STUB_CURL_FAIL=1 run "$BASH" "$SCRIPT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"could not reach https://api.github.com"* ]]
}

@test "a missing, empty or non-PEM key exits 2 before calling GitHub" {
  KEY_FILE="$WORK/nope" run "$BASH" "$SCRIPT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"cannot read the App private key $WORK/nope"* ]]
  : >"$WORK/empty"
  KEY_FILE="$WORK/empty" run "$BASH" "$SCRIPT"
  [ "$status" -eq 2 ]
  printf 'github_pat_not_a_key\n' >"$WORK/bad"
  KEY_FILE="$WORK/bad" run "$BASH" "$SCRIPT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"could not sign with $WORK/bad"* ]]
  [ ! -e "$WORK/calls" ]
}

@test "APP_ID or KEY_FILE unset is named" {
  ( unset APP_ID; run "$BASH" "$SCRIPT"; [ "$status" -ne 0 ]; [[ "$output" == *"APP_ID (the dispatch App ID) is not set"* ]] )
  unset KEY_FILE
  run "$BASH" "$SCRIPT"
  [ "$status" -ne 0 ]
  [[ "$output" == *"KEY_FILE (path to the dispatch App private key) is not set"* ]]
}
