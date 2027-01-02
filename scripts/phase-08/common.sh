#!/usr/bin/env bash
# Phase 08: helpers for the alert tests, on top of the Phase 06 and 07 helpers.

# shellcheck source=scripts/phase-07/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/../phase-07/common.sh"
MONITORING="https://monitoring.googleapis.com/v3/projects/$PROJECT_ID"
METRIC="transaction_anomalies"
POLICY_NAME="More than 10 transaction anomalies in 5 minutes"

policy() {  # policy "<display name>"  one alert policy as JSON
  api "$MONITORING/alertPolicies?pageSize=100" | jq -c --arg n "$1" '[.alertPolicies[]? | select(.displayName == $n)][0] // empty'
}

count_since() {  # count_since <epoch seconds>  anomalies counted by the metric since then, or "error"
  api "$MONITORING/timeSeries" -G \
    --data-urlencode "filter=metric.type=\"logging.googleapis.com/user/$METRIC\" AND resource.type=\"cloud_run_revision\"" \
    --data-urlencode "interval.startTime=$(date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ)" \
    --data-urlencode "interval.endTime=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    | jq -r 'if .error.status == "NOT_FOUND" then 0 elif .error then "error" else [.timeSeries[]?.points[]?.value.int64Value | tonumber] | add // 0 end' 2>/dev/null || echo "error"
}

open_alerts() {  # how many alerts are open for the anomaly policy, or "error"
  api "$MONITORING/alerts" -G --data-urlencode 'filter=state="OPEN"' \
    | jq -r --arg n "$POLICY_NAME" 'if .error then "error" else [.alerts[]? | select(.policy.displayName == $n and .state == "OPEN")] | length end' 2>/dev/null || echo "error"
}

need_quiet_start() {  # the result is only meaningful with no open alert and an empty 5-minute window
  local open recent
  open="$(open_alerts)"
  if [[ "$open" != "0" ]]; then
    echo "  Open alerts: $open. An alert from an earlier run closes by itself within about 40 minutes. Try again then."
    exit 1
  fi
  for _ in {1..30}; do
    recent="$(count_since $(( $(date +%s) - 420 )))"
    [[ "$recent" == "0" ]] && return 0
    sleep 20
  done
  echo "  Anomalies are still arriving from somewhere else ($recent in the last 7 minutes), so this cannot be tested now."
  exit 1
}

send_anomalies() {  # send_anomalies <count> <label>  each on its own account
  local n sent=0
  for (( n = 1; n <= $1; n++ )); do
    [[ -n "$(publish "$(event_at "$2$n-$RUN" 15000)")" ]] && sent=$((sent+1))
  done
  echo "$sent"
}

wait_for_count() {  # wait_for_count <at least> <since>  prints the last count
  local got=0
  for _ in {1..30}; do
    got="$(count_since "$2")"
    [[ "$got" =~ ^[0-9]+$ ]] && (( got >= $1 )) && break
    sleep 10
  done
  echo "$got"
}
