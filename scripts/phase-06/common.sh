#!/usr/bin/env bash
# Phase 06: settings and helpers shared by verify_deployment.sh and failure_tests.sh.
# Everything here runs against the deployed function.
# shellcheck disable=SC2034  # the variables are used by the scripts that source this file

PROJECT_ID="${1:-${PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}}"
[[ -z "$PROJECT_ID" ]] && { echo "usage: $0 <project-id>"; exit 1; }

REGION="us-central1"
FUNCTION="detect-anomalies"
TOPIC="transactions-topic"
SUB="transactions-to-function"
BUCKET="$PROJECT_ID-anomaly-audit"
SA_DOMAIN="$PROJECT_ID.iam.gserviceaccount.com"
INVOKER="transaction-invoker@$SA_DOMAIN"
PUBLISHER="transaction-publisher@$SA_DOMAIN"
DETECTOR="anomaly-detector@$SA_DOMAIN"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TF_DIR="$REPO_ROOT/terraform/phase-06"
BODY="$(mktemp)"; trap 'rm -f "$BODY"' EXIT
PASS=0; FAILED=0

pass() { printf '  [PASS] %s\n' "$*"; PASS=$((PASS+1)); }
fail() { printf '  [FAIL] %s\n' "$*"; FAILED=$((FAILED+1)); }

check() {  # check "<description>" "<expected>" "<actual>"
  if [[ "$2" == "$3" ]]; then pass "$(printf '%-28s %s' "$1" "$3")"
  else fail "$(printf '%-28s expected %s, got %s' "$1" "$2" "${3:-<empty>}")"; fi
}

URL="$(terraform -chdir="$TF_DIR" output -raw function_url 2>/dev/null)"
[[ "$URL" == https://* ]] || { echo "No function_url in terraform/phase-06. Apply it first."; exit 1; }
OWNER_TOKEN="$(gcloud auth print-access-token 2>/dev/null)"
[[ -n "$OWNER_TOKEN" ]] || { echo "No active gcloud login. Run: gcloud auth login"; exit 1; }

api() {  # api <url> [extra curl arguments]  calls a Google API as the operator, prints the JSON
  local url="$1"; shift
  curl -s -m 20 -H "Authorization: Bearer $OWNER_TOKEN" -H "X-Goog-User-Project: $PROJECT_ID" "$@" "$url"
}

get_token() {  # get_token <service account>  a Google-signed ID token for the function
  local token
  for _ in {1..12}; do
    token="$(api "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/$1:generateIdToken" \
      -H 'Content-Type: application/json' \
      -d "$(jq -nc --arg a "$URL" '{audience: $a, includeEmail: true}')" | jq -r '.token // empty' 2>/dev/null)"
    [[ -n "$token" ]] && { echo "$token"; return 0; }
    sleep 10
  done
  echo "Could not get a token for $1" >&2; return 1
}

event() {  # event <account> <amount>
  jq -nc --arg a "$1" --argjson v "$2" --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{account_id: $a, amount: $v, timestamp: $t, location: "NY"}'
}

call() {  # call <message id> [token]  sends a push request straight to the function, prints the HTTP status
  local data auth=()
  data="$(event DIRECT 50 | base64 -w0)"
  [[ $# -gt 1 ]] && auth=(-H "Authorization: Bearer $2")
  curl -s -m 60 -o "$BODY" -w '%{http_code}' "${auth[@]}" -H 'Content-Type: application/json' \
    -d "{\"message\": {\"messageId\": \"$1\", \"data\": \"$data\", \"publishTime\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}, \"subscription\": \"projects/$PROJECT_ID/subscriptions/$SUB\"}" "$URL/"
}

find_log() {  # find_log <message id> [attempts]  the function's log entry for one message, as JSON
  local entry
  for (( i = 0; i < ${2:-24}; i++ )); do  # entries take a few seconds to become searchable
    entry="$(gcloud logging read "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"$FUNCTION\" AND jsonPayload.message_id=\"$1\"" \
      --project="$PROJECT_ID" --freshness=1h --limit=1 --format=json 2>/dev/null | jq -c '.[0] // empty')"
    [[ -n "$entry" ]] && { echo "$entry"; return 0; }
    sleep 5
  done
  return 1
}
