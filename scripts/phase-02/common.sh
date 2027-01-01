#!/usr/bin/env bash
# Phase 02: settings and helpers shared by verify_detector.sh and failure_tests.sh.
# Runs the function locally and feeds it real messages from the live topic.
# shellcheck disable=SC2034  # the variables are used by the scripts that source this file

PROJECT_ID="${1:-${PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}}"
[[ -z "$PROJECT_ID" ]] && { echo "usage: $0 <project-id>"; exit 1; }

TOPIC="transactions-topic"
SUB="verify-phase02-$(date +%s)"
PORT=8085
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PY="$REPO_ROOT/.venv/bin/python"
LOG="$(mktemp)"; ERRORS="$(mktemp)"
FUNCTION_PID=""
PASS=0; FAILED=0

pass() { printf '  [PASS] %s\n' "$*"; PASS=$((PASS+1)); }
fail() { printf '  [FAIL] %s\n' "$*"; FAILED=$((FAILED+1)); }

check() {  # check "<description>" "<expected>" "<actual>"
  if [[ "$2" == "$3" ]]; then pass "$(printf '%-30s %s' "$1" "$3")"
  else fail "$(printf '%-30s expected %s, got %s' "$1" "$2" "${3:-<empty>}")"; fi
}

"$PY" -c 'import functions_framework, jsonschema' 2>/dev/null || {
  echo "Install the function's packages first: .venv/bin/pip install -r function/requirements.txt"; exit 1; }

cleanup() {
  [[ -n "$FUNCTION_PID" ]] && kill "$FUNCTION_PID" 2>/dev/null && wait "$FUNCTION_PID" 2>/dev/null
  gcloud pubsub subscriptions delete "$SUB" --project="$PROJECT_ID" >/dev/null 2>&1
  rm -f "$LOG" "$ERRORS"
}
trap cleanup EXIT

start_function() {  # the same framework Cloud Functions runs, with the same event type
  (cd "$REPO_ROOT/function" && exec "$PY" -m functions_framework --target=detect_anomalies \
    --signature-type=cloudevent --host=127.0.0.1 --port="$PORT") >"$LOG" 2>"$ERRORS" &
  FUNCTION_PID=$!
  for _ in {1..30}; do
    kill -0 "$FUNCTION_PID" 2>/dev/null || break
    curl -s -o /dev/null "http://127.0.0.1:$PORT/" && return 0
    sleep 1
  done
  echo "The function did not start on port $PORT:"; tail -5 "$ERRORS"; exit 1
}

create_sub() {
  gcloud pubsub subscriptions create "$SUB" --topic="$TOPIC" --project="$PROJECT_ID" >/dev/null 2>"$ERRORS" \
    || { echo "Could not subscribe to $TOPIC:"; tail -2 "$ERRORS"; exit 1; }
}

publish() {  # publish '<message>'  prints the message id
  gcloud pubsub topics publish "$TOPIC" --project="$PROJECT_ID" --message="$1" \
    --format='value(messageIds[0])' 2>/dev/null
}

event() {  # event <account> <amount> <seconds ago>
  printf '{"account_id": "%s", "amount": %s, "timestamp": "%s", "location": "NY"}' \
    "$1" "$2" "$(date -u -d "@$((NOW - $3))" +%Y-%m-%dT%H:%M:%SZ)"
}

deliver() {  # deliver '<Pub/Sub message as JSON>'  prints the HTTP status
  curl -s -m 15 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/" \
    -H 'Content-Type: application/json' -H 'ce-specversion: 1.0' \
    -H "ce-id: $(jq -r .messageId <<<"$1")" \
    -H 'ce-type: google.cloud.pubsub.topic.v1.messagePublished' \
    -H "ce-source: //pubsub.googleapis.com/projects/$PROJECT_ID/topics/$TOPIC" \
    --data-binary "$(jq -c '{message: .}' <<<"$1")"
}

drain() {  # drain <count>  move that many messages from Pub/Sub into the function
  local want="$1" got=0 batch message
  for _ in {1..30}; do
    batch="$(gcloud pubsub subscriptions pull "$SUB" --project="$PROJECT_ID" --auto-ack --limit=50 --format=json 2>/dev/null)"
    while IFS= read -r message; do
      [[ -z "$message" ]] && continue
      LAST_MESSAGE="$message"; deliver "$message" >/dev/null; got=$((got+1))
    done < <(jq -c '.[].message' <<<"${batch:-[]}")
    (( got >= want )) && return 0
    sleep 3
  done
  fail "only $got of $want messages arrived"
}

results() { jq -cR 'fromjson? | select(.message_id)' "$LOG"; }  # one JSON line per processed message
