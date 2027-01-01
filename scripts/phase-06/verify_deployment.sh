#!/usr/bin/env bash
# Phase 06: check the deployed function and its trigger, then send one anomaly through Pub/Sub.
# Usage: ./scripts/phase-06/verify_deployment.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-06/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 06 verification for project: $PROJECT_ID"
echo "Run at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

echo; echo "Function"
INFO="$(api "https://cloudfunctions.googleapis.com/v2/projects/$PROJECT_ID/locations/$REGION/functions/$FUNCTION")"
check "state"             "ACTIVE"    "$(jq -r '.state' <<<"$INFO")"
check "runtime"           "python311" "$(jq -r '.buildConfig.runtime' <<<"$INFO")"
check "runs as"           "$DETECTOR" "$(jq -r '.serviceConfig.serviceAccountEmail' <<<"$INFO")"
check "maximum instances" "1"         "$(jq -r '.serviceConfig.maxInstanceCount' <<<"$INFO")"

echo; echo "Access"
POLICY="$(api "https://run.googleapis.com/v2/projects/$PROJECT_ID/locations/$REGION/services/$FUNCTION:getIamPolicy")"
check "may invoke it" "serviceAccount:$INVOKER" \
  "$(jq -r '[.bindings[]? | select(.role == "roles/run.invoker") | .members[]] | join(",")' <<<"$POLICY")"
if PROJECT_POLICY="$(gcloud projects get-iam-policy "$PROJECT_ID" --format=json 2>/dev/null)"; then
  check "function's project roles" "none" "$(jq -r --arg m "serviceAccount:$DETECTOR" \
    '[.bindings[] | select(.members | index($m)) | .role] | join(",") | if . == "" then "none" else . end' <<<"$PROJECT_POLICY")"
else fail "could not read the project policy"; fi

echo; echo "Trigger"
TRIGGER="$(api "https://pubsub.googleapis.com/v1/projects/$PROJECT_ID/subscriptions/$SUB")"
check "topic"                 "$TOPIC"   "$(jq -r '.topic // "" | split("/") | last // ""' <<<"$TRIGGER")"
check "delivers to"           "$URL/"    "$(jq -r '.pushConfig.pushEndpoint' <<<"$TRIGGER")"
check "signs in as"           "$INVOKER" "$(jq -r '.pushConfig.oidcToken.serviceAccountEmail' <<<"$TRIGGER")"
check "after 10 failed tries" "transactions-dead-letter" \
  "$(jq -r 'select(.deadLetterPolicy.maxDeliveryAttempts == 10) | .deadLetterPolicy.deadLetterTopic | split("/") | last' <<<"$TRIGGER")"

echo; echo "One \$15,000 event, published to the topic (up to 2 minutes)"
ID="$(gcloud pubsub topics publish "$TOPIC" --project="$PROJECT_ID" --message="$(event DEPLOYED 15000)" \
  --format='value(messageIds[0])' 2>/dev/null)"
if [[ "$ID" =~ ^[0-9]+$ ]] && ENTRY="$(find_log "$ID")"; then
  check "logged by the function" "WARNING HIGH_VALUE" "$(jq -r '"\(.severity) \(.jsonPayload.detected_rule)"' <<<"$ENTRY")"
  FILE="$(jq -r '.jsonPayload.archive_path' <<<"$ENTRY")"
  RECORD="$(api "https://storage.googleapis.com/storage/v1/b/$BUCKET/o/$(jq -rn --arg p "$FILE" '$p | @uri')?alt=media")"
  check "archived" "DEPLOYED 15000" "$(jq -r '"\(.account_id) \(.amount)"' <<<"$RECORD" 2>/dev/null)"
  echo "         $FILE"
else
  fail "message ${ID:-not published}: no log entry from the function"
fi

echo; echo "Terraform"
terraform -chdir="$TF_DIR" plan -input=false -lock=false -detailed-exitcode >/dev/null 2>&1
check "plan exit code (no drift)" "0" "$?"

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
