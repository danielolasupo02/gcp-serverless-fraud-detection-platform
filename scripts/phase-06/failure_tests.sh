#!/usr/bin/env bash
# Phase 06: try to call the deployed function from the internet without being the trigger.
# Usage: ./scripts/phase-06/failure_tests.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-06/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

RUN="p06-$(date +%s)"
echo "Phase 06 failure tests against $URL"
GOOD="$(get_token "$INVOKER")" || exit 1
BORROWED="$(get_token "$PUBLISHER")" || exit 1

# Without this, a broken function could look like a refusal.
echo; echo "Control: the trigger's identity is accepted"
CODE="$(call "$RUN-control" "$GOOD")"
[[ "$CODE" == "200" ]] || { echo "  HTTP $CODE, so the tests below would prove nothing"; exit 1; }
echo "  accepted, HTTP 200"

by_cloud_run() {  # by_cloud_run <message id> <HTTP status pattern> [token]
  local code id="$1" want="$2"; shift 2
  code="$(call "$id" "$@")"
  if [[ "$code" =~ ^($want)$ ]]; then pass "HTTP $code"
  else fail "expected HTTP $want, got $code"; fi
}

echo; echo "Refused by Cloud Run, before any of our code runs"
echo "T1: no token"
by_cloud_run "$RUN-t1" "401|403"
echo "T2: made-up token"
by_cloud_run "$RUN-t2" "401" "not.a.token"
echo "T3: real token from the publisher, which has no invoker role"
by_cloud_run "$RUN-t3" "401|403" "$BORROWED"

echo; echo "Refused by the function"
echo "T4: the project owner, whom Cloud Run lets in"
CODE="$(call "$RUN-t4" "$(gcloud auth print-identity-token 2>/dev/null)")"
ENTRY="$(find_log "$RUN-t4")"
if [[ "$CODE" =~ ^(401|403)$ && "$(jq -r '.jsonPayload.status' <<<"${ENTRY:-null}")" == "UNAUTHORIZED" ]]; then
  pass "HTTP $CODE, logged as: $(jq -r '.jsonPayload.reason' <<<"$ENTRY")"
else fail "HTTP $CODE, log entry: $(jq -c '.jsonPayload' <<<"${ENTRY:-null}")"; fi

echo; echo "T5: T1 to T3 never reached the function"
if find_log "$RUN-control" >/dev/null; then  # its entry is visible, so theirs would be too
  REACHED=""
  for t in t1 t2 t3; do find_log "$RUN-$t" 1 >/dev/null && REACHED+="$t "; done
  if [[ -z "$REACHED" ]]; then pass "no log entry from any of them"
  else fail "reached the function: $REACHED"; fi
else fail "the control event is not in the log, so nothing can be concluded"; fi

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
