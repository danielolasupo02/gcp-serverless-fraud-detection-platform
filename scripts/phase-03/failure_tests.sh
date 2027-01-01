#!/usr/bin/env bash
# Phase 03: negative tests. Each call carries a valid $15,000 event, so only the token can stop it.
# Usage: ./scripts/phase-03/failure_tests.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-03/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 03 failure tests against detect_anomalies ($PROJECT_ID)"
GOOD="$(get_token "$INVOKER" "$AUDIENCE")" || exit 1
OTHER_AUDIENCE="$(get_token "$INVOKER" "https://another-service.example.com")" || exit 1
OTHER_CALLER="$(get_token "$PUBLISHER" "$AUDIENCE")" || exit 1
start_function

# Without this, a broken function could look like a refusal.
echo; echo "Control: the right token is accepted"
CODE="$(call control "$GOOD")"
[[ "$CODE" == "200" ]] || { echo "  HTTP $CODE, so the tests below would prove nothing"; exit 1; }
echo "  accepted, HTTP 200"

expect_refused() {  # expect_refused <id> <HTTP status> "<expected reason>" [token]
  local code reason id="$1" want="$2" why="$3"; shift 3
  code="$(call "$id" "$@")"; reason="$(logged "$id" reason)"
  if [[ "$code" == "$want" && "$reason" == "$why" ]]; then pass "HTTP $code: $reason"
  else fail "expected HTTP $want ($why), got HTTP $code (${reason:-nothing logged})"; fi
}

echo; echo "T1: no token"
expect_refused t1 401 "no bearer token"

echo; echo "T2: real token meant for another service"
expect_refused t2 401 "wrong audience" "$OTHER_AUDIENCE"

echo; echo "T3: real token from the publisher, which may send events but not invoke the function"
expect_refused t3 403 "caller is not allowed" "$OTHER_CALLER"

echo; echo "T4: publisher's token edited to claim it is the invoker"
IFS=. read -r HEAD _ SIGNATURE <<<"$OTHER_CALLER"
CLAIMS="$(cut -d. -f2 <<<"$GOOD")"
expect_refused t4 401 "signature does not match" "$HEAD.$CLAIMS.$SIGNATURE"

echo; echo "T5: invoker's claims with the marker Cloud Run uses in place of a signature"
expect_refused t5 401 "signature missing" "${GOOD%.*}.SIGNATURE_REMOVED_BY_GOOGLE"

echo; echo "T6: nothing refused above reached the detection rules"
REACHED="$(jq -rR 'fromjson? | select(.status == "PROCESSED") | .message_id' "$LOG" | sort -u | paste -sd, -)"
if [[ "$REACHED" == "control" ]]; then pass "only the control event was processed"
else fail "processed: ${REACHED:-nothing}"; fi

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
