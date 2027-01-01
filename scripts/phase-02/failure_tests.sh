#!/usr/bin/env bash
# Phase 02: bad events that Pub/Sub lets through, and deliveries that could fool the rules.
# Each test passes only if the function handles it for the expected reason and keeps running.
# Usage: ./scripts/phase-02/failure_tests.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-02/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 02 failure tests against detect_anomalies ($PROJECT_ID)"
start_function
create_sub
NOW="$(date +%s)"

expect_refused() {  # expect_refused '<event>' "<expected reason>"
  local id reason
  echo "  sent: $1"
  id="$(publish "$1")"
  [[ -z "$id" ]] && { fail "Pub/Sub refused it, so the function was not tested"; return; }
  drain 1
  reason="$(results | jq -r --arg id "$id" 'select(.message_id == $id and .status == "REFUSED") | .reason' | head -1)"
  if [[ "$reason" == "$2" ]]; then pass "Pub/Sub accepted it, function refused: $reason"
  else fail "expected '$2', got '${reason:-no refusal}'"; fi
}

echo; echo "T1: negative amount"
expect_refused "$(event A123 -50 0)" "amount fails exclusiveMinimum"

echo; echo "T2: timestamp that is not a time"
expect_refused '{"account_id": "A123", "amount": 50, "timestamp": "yesterday", "location": "NY"}' "timestamp fails pattern"

echo; echo "T3: timestamp far in the future, which would hide later bursts"
expect_refused '{"account_id": "A123", "amount": 50, "timestamp": "2099-01-01T00:00:00Z", "location": "NY"}' "timestamp is in the future"

echo; echo "T4: one message delivered 10 times"
ID="$(publish "$(event REPEAT 40 0)")"; drain 1
for _ in {1..9}; do deliver "$LAST_MESSAGE" >/dev/null; done
SEEN="$(results | jq -rs --arg id "$ID" 'map(select(.message_id == $id)) | "\(length) \(map(select(.is_anomaly)) | length)"')"
if [[ "$SEEN" == "10 0" ]]; then pass "10 deliveries, counted once, no false alert"
else fail "expected 10 deliveries and 0 alerts, got: $SEEN"; fi

echo; echo "T5: garbage payload must not crash the function or be retried"
CODE="$(deliver '{"messageId": "garbage", "data": "bm90IGpzb24="}')"
NEXT="$(deliver "$(jq -c '.messageId = "after-garbage"' <<<"$LAST_MESSAGE")")"
WORKED="$(results | jq -r 'select(.message_id == "after-garbage") | .status')"
if [[ "$CODE" == 2* && "$NEXT" == 2* && "$WORKED" == "PROCESSED" ]]; then
  pass "acknowledged with HTTP $CODE, next event processed"
else fail "garbage HTTP $CODE, next event HTTP $NEXT ${WORKED:-not processed}"; fi

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
