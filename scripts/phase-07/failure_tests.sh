#!/usr/bin/env bash
# Phase 07: break the live pipeline and check that nothing is lost or counted twice.
# T4 takes away the function's access to the audit bucket for a few minutes, then restores it.
# Takes 5 to 15 minutes, mostly waiting for IAM changes and retries.
# Usage: ./scripts/phase-07/failure_tests.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-07/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

ROLE="roles/storage.objectCreator"
ACCESS_REMOVED=0
access() {  # access add | remove   the function's role on the audit bucket
  gcloud storage buckets "$1-iam-policy-binding" "gs://$BUCKET" --member="serviceAccount:$DETECTOR" \
    --role="$ROLE" --project="$PROJECT_ID" >/dev/null 2>&1
}
restore() {
  [[ $ACCESS_REMOVED -eq 0 ]] && return
  if access add; then ACCESS_REMOVED=0
  else
    echo "COULD NOT RESTORE ACCESS. Run: terraform -chdir=terraform/phase-06 apply" >&2
  fi
}
trap 'restore; rm -f "$BODY"' EXIT
trap 'exit 130' INT TERM

can_write() {  # asks Cloud Storage, as the function's identity
  local token
  token="$(api "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/$DETECTOR:generateAccessToken" \
    -H 'Content-Type: application/json' -d '{"scope": ["https://www.googleapis.com/auth/cloud-platform"]}' | jq -r '.accessToken // empty')"
  [[ -n "$token" ]] || { echo "unknown"; return; }
  curl -s -m 20 -H "Authorization: Bearer $token" \
    "https://storage.googleapis.com/storage/v1/b/$BUCKET/iam/testPermissions?permissions=storage.objects.create" \
    | jq -r 'if .error then "unknown" elif .permissions then "yes" else "no" end'
}
wait_for_access() {  # wait_for_access yes | no   three answers in a row, because IAM settles gradually
  local streak=0
  for _ in {1..60}; do
    if [[ "$(can_write)" == "$1" ]]; then streak=$((streak+1)); else streak=0; fi
    (( streak >= 3 )) && return 0
    sleep 10
  done
  return 1
}
wait_for() {  # wait_for <message id> <attempts> '<jq condition>'  until one of its log entries matches
  for (( n = 0; n < $2; n++ )); do
    jq -e "map(select($3)) | length > 0" <<<"$(entries "$1")" >/dev/null 2>&1 && return 0
    sleep 10
  done
  return 1
}

echo "Phase 07 failure tests against the live pipeline ($PROJECT_ID)"

echo; echo "T1: amount sent as text"
REPLY="$(api "https://pubsub.googleapis.com/v1/projects/$PROJECT_ID/topics/$TOPIC:publish" -H 'Content-Type: application/json' \
  -d "{\"messages\": [{\"data\": \"$(event_at "TEXT-$RUN" 1 | jq -c '.amount = "15000"' | base64 -w0)\"}]}")"
if [[ "$(jq -r '.error.status // empty' <<<"$REPLY")" == "INVALID_ARGUMENT" ]]; then pass "refused by the topic, never queued"
else fail "topic answered: $(head -c 200 <<<"$REPLY")"; fi

echo; echo "T2: negative amount, which the topic accepts"
BAD="$(publish "$(event_at "BAD-$RUN" -50)")"
if [[ -n "$BAD" ]] && wait_for "$BAD" 12 '.status == "REFUSED"'; then pass "refused by the function"
else fail "message ${BAD:-not published}: no refusal in the log"; fi

echo; echo "T3: one anomaly delivered 3 times"
TOKEN="$(get_token "$INVOKER")"
TWIN="p07-$RUN-twin"
DATA="$(event_at "TWIN-$RUN" 15000 | base64 -w0)"; CODES=""
for _ in 1 2 3; do
  CODES+="$(curl -s -m 60 -o /dev/null -w '%{http_code} ' -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
    -d "{\"message\": {\"messageId\": \"$TWIN\", \"data\": \"$DATA\", \"publishTime\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}, \"subscription\": \"projects/$PROJECT_ID/subscriptions/$SUB\"}" "$URL/")"
done
FILE="anomalies/$(date -u +%Y/%m/%d)/transaction_$TWIN.json"
COUNT="$(stored "$FILE" versions)"
if [[ "$CODES" == "200 200 200 " && "$COUNT" == "1" ]]; then pass "3 deliveries accepted, 1 audit record, 1 version"
else fail "HTTP $CODES, versions: $COUNT"; fi

echo; echo "T4: the audit bucket becomes unavailable"
if access remove; then
  ACCESS_REMOVED=1
  echo "  $(date -u +%H:%M:%S) access removed, waiting for it to take effect"
  if wait_for_access no; then
    LOST="$(publish "$(event_at "OUTAGE-$RUN" 15000)")"
    echo "  $(date -u +%H:%M:%S) \$15,000 event published"
    if wait_for "$LOST" 18 '.is_anomaly and .archive_path == "NONE"' && wait_for "$LOST" 6 '.status == "FAILED"'; then
      pass "anomaly still logged during the outage, delivery marked as failed"
    else fail "message $LOST: expected an anomaly without a file, then a failure"; fi
    restore
    echo "  $(date -u +%H:%M:%S) access restored, waiting for Pub/Sub to retry"
    if wait_for "$LOST" 60 '.is_anomaly and .archive_path != "NONE"'; then
      TRIES="$(entries "$LOST" | jq 'map(select(.is_anomaly)) | length')"
      FILE="$(entries "$LOST" | jq -r 'map(select(.is_anomaly and .archive_path != "NONE")) | .[0].archive_path')"
      if [[ "$(stored "$FILE" | jq -r '.amount' 2>/dev/null)" == "15000" && "$(stored "$FILE" versions)" == "1" ]]; then
        pass "archived after recovery on delivery $TRIES, nothing lost"
      else fail "log says archived, but the record is missing or duplicated: $FILE"; fi
    else fail "message $LOST was not archived within 10 minutes"; fi
  else fail "access was still working after 10 minutes, outage not tested"; fi
else fail "could not change access to the bucket, outage not tested"; fi
restore

echo; echo "T5: after the recovery"
AGAIN="$(entries "$BAD" | jq length)"
STUCK="$(gcloud pubsub subscriptions pull transactions-dead-letter-review --project="$PROJECT_ID" --limit=10 --format=json 2>/dev/null | jq length)"
if [[ "$AGAIN" == "1" && "$STUCK" == "0" ]]; then pass "bad event from T2 was never retried, dead-letter queue is empty"
else fail "T2 event logged $AGAIN times, dead-letter messages: ${STUCK:-unknown}"; fi
if wait_for_access yes; then pass "the function can write to the bucket again"
else fail "access not restored. Run: terraform -chdir=terraform/phase-06 apply"; fi

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
