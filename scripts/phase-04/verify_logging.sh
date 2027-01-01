#!/usr/bin/env bash
# Phase 04: run 12 transactions, store the function's log lines in Cloud Logging and search them.
# Until Phase 06 deploys the function, this script does what Cloud Run will do: it sends each
# line to Cloud Logging and turns the "severity" field into the severity of the entry.
# Usage: ./scripts/phase-04/verify_logging.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-04/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 04 verification for project: $PROJECT_ID"
echo "Run at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

echo; echo "Offline"
if OUT="$(cd "$REPO_ROOT" && "$PY" -m unittest discover -s tests 2>&1)"; then
  pass "$(printf '%-42s %s' "all unit tests" "$(grep -oE 'Ran [0-9]+ tests' <<<"$OUT")")"
else
  fail "unit tests"; tail -8 <<<"$OUT"
fi

echo; echo "Function output: 3 normal, 2 high value, a burst of 6, 1 refused"
start_function rules_only
N=0
next() { N=$((N+1)); send "$RUN-$N" "$1" >/dev/null; }
for amount in 20 250.75 10000;  do next "$(event NORMAL "$amount")"; done
for amount in 15000 48000;      do next "$(event LARGE "$amount")"; done
for _ in {1..6};                do next "$(event BURST 40)"; done
next "$(event A123 -50)"
stop_function

ENTRIES="$(grep -F "$RUN" "$LOG")"
check "log lines, one per event" "12" "$(grep -c . <<<"$ENTRIES")"
check "lines with every required field" "11" "$(jq -c 'select(has("account_id") and has("amount") and has("is_anomaly")
  and has("detected_rule") and has("severity") and .status == "PROCESSED")' <<<"$ENTRIES" | grep -c .)"
echo "  example: $(jq -c 'select(.is_anomaly) | {severity, account_id, amount, is_anomaly, detected_rule}' <<<"$ENTRIES" | head -1)"

echo; echo "Cloud Logging, log $LOG_NAME (about a minute)"
SENT=0
while IFS= read -r line; do
  gcloud logging write "$LOG_NAME" "$(jq -c 'del(.severity)' <<<"$line")" --payload-type=json \
    --severity="$(jq -r .severity <<<"$line")" --project="$PROJECT_ID" >/dev/null 2>"$ERRORS" </dev/null && SENT=$((SENT+1))
done <<<"$ENTRIES"
check "entries written" "12" "$SENT"
[[ $SENT -eq 12 ]] || tail -2 "$ERRORS"

count() {  # count '<filter>'  entries of this run that match
  gcloud logging read "logName=\"projects/$PROJECT_ID/logs/$LOG_NAME\" AND jsonPayload.message_id:\"$RUN-\" AND ($1)" \
    --project="$PROJECT_ID" --freshness=1h --limit=100 --format='value(insertId)' 2>/dev/null | grep -c .
}
for _ in {1..18}; do  # new entries take a few seconds to become searchable
  [[ "$(count 'severity>=DEFAULT')" -ge 12 ]] && break
  sleep 5
done

search() { check "$1" "$2" "$(count "$1")"; }
echo; echo "Searches                                          matches"
search 'severity>=DEFAULT' 12
search 'jsonPayload.is_anomaly=true' 3
search 'jsonPayload.detected_rule="HIGH_VALUE"' 2
search 'jsonPayload.detected_rule="HIGH_VELOCITY"' 1
search 'jsonPayload.amount>10000' 2
search 'severity=WARNING' 3
search 'jsonPayload.status="REFUSED"' 1

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
