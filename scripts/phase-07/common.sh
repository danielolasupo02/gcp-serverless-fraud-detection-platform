#!/usr/bin/env bash
# Phase 07: helpers for the end-to-end tests, on top of the Phase 06 settings.
# Events go in through Pub/Sub, and results are read from Cloud Logging and Cloud Storage.

# shellcheck source=scripts/phase-06/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/../phase-06/common.sh"
# The function remembers recent transactions between runs, so each run uses its own accounts.
# shellcheck disable=SC2034  # used by the scripts that source this file
RUN="$(date +%s)"

event_at() {  # event_at <account> <amount> [seconds ago]
  jq -nc --arg a "$1" --argjson v "$2" --arg t "$(date -u -d "-${3:-0} seconds" +%Y-%m-%dT%H:%M:%S.%3NZ)" \
    '{account_id: $a, amount: $v, timestamp: $t, location: "NY"}'
}

publish() {  # publish '<event>'  prints the message id
  api "https://pubsub.googleapis.com/v1/projects/$PROJECT_ID/topics/$TOPIC:publish" \
    -H 'Content-Type: application/json' \
    -d "{\"messages\": [{\"data\": \"$(printf '%s' "$1" | base64 -w0)\"}]}" | jq -r '.messageIds[0] // empty'
}

entries() {  # entries <message id>...  every log entry the function wrote for them, as a JSON list
  local ids
  ids="$(printf '"%s" OR ' "$@")"
  gcloud logging read "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"$FUNCTION\" AND jsonPayload.message_id=(${ids% OR })" \
    --project="$PROJECT_ID" --freshness=1h --limit=300 --format=json 2>/dev/null \
    | jq -c '[.[] | .jsonPayload + {severity, logged_at: .timestamp}]'
}

stored() {  # stored <path> [versions]  the archived record, or how many versions of it exist
  local path; path="$(jq -rn --arg p "$1" '$p | @uri')"
  if [[ "${2:-}" == "versions" ]]; then
    api "https://storage.googleapis.com/storage/v1/b/$BUCKET/o?versions=true&prefix=$path" | jq '.items // [] | length'
  else
    api "https://storage.googleapis.com/storage/v1/b/$BUCKET/o/$path?alt=media"
  fi
}
