#!/usr/bin/env bash
# Phase 02: run the unit tests, then send live Pub/Sub events through the function.
# The function runs locally until Phase 06 deploys it.
# Usage: ./scripts/phase-02/verify_detector.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-02/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 02 verification for project: $PROJECT_ID"
echo "Run at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

echo; echo "Offline"
if OUT="$(cd "$REPO_ROOT" && "$PY" -m unittest discover -s tests 2>&1)"; then
  pass "$(printf '%-30s %s' "unit and contract tests" "$(grep -oE 'Ran [0-9]+ tests' <<<"$OUT")")"
else
  fail "unit tests"; tail -8 <<<"$OUT"
fi

echo; echo "Live events through $TOPIC (about a minute)"
start_function
create_sub
NOW="$(date +%s)"
publish "$(event NORMAL 250.75 10)"   >/dev/null
publish "$(event LIMIT 10000 10)"     >/dev/null
publish "$(event LARGE 15000 10)"     >/dev/null
for ago in 50 40 30 20 10 0;    do publish "$(event BURST 40 "$ago")"  >/dev/null; done
for ago in 100 80 60 40 20 0;   do publish "$(event STEADY 40 "$ago")" >/dev/null; done
drain 15
check "events processed" "15" "$(results | jq -r 'select(.status == "PROCESSED") | .message_id' | sort -u | wc -l | tr -d ' ')"

echo; echo "  account   events  flagged  rule"
results | jq -rs 'group_by(.account_id)[] | [.[0].account_id, length,
  (map(select(.is_anomaly)) | length), (map(.detected_rule // empty) | unique | join(",") | if . == "" then "-" else . end)] | @tsv' \
  | while IFS=$'\t' read -r account events flagged rule; do
      printf '  %-9s %6s  %7s  %s\n' "$account" "$events" "$flagged" "$rule"; done

flagged() {  # flagged <account>  prints "<count> <rule>" or "not flagged"
  results | jq -rs --arg a "$1" 'map(select(.account_id == $a and .is_anomaly)) 
    | if length == 0 then "not flagged" else "\(length) \(map(.detected_rule) | unique | join(","))" end'
}
echo; echo "Rules"
check "\$250.75"                     "not flagged"     "$(flagged NORMAL)"
check "exactly \$10,000"             "not flagged"     "$(flagged LIMIT)"
check "\$15,000"                     "1 HIGH_VALUE"    "$(flagged LARGE)"
check "6 in 50 seconds"              "1 HIGH_VELOCITY" "$(flagged BURST)"
check "6 in 100 seconds"             "not flagged"     "$(flagged STEADY)"

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
