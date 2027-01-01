#!/usr/bin/env bash
# Phase 05: settings and helpers shared by verify_archive.sh and failure_tests.sh.
# Runs the function locally as its own service account, writing to the real audit bucket.
# shellcheck disable=SC2034  # the variables are used by the scripts that source this file

PROJECT_ID="${1:-${PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}}"
[[ -z "$PROJECT_ID" ]] && { echo "usage: $0 <project-id>"; exit 1; }
export PROJECT_ID

PORT=8088
BUCKET="$PROJECT_ID-anomaly-audit"
DETECTOR="anomaly-detector@$PROJECT_ID.iam.gserviceaccount.com"
RUN="p05-$(date +%s)"            # marks the events of this run
DAY="$(date -u +%Y/%m/%d)"
STAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TF_DIR="$REPO_ROOT/terraform/phase-05"
PY="$REPO_ROOT/.venv/bin/python"
LOG="$(mktemp)"; ERRORS="$(mktemp)"; BODY="$(mktemp)"
FUNCTION_PID=""
PASS=0; FAILED=0

pass() { printf '  [PASS] %s\n' "$*"; PASS=$((PASS+1)); }
fail() { printf '  [FAIL] %s\n' "$*"; FAILED=$((FAILED+1)); }

check() {  # check "<description>" "<expected>" "<actual>"
  if [[ "$2" == "$3" ]]; then pass "$(printf '%-28s %s' "$1" "$3")"
  else fail "$(printf '%-28s expected %s, got %s' "$1" "$2" "${3:-<empty>}")"; fi
}

"$PY" -c 'import functions_framework, google.cloud.storage' 2>/dev/null || {
  echo "Run ./scripts/phase-05/setup.sh first"; exit 1; }

stop_function() {
  [[ -n "$FUNCTION_PID" ]] && kill "$FUNCTION_PID" 2>/dev/null && wait "$FUNCTION_PID" 2>/dev/null
  FUNCTION_PID=""
}
trap 'stop_function; rm -f "$LOG" "$ERRORS" "$BODY"' EXIT

OWNER_TOKEN="$(gcloud auth print-access-token 2>/dev/null)"
[[ -n "$OWNER_TOKEN" ]] || { echo "No active gcloud login. Run: gcloud auth login"; exit 1; }

detector_token() {  # a one-hour access token for the function's identity
  local token
  for _ in {1..18}; do  # a new IAM grant can take a few minutes to work
    token="$(curl -s -m 15 -X POST -H 'Content-Type: application/json' \
      -H "Authorization: Bearer $OWNER_TOKEN" -H "X-Goog-User-Project: $PROJECT_ID" \
      -d '{"scope": ["https://www.googleapis.com/auth/devstorage.read_write"]}' \
      "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/$DETECTOR:generateAccessToken" \
      | jq -r '.accessToken // empty' 2>/dev/null)"
    [[ -n "$token" ]] && { echo "$token"; return 0; }
    sleep 10
  done
  echo "Could not get a token for $DETECTOR" >&2; return 1
}

storage() {  # storage <method> <path> <token> [extra curl arguments]  body in $BODY, prints the HTTP status
  local method="$1" path="$2" token="$3"; shift 3
  curl -s -m 20 -o "$BODY" -w '%{http_code}' -X "$method" -H "Authorization: Bearer $token" "$@" \
    "https://storage.googleapis.com/$path"
}

encode() { jq -rn --arg p "$1" '$p | @uri'; }
object_path() { echo "anomalies/$DAY/transaction_$1.json"; }

versions() {  # versions <event id>  every stored version, oldest first
  storage GET "storage/v1/b/$BUCKET/o?versions=true&prefix=$(encode "$(object_path "$1")")" "$OWNER_TOKEN" >/dev/null
  jq -c '[.items // [] | sort_by(.generation | tonumber)[] | {generation, md5Hash, noncurrent: has("timeDeleted")}]' "$BODY"
}

start_function() {  # start_function [bucket]
  (cd "$REPO_ROOT/tests" && AUDIT_BUCKET="${1:-$BUCKET}" DETECTOR_TOKEN="$DETECTOR_TOKEN" \
    exec "$PY" -m functions_framework --source=with_archive.py --target=with_archive \
    --signature-type=cloudevent --host=127.0.0.1 --port="$PORT") >>"$LOG" 2>"$ERRORS" &
  FUNCTION_PID=$!
  for _ in {1..30}; do
    kill -0 "$FUNCTION_PID" 2>/dev/null || break
    curl -s -o /dev/null "http://127.0.0.1:$PORT/" && return 0
    sleep 1
  done
  echo "The function did not start on port $PORT:"; tail -5 "$ERRORS"; exit 1
}

send() {  # send <event id> <account> <amount>  prints the HTTP status
  local data
  data="$(jq -nc --arg a "$2" --argjson v "$3" --arg t "$STAMP" \
    '{account_id: $a, amount: $v, timestamp: $t, location: "NY"}' | base64 -w0)"
  curl -s -m 60 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/" \
    -H 'Content-Type: application/json' -H 'ce-specversion: 1.0' -H "ce-id: $1" \
    -H 'ce-type: google.cloud.pubsub.topic.v1.messagePublished' \
    -H 'ce-source: //pubsub.googleapis.com/test' \
    --data-binary "{\"message\": {\"messageId\": \"$1\", \"data\": \"$data\"}}"
}

logged() { jq -cR --arg id "$1" 'fromjson? | select(.message_id == $id)' "$LOG"; }  # log entries of one event
