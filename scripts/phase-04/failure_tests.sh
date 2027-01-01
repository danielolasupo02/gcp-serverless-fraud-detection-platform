#!/usr/bin/env bash
# Phase 04: cases where logging usually goes wrong. Everything here runs locally.
# Usage: ./scripts/phase-04/failure_tests.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-04/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 04 failure tests against the function's log output"
start_function rules_only

field() { lines_for "$1" | jq -r ".$2" | head -1; }

echo; echo "T1: a location with a line break and a fake all-clear entry"
FORGED="$(event A123 15000 | jq -c '.location = "NY\n{\"severity\": \"INFO\", \"is_anomaly\": false}"')"
send "$RUN-t1" "$FORGED" >/dev/null
if [[ "$(lines_for "$RUN-t1" | grep -c .)" == "1" && "$(field "$RUN-t1" is_anomaly)" == "true" ]] \
  && ! grep -qE '^\{"severity": "INFO", "is_anomaly": false\}' "$LOG"; then
  pass "one entry, still marked as an anomaly"
else fail "the event changed the log: $(tail -2 "$LOG" | cut -c1-150)"; fi

echo; echo "T2: an event that carries a card number"
CARD="4242424242424242"  # published test number
send "$RUN-t2" "$(event A123 50 | jq -c --arg c "$CARD" '.card_number = $c')" >/dev/null
if [[ "$(field "$RUN-t2" severity)" == "ERROR" ]] && ! grep -q "$CARD" "$LOG" "$ERRORS"; then
  pass "logged as ERROR ($(field "$RUN-t2" reason)), card number not in the log"
else fail "severity $(field "$RUN-t2" severity), or the card number was logged"; fi

echo; echo "T3: an unexpected crash"
CODE="$(post "$RUN-t3" '{"unexpected": true}')"
if [[ "$CODE" == "500" && "$(lines_for "$RUN-t3" | grep -c .)" == "1" && "$(field "$RUN-t3" severity)" == "ERROR" ]] \
  && [[ "$(lines_for "$RUN-t3" | jq -r .message)" == *Traceback* ]]; then
  pass "HTTP $CODE so Pub/Sub retries, one ERROR entry holds the whole stack trace"
else fail "HTTP $CODE, $(lines_for "$RUN-t3" | grep -c .) entries"; fi
stop_function

echo; echo "T4: a refused token"
SECRET="eyJhbGciOiJub25lIn0.do-not-log-this.token"
start_function detect_anomalies
CODE="$(send "$RUN-t4" "$(event A123 50)" -H "Authorization: Bearer $SECRET")"
if [[ "$CODE" == "401" && "$(field "$RUN-t4" severity)" == "WARNING" ]] && ! grep -q "do-not-log-this" "$LOG" "$ERRORS"; then
  pass "logged as WARNING ($(field "$RUN-t4" reason)), token not in the log"
else fail "HTTP $CODE, severity $(field "$RUN-t4" severity), or the token was logged"; fi

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
