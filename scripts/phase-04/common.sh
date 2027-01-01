#!/usr/bin/env bash
# Phase 04: settings and helpers shared by verify_logging.sh and failure_tests.sh.
# Runs the function locally and reads the log lines it prints.
# shellcheck disable=SC2034  # the variables are used by the scripts that source this file

PROJECT_ID="${1:-${PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}}"
[[ -z "$PROJECT_ID" ]] && { echo "usage: $0 <project-id>"; exit 1; }

PORT=8087
LOG_NAME="detect-anomalies-local"
RUN="p04-$(date +%s)"  # marks the events of this run
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PY="$REPO_ROOT/.venv/bin/python"
LOG="$(mktemp)"; ERRORS="$(mktemp)"
FUNCTION_PID=""
PASS=0; FAILED=0

pass() { printf '  [PASS] %s\n' "$*"; PASS=$((PASS+1)); }
fail() { printf '  [FAIL] %s\n' "$*"; FAILED=$((FAILED+1)); }

check() {  # check "<description>" "<expected>" "<actual>"
  if [[ "$2" == "$3" ]]; then pass "$(printf '%-42s %s' "$1" "$3")"
  else fail "$(printf '%-42s expected %s, got %s' "$1" "$2" "${3:-<empty>}")"; fi
}

"$PY" -c 'import functions_framework, google.auth, cachecontrol' 2>/dev/null || {
  echo "Run ./scripts/phase-03/setup.sh first"; exit 1; }

stop_function() {
  [[ -n "$FUNCTION_PID" ]] && kill "$FUNCTION_PID" 2>/dev/null && wait "$FUNCTION_PID" 2>/dev/null
  FUNCTION_PID=""
}
trap 'stop_function; rm -f "$LOG" "$ERRORS"' EXIT

start_function() {  # start_function rules_only | detect_anomalies   (without or with the token check)
  local source="$REPO_ROOT/function/main.py"
  [[ "$1" == "rules_only" ]] && source="$REPO_ROOT/tests/rules_only.py"
  (cd "$(dirname "$source")" && EXPECTED_AUDIENCE=http://localhost ALLOWED_CALLER=nobody@example.com \
    exec "$PY" -m functions_framework --source="$source" --target="$1" \
    --signature-type=cloudevent --host=127.0.0.1 --port="$PORT") >>"$LOG" 2>"$ERRORS" &
  FUNCTION_PID=$!
  for _ in {1..30}; do
    kill -0 "$FUNCTION_PID" 2>/dev/null || break
    curl -s -o /dev/null "http://127.0.0.1:$PORT/" && return 0
    sleep 1
  done
  echo "The function did not start on port $PORT:"; tail -5 "$ERRORS"; exit 1
}

post() {  # post <event id> '<request body>' [extra curl arguments]  prints the HTTP status
  local id="$1" body="$2"; shift 2
  curl -s -m 20 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/" "$@" \
    -H 'Content-Type: application/json' -H 'ce-specversion: 1.0' -H "ce-id: $id" \
    -H 'ce-type: google.cloud.pubsub.topic.v1.messagePublished' \
    -H 'ce-source: //pubsub.googleapis.com/test' --data-binary "$body"
}

send() {  # send <event id> '<transaction as JSON>' [extra curl arguments]
  local id="$1" body
  body="$(jq -nc --arg id "$id" --arg d "$(base64 -w0 <<<"$2")" '{message: {messageId: $id, data: $d}}')"; shift 2
  post "$id" "$body" "$@"
}

event() {  # event <account> <amount>
  jq -nc --arg a "$1" --argjson v "$2" --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{account_id: $a, amount: $v, timestamp: $t, location: "NY"}'
}

lines_for() { grep -F "\"message_id\": \"$1\"" "$LOG"; }  # log lines written for one event
