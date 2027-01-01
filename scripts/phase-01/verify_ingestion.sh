#!/usr/bin/env bash
# Phase 01: check the contract and the live topic, then send two events and read them back.
# Creates a temporary subscription and removes it at the end.
# Usage: ./scripts/phase-01/verify_ingestion.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-01/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

SUB="verify-phase01-$(date +%s)"
trap 'gcloud pubsub subscriptions delete "$SUB" --project="$PROJECT_ID" >/dev/null 2>&1' EXIT

echo "Phase 01 verification for project: $PROJECT_ID"
echo "Run at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

echo; echo "Contract"
PY="$REPO_ROOT/.venv/bin/python"; [[ -x "$PY" ]] || PY=python3
if OUT="$(cd "$REPO_ROOT" && "$PY" -m unittest discover -s tests 2>&1)"; then
  pass "$(printf '%-26s %s' "contract tests" "$(grep -oE 'Ran [0-9]+ tests' <<<"$OUT"), Avro matches JSON Schema")"
else
  fail "contract tests"; tail -8 <<<"$OUT"
fi

echo; echo "Topic"
JSON="$(gcloud pubsub topics describe "$TOPIC" --project="$PROJECT_ID" --format=json 2>/dev/null)"
check "schema enforced"  "$SCHEMA"  "$(jq -r '.schemaSettings.schema // "" | split("/") | last // ""' <<<"$JSON")"
check "encoding"         "JSON"     "$(jq -r '.schemaSettings.encoding // ""' <<<"$JSON")"
check "replay window"    "604800s"  "$(jq -r '.messageRetentionDuration // ""' <<<"$JSON")"
check "messages stored in" "$REGION" "$(jq -r '.messageStoragePolicy.allowedPersistenceRegions // [] | join(",")' <<<"$JSON")"

echo; echo "Access"
GOT="$(gcloud pubsub topics get-iam-policy "$TOPIC" --project="$PROJECT_ID" --format=json \
  | jq -r '[.bindings[]? | .role as $r | .members[] | "\($r) \(.)"] | join(",")')"
if [[ "$GOT" == "roles/pubsub.publisher serviceAccount:$PUBLISHER" ]]; then
  pass "$(printf '%-26s %s' "only identity on the topic" "${PUBLISHER%%@*} (publisher)")"
else
  fail "identities on the topic: ${GOT:-none}"
fi

echo; echo "Live events"
if gcloud pubsub subscriptions create "$SUB" --topic="$TOPIC" --project="$PROJECT_ID" >/dev/null 2>&1; then
  declare -A SENT
  for name in normal high-value; do
    ID="$(publish "$(cat "$REPO_ROOT/samples/$name.json")")"
    if [[ "$ID" =~ ^[0-9]+$ ]]; then
      SENT[$name]="$ID"; pass "$(printf '%-26s id %s' "$name event accepted" "$ID")"
    else
      fail "$name event refused: $(tail -1 <<<"$ID" | cut -c1-150)"
    fi
  done

  # One pull may return only part of the backlog, so keep pulling for up to a minute.
  RECEIVED='[]'
  for _ in {1..12}; do
    BATCH="$(gcloud pubsub subscriptions pull "$SUB" --project="$PROJECT_ID" --auto-ack --limit=10 --format=json 2>/dev/null)"
    RECEIVED="$(jq -s 'add | unique_by(.message.messageId)' <<<"$RECEIVED ${BATCH:-[]}")"
    [[ "$(jq length <<<"$RECEIVED")" -ge 2 ]] && break
    sleep 5
  done

  for name in normal high-value; do
    MSG="$(jq -c --arg id "${SENT[$name]:-none}" '.[] | select(.message.messageId == $id) | .message' <<<"$RECEIVED")"
    WANT="$(jq -cS . "$REPO_ROOT/samples/$name.json")"
    DATA="$(jq -r '.data // ""' <<<"${MSG:-null}" | base64 -d 2>/dev/null | jq -cS . 2>/dev/null)"
    if [[ -n "$DATA" && "$DATA" == "$WANT" ]]; then
      pass "$(printf '%-26s %s' "$name event received" "$(jq -r '"\(.account_id)  $\(.amount)  \(.location)"' <<<"$DATA")")"
    else
      fail "$name event not received unchanged: ${DATA:-nothing}"
    fi
  done
  REV="$(jq -r '[.[].message.attributes.googclient_schemarevisionid // empty] | unique | join(",")' <<<"$RECEIVED")"
  if [[ "$REV" =~ ^[0-9a-f]{8}$ ]]; then pass "$(printf '%-26s revision %s' "validated by Pub/Sub" "$REV")"
  else fail "schema revision on received events: ${REV:-none}"; fi
else
  fail "could not create a temporary subscription on $TOPIC"
fi

echo; echo "Terraform"
terraform -chdir="$TF_DIR" plan -input=false -lock=false -detailed-exitcode >/dev/null 2>&1
check "plan exit code (no drift)" "0" "$?"

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
