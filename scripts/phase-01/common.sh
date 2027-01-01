#!/usr/bin/env bash
# Phase 01: settings and helpers shared by verify_ingestion.sh and failure_tests.sh.
# shellcheck disable=SC2034  # the variables are used by the scripts that source this file

PROJECT_ID="${1:-${PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}}"
[[ -z "$PROJECT_ID" ]] && { echo "usage: $0 <project-id>"; exit 1; }

TOPIC="transactions-topic"
SCHEMA="transaction-event"
REGION="us-central1"
PUBLISHER="transaction-publisher@${PROJECT_ID}.iam.gserviceaccount.com"
PHASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$PHASE_DIR/../.." && pwd)"
TF_DIR="$REPO_ROOT/terraform/phase-01"
PASS=0; FAILED=0

pass() { printf '  [PASS] %s\n' "$*"; PASS=$((PASS+1)); }
fail() { printf '  [FAIL] %s\n' "$*"; FAILED=$((FAILED+1)); }

check() {  # check "<description>" "<expected>" "<actual>"
  if [[ "$2" == "$3" ]]; then pass "$(printf '%-26s %s' "$1" "$3")"
  else fail "$(printf '%-26s expected %s, got %s' "$1" "$2" "${3:-<empty>}")"; fi
}

publish() {  # publish '<message>'  prints the message id, or the error if it is refused
  local err rc; err="$(mktemp)"
  gcloud pubsub topics publish "$TOPIC" --project="$PROJECT_ID" --message="$1" \
    --format='value(messageIds[0])' 2>"$err"; rc=$?
  [[ $rc -ne 0 ]] && cat "$err"
  rm -f "$err"
  return $rc
}
