#!/usr/bin/env bash
# Phase 07: publish 21 events and follow each one through the live pipeline.
# Usage: ./scripts/phase-07/verify_pipeline.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-07/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 07 end-to-end test for project: $PROJECT_ID"
echo "Run at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

declare -a NORMAL=() LIMIT=() LARGE=() BURST=() STEADY=() BROKEN=()
BRIEF="$(gcloud pubsub topics publish "$TOPIC" --project="$PROJECT_ID" --format='value(messageIds[0])' \
  --message='{"account_id": "A123", "amount": 15000, "timestamp": "2024-04-05T10:00:00Z", "location": "NY"}' 2>/dev/null)"
for n in {1..5};              do NORMAL+=("$(publish "$(event_at "NORMAL$n-$RUN" 250.75)")"); done
LIMIT+=("$(publish "$(event_at "LIMIT-$RUN" 10000)")")
LARGE+=("$(publish "$(event_at "LARGE-$RUN" 48000)")")
for ago in 50 40 30 20 10 0;  do BURST+=("$(publish "$(event_at "BURST-$RUN" 40 "$ago")")"); done
for ago in 100 80 60 40 20 0; do STEADY+=("$(publish "$(event_at "STEADY-$RUN" 40 "$ago")")"); done
BROKEN+=("$(publish "$(event_at "BROKEN-$RUN" -50)")")
IDS=("$BRIEF" "${NORMAL[@]}" "${LIMIT[@]}" "${LARGE[@]}" "${BURST[@]}" "${STEADY[@]}" "${BROKEN[@]}")
ACCEPTED="$(printf '%s\n' "${IDS[@]}" | grep -cE '^[0-9]+$')"

echo; echo "Published $ACCEPTED of 21 events, waiting for the function's log (up to 3 minutes)"
LOGS='[]'
if [[ "$ACCEPTED" -gt 0 ]]; then
  for _ in {1..36}; do
    LOGS="$(entries "${IDS[@]}")"; LOGS="${LOGS:-[]}"
    [[ "$(jq 'map(.message_id) | unique | length' <<<"$LOGS")" -ge "$ACCEPTED" ]] && break
    sleep 5
  done
fi

FILES=0
row() {  # row "<scenario>" <message id>...
  local name="$1" mine flagged rule files=0 path; shift
  mine="$(jq -c --args 'map(select(.message_id as $m | $ARGS.positional | index($m))) | unique_by(.message_id)' "$@" <<<"$LOGS")"
  flagged="$(jq 'map(select(.is_anomaly)) | length' <<<"$mine")"
  rule="$(jq -r 'map(select(.is_anomaly) | .detected_rule) + map(select(.status == "REFUSED") | "refused: " + .reason) | unique | join(",") | if . == "" then "-" else . end' <<<"$mine")"
  while IFS= read -r path; do
    [[ -n "$path" && "$(stored "$path" | jq -r '.message_id // empty' 2>/dev/null)" ]] && files=$((files+1))
  done < <(jq -r '.[] | select(.is_anomaly) | .archive_path' <<<"$mine")
  FILES=$((FILES+files))
  printf '  %-26s %4s %6s %8s %9s  %s\n' "$name" "$#" "$(jq length <<<"$mine")" "$flagged" "$files" "$rule"
}
echo; printf '  %-26s %4s %6s %8s %9s  %s\n' "scenario" "sent" "logged" "flagged" "archived" "result"
row "message from the brief"     "$BRIEF"
row "normal amount"              "${NORMAL[@]}"
row "exactly \$10,000"           "${LIMIT[@]}"
row "\$48,000"                   "${LARGE[@]}"
row "burst, 6 in 50 seconds"     "${BURST[@]}"
row "steady, 6 in 100 seconds"   "${STEADY[@]}"
row "negative amount"            "${BROKEN[@]}"

flagged_ids() { jq -r --args 'map(select(.is_anomaly and (.message_id as $m | $ARGS.positional | index($m))) | .message_id) | unique | length' "$@" <<<"$LOGS"; }
echo; echo "Checks"
check "events logged"          "21" "$(jq 'map(.message_id) | unique | length' <<<"$LOGS")"
check "anomalies flagged"      "3"  "$(jq 'map(select(.is_anomaly) | .message_id) | unique | length' <<<"$LOGS")"
check "false alerts"           "0"  "$(flagged_ids "${NORMAL[@]}" "${LIMIT[@]}" "${STEADY[@]}" "${BROKEN[@]}")"
check "anomalies archived"     "3"  "$FILES"
check "brief's event filed under" "anomalies/2024/04/05" \
  "$(jq -r --arg id "$BRIEF" 'map(select(.message_id == $id)) | .[0].archive_path // "" | split("/")[:-1] | join("/")' <<<"$LOGS")"

# From the time written in the event to the time of the log entry, for the 5 normal events.
read -r MEDIAN SLOWEST < <(jq -c --args 'map(select(.message_id as $m | $ARGS.positional | index($m)))' "${NORMAL[@]}" <<<"$LOGS" \
  | "$REPO_ROOT/.venv/bin/python" -c '
import json, re, statistics, sys
from datetime import datetime
parse = lambda t: datetime.fromisoformat(re.sub(r"(\.\d{1,6})\d*", lambda m: m[1].ljust(7, "0"), t).replace("Z", "+00:00"))
times = [(parse(e["logged_at"]) - parse(e["occurred_at"])).total_seconds() for e in json.load(sys.stdin)]
print(*(f"{v:.1f}" for v in (statistics.median(times), max(times)))) if times else print("none none")')
if [[ "$SLOWEST" != "none" ]] && jq -en "$SLOWEST < 30" >/dev/null; then
  pass "$(printf '%-28s %s' "time to detect" "${MEDIAN}s median, ${SLOWEST}s slowest")"
else fail "time to detect: median $MEDIAN, slowest $SLOWEST, limit 30s"; fi

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
