#!/usr/bin/env bash
# Phase 03: settings and helpers shared by verify_auth.sh and failure_tests.sh.
# Runs the function locally and calls it with real Google-signed tokens. Tokens are never printed.
# shellcheck disable=SC2034  # the variables are used by the scripts that source this file

PROJECT_ID="${1:-${PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}}"
[[ -z "$PROJECT_ID" ]] && { echo "usage: $0 <project-id>"; exit 1; }

PORT=8086
AUDIENCE="https://detect-anomalies.$PROJECT_ID.local"  # Phase 06 uses the function's real URL
INVOKER="transaction-invoker@$PROJECT_ID.iam.gserviceaccount.com"
PUBLISHER="transaction-publisher@$PROJECT_ID.iam.gserviceaccount.com"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TF_DIR="$REPO_ROOT/terraform/phase-03"
PY="$REPO_ROOT/.venv/bin/python"
LOG="$(mktemp)"; ERRORS="$(mktemp)"
FUNCTION_PID=""
PASS=0; FAILED=0

pass() { printf '  [PASS] %s\n' "$*"; PASS=$((PASS+1)); }
fail() { printf '  [FAIL] %s\n' "$*"; FAILED=$((FAILED+1)); }

check() {  # check "<description>" "<expected>" "<actual>"
  if [[ "$2" == "$3" ]]; then pass "$(printf '%-26s %s' "$1" "$3")"
  else fail "$(printf '%-26s expected %s, got %s' "$1" "$2" "${3:-<empty>}")"; fi
}

"$PY" -c 'import functions_framework, google.auth, cachecontrol' 2>/dev/null || {
  echo "Run ./scripts/phase-03/setup.sh first"; exit 1; }

cleanup() {
  [[ -n "$FUNCTION_PID" ]] && kill "$FUNCTION_PID" 2>/dev/null && wait "$FUNCTION_PID" 2>/dev/null
  rm -f "$LOG" "$ERRORS"
}
trap cleanup EXIT

start_function() {
  (cd "$REPO_ROOT/function" && EXPECTED_AUDIENCE="$AUDIENCE" ALLOWED_CALLER="$INVOKER" \
    exec "$PY" -m functions_framework --target=detect_anomalies \
    --signature-type=cloudevent --host=127.0.0.1 --port="$PORT") >"$LOG" 2>"$ERRORS" &
  FUNCTION_PID=$!
  for _ in {1..30}; do
    kill -0 "$FUNCTION_PID" 2>/dev/null || break
    curl -s -o /dev/null "http://127.0.0.1:$PORT/" && return 0
    sleep 1
  done
  echo "The function did not start on port $PORT:"; tail -5 "$ERRORS"; exit 1
}

get_token() {  # get_token <service account> <audience>  a Google-signed ID token, valid for an hour
  local body token
  body="$(jq -nc --arg a "$2" '{audience: $a, includeEmail: true}')"
  for _ in {1..18}; do  # a new IAM grant can take a few minutes to work
    token="$(curl -s -m 15 -X POST -H 'Content-Type: application/json' \
      -H "Authorization: Bearer $(gcloud auth print-access-token 2>/dev/null)" \
      -H "X-Goog-User-Project: $PROJECT_ID" -d "$body" \
      "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/$1:generateIdToken" \
      | tee "$ERRORS" | jq -r '.token // empty' 2>/dev/null)"
    [[ -n "$token" ]] && { echo "$token"; return 0; }
    sleep 10
  done
  echo "Could not get a token for $1: $(jq -r '.error.message // "no answer"' "$ERRORS" 2>/dev/null)" >&2
  return 1
}

claim() {  # claim <token> <name>
  "$PY" -c 'import sys
from google.auth import jwt
print(jwt.decode(sys.argv[1], verify=False).get(sys.argv[2], ""))' "$1" "$2"
}

call() {  # call <event id> [token]  sends one valid transaction, prints the HTTP status
  local data auth=()
  data="$(printf '{"account_id": "A100", "amount": 15000, "timestamp": "%s", "location": "NY"}' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" | base64 -w0)"
  [[ $# -gt 1 ]] && auth=(-H "Authorization: Bearer $2")
  curl -s -m 20 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/" "${auth[@]}" \
    -H 'Content-Type: application/json' -H 'ce-specversion: 1.0' -H "ce-id: $1" \
    -H 'ce-type: google.cloud.pubsub.topic.v1.messagePublished' \
    -H 'ce-source: //pubsub.googleapis.com/test' \
    -d "{\"message\": {\"messageId\": \"$1\", \"data\": \"$data\"}}"
}

logged() {  # logged <event id> <field>
  jq -rR --arg id "$1" --arg f "$2" 'fromjson? | select(.message_id == $id) | .[$f]' "$LOG" | tail -1
}
