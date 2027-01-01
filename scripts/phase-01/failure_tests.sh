#!/usr/bin/env bash
# Phase 01: negative tests. Each one passes only if the event is refused for the expected reason.
# Usage: ./scripts/phase-01/failure_tests.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-01/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

expect_refused() {  # expect_refused '<message>'
  local out rc reason
  echo "  sent: $1"
  out="$(publish "$1")"; rc=$?
  reason="$(grep -ioE '(Invalid data in message|Message failed schema validation).*' <<<"$out" | head -1 | cut -c1-120)"
  if [[ $rc -ne 0 && -n "$reason" ]]; then pass "refused: $reason"
  else fail "rc=$rc: $(tail -1 <<<"$out" | cut -c1-150)"; fi
}

echo "Phase 01 failure tests against $TOPIC ($PROJECT_ID)"

# Without this, a broken topic or login could look like a refusal.
echo; echo "Control: a valid event is accepted"
ID="$(publish "$(cat "$REPO_ROOT/samples/normal.json")")"
if [[ "$ID" =~ ^[0-9]+$ ]]; then echo "  accepted, id $ID"
else echo "  refused, so the tests below would prove nothing: $(tail -1 <<<"$ID")"; exit 1; fi

echo; echo "T1: no account_id"
expect_refused '{"amount": 15000, "timestamp": "2027-01-04T10:00:00Z", "location": "NY"}'

echo; echo "T2: amount sent as text"
expect_refused '{"account_id": "A123", "amount": "15000", "timestamp": "2027-01-04T10:00:00Z", "location": "NY"}'

echo; echo "T3: not JSON"
expect_refused 'account=A123 amount=15000'

echo; echo "T4: valid event, no credentials"
DATA="$(base64 -w0 < "$REPO_ROOT/samples/high-value.json")"
CODE="$(curl -s -m 15 -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' \
  -d "{\"messages\":[{\"data\":\"$DATA\"}]}" \
  "https://pubsub.googleapis.com/v1/projects/$PROJECT_ID/topics/$TOPIC:publish")"
if [[ "$CODE" == "401" || "$CODE" == "403" ]]; then pass "refused: HTTP $CODE"
else fail "expected HTTP 401 or 403, got $CODE"; fi

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
