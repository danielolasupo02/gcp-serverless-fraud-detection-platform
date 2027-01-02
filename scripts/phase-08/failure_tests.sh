#!/usr/bin/env bash
# Phase 08: cases where the alert must stay silent, and one where someone silences it.
# Run this before verify_monitoring.sh, which opens a real alert. Takes about 8 minutes.
# Usage: ./scripts/phase-08/failure_tests.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-08/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 08 failure tests against the alert policy ($PROJECT_ID)"
POLICY="$(policy "$POLICY_NAME" | jq -r '.name // empty')"
[[ -n "$POLICY" ]] || { echo "  Alert policy not found. Apply terraform/phase-08 first."; exit 1; }
set_enabled() {  # set_enabled true | false
  api "https://monitoring.googleapis.com/v3/$POLICY?updateMask=enabled" -X PATCH -H 'Content-Type: application/json' \
    -d "{\"enabled\": $1}" | jq -r 'if .error then "error" else (if has("enabled") then .enabled else false end | tostring) end'
}
SILENCED=0
trap '[[ $SILENCED -eq 1 ]] && set_enabled true >/dev/null; rm -f "$BODY"' EXIT
trap 'exit 130' INT TERM
need_quiet_start

START="$(date +%s)"
echo; echo "Sending 10 anomalies, 15 normal transactions and 3 invalid events"
for n in {1..15}; do publish "$(event_at "CALM$n-$RUN" 40)" >/dev/null; done
for n in {1..3};  do publish "$(event_at "WRONG$n-$RUN" -50)" >/dev/null; done
SENT="$(send_anomalies 10 QUIET)"
COUNT="$(wait_for_count 10 "$START")"

echo; echo "T1: normal and invalid events are not counted"
if [[ "$SENT" == "10" && "$COUNT" == "10" ]]; then pass "28 events sent, metric counted 10"
else fail "$SENT anomalies sent, metric counted $COUNT"; fi

echo; echo "T2: exactly 10 anomalies, which is not more than 10 (watching for 4 minutes)"
OPENED=0
for _ in {1..12}; do
  OPENED="$(open_alerts)"; [[ "$OPENED" != "0" ]] && break
  sleep 20
done
COUNT="$(count_since "$START")"
if [[ "$OPENED" == "0" && "$COUNT" == "10" ]]; then pass "no alert"
else fail "open alerts: $OPENED, anomalies counted: $COUNT"; fi

echo; echo "T3: someone switches the alert off"
SILENCED=1
STATE="$(set_enabled false)"
terraform -chdir="$TF_DIR" plan -input=false -lock=false -detailed-exitcode >/dev/null 2>&1; DRIFT=$?
BACK="$(set_enabled true)"; [[ "$BACK" == "true" ]] && SILENCED=0
terraform -chdir="$TF_DIR" plan -input=false -lock=false -detailed-exitcode >/dev/null 2>&1; CLEAN=$?
if [[ "$STATE" == "false" && $DRIFT -eq 2 && "$BACK" == "true" && $CLEAN -eq 0 ]]; then
  pass "terraform plan reports the change, alert switched back on"
else fail "switched off: $STATE, plan exit $DRIFT, switched on: $BACK, plan exit $CLEAN"; fi

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
