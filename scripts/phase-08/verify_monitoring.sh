#!/usr/bin/env bash
# Phase 08: check the metric and alerts, then send 12 anomalies and wait for the alert to open.
# Usage: ./scripts/phase-08/verify_monitoring.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-08/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 08 verification for project: $PROJECT_ID"
echo "Run at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

echo; echo "Metric"
INFO="$(api "https://logging.googleapis.com/v2/projects/$PROJECT_ID/metrics/$METRIC")"
check "counts"   "jsonPayload.is_anomaly=true" "$(jq -r '.filter // ""' <<<"$INFO" | grep -o 'jsonPayload.*')"
check "split by" "rule" "$(jq -r '[.metricDescriptor.labels[]?.key] | join(",")' <<<"$INFO")"

echo; echo "Alerts"
ALERT="$(policy "$POLICY_NAME")"
CONDITION="$(jq -c '.conditions[0].conditionThreshold' <<<"${ALERT:-null}")"
check "anomaly alert" "more than 10 in 300s" \
  "$(jq -r 'if .comparison == "COMPARISON_GT" then "more than \(.thresholdValue) in \(.aggregations[0].alignmentPeriod)" else "\(.comparison)" end' <<<"$CONDITION")"
CHANNEL="$(api "https://monitoring.googleapis.com/v3/$(jq -r '.notificationChannels[0] // "none"' <<<"${ALERT:-null}")")"
check "notifies" "email, enabled" "$(jq -r '"\(.type), \(if .enabled == false then "disabled" else "enabled" end)"' <<<"$CHANNEL")"
check "runbook in the email" "4 steps" "$(jq -r '.documentation.content // ""' <<<"${ALERT:-null}" | grep -cE '^[0-9]\.') steps"
check "dead-letter alert" "more than 0" \
  "more than $(policy "Transactions could not be processed" | jq -r '.conditions[0].conditionThreshold.thresholdValue // 0')"

echo; echo "12 anomalies of \$15,000, sent through the live pipeline"
need_quiet_start
START="$(date +%s)"
SENT="$(send_anomalies 12 ALARM)"
check "events published" "12" "$SENT"
OPENED=0
for _ in {1..60}; do  # up to 10 minutes
  OPENED="$(open_alerts)"; [[ "$OPENED" =~ ^[1-9] ]] && break
  sleep 10
done
TOOK=$(( $(date +%s) - START ))
if [[ "$OPENED" =~ ^[1-9] ]]; then pass "$(printf '%-28s %s' "alert opened" "$TOOK seconds after the first event")"
else fail "no alert within 10 minutes, open alerts: $OPENED"; fi
check "anomalies counted" "12" "$(wait_for_count 12 "$START")"

echo; echo "Terraform"
terraform -chdir="$TF_DIR" plan -input=false -lock=false -detailed-exitcode >/dev/null 2>&1
check "plan exit code (no drift)" "0" "$?"

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
