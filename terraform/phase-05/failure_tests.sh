#!/usr/bin/env bash
# Phase 05: try to lose, change or destroy an audit record.
# Usage: ./scripts/phase-05/failure_tests.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-05/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 05 failure tests against gs://$BUCKET"
DETECTOR_TOKEN="$(detector_token)" || exit 1
start_function
ID="$RUN-audit"
OBJECT="$(encode "$(object_path "$ID")")"

CODE="$(send "$ID" A123 15000)"
ORIGINAL="$(versions "$ID" | jq -c '.[0]')"
if [[ "$CODE" != "200" || "$ORIGINAL" == "null" ]]; then
  echo "  HTTP $CODE and no record written, so the tests below would prove nothing"; tail -2 "$LOG" | cut -c1-300; exit 1
fi
echo "  record: $(object_path "$ID")"

echo; echo "T1: the same anomaly delivered again"
CODE="$(send "$ID" A123 15000)"
COUNT="$(versions "$ID" | jq length)"
if [[ "$CODE" == "200" && "$COUNT" == "1" ]]; then pass "acknowledged, still one version of the record"
else fail "HTTP $CODE, $COUNT versions"; fi

denied() {  # denied <method> <path> <token> "<text the error must contain>"
  local code reason
  code="$(storage "$1" "$2" "$3")"
  reason="$(jq -r '.error.message // empty' "$BODY" 2>/dev/null || cat "$BODY")"
  [[ -n "$reason" ]] || reason="$(cat "$BODY")"
  if [[ "$code" == "403" ]] && grep -qE "$4" "$BODY"; then pass "HTTP 403: $(head -1 <<<"$reason" | sed "s/@$PROJECT_ID.iam.gserviceaccount.com//" | cut -c1-110)"
  else fail "expected HTTP 403 ($4), got HTTP $code: $(head -1 <<<"$reason" | cut -c1-110)"; fi
}

echo; echo "T2: the function's identity reads a record"
denied GET "storage/v1/b/$BUCKET/o/$OBJECT" "$DETECTOR_TOKEN" "storage.objects.get"

echo; echo "T3: the function's identity deletes a record"
denied DELETE "storage/v1/b/$BUCKET/o/$OBJECT" "$DETECTOR_TOKEN" "storage.objects.delete"

echo; echo "T4: the project owner edits the amount from 15000 to 15"
storage GET "storage/v1/b/$BUCKET/o/$OBJECT?alt=media" "$OWNER_TOKEN" >/dev/null
EDITED="$(jq '.amount = 15' "$BODY")"
CODE="$(storage POST "upload/storage/v1/b/$BUCKET/o?uploadType=media&name=$OBJECT" "$OWNER_TOKEN" \
  -H 'Content-Type: application/json' --data-binary "$EDITED")"
AFTER="$(versions "$ID")"
if [[ "$CODE" == "200" && "$(jq length <<<"$AFTER")" == "2" \
  && "$(jq -r '.[0] | "\(.generation) \(.md5Hash)"' <<<"$AFTER")" == "$(jq -r '"\(.generation) \(.md5Hash)"' <<<"$ORIGINAL")" ]]; then
  pass "edit is visible: 2 versions, original unchanged"
elif [[ "$CODE" == "403" ]]; then pass "edit refused, HTTP 403"
else fail "HTTP $CODE, versions: $AFTER"; fi

echo; echo "T5: the project owner permanently deletes the original"
denied DELETE "storage/v1/b/$BUCKET/o/$OBJECT?generation=$(jq -r .generation <<<"$ORIGINAL")" "$OWNER_TOKEN" "retentionPolicyNotMet|retention policy"
stop_function

echo; echo "T6: the bucket is unavailable when an anomaly arrives"
start_function "$PROJECT_ID-no-such-bucket"
CODE="$(send "$RUN-outage" A123 15000)"
SEEN="$(logged "$RUN-outage" | jq -rs '"\(map(select(.is_anomaly)) | length) \(map(select(.status == "FAILED")) | length)"')"
if [[ "$CODE" == "500" && "$SEEN" == "1 1" ]]; then pass "anomaly still logged, HTTP 500 so Pub/Sub retries"
else fail "HTTP $CODE, anomaly and failure entries: $SEEN"; fi

echo; echo "Result: $PASS passed, $FAILED failed"
echo "Version history of the edited record:"
echo "https://console.cloud.google.com/storage/browser/_details/$BUCKET/$(object_path "$ID");tab=version_history?project=$PROJECT_ID"
[[ $FAILED -eq 0 ]]
