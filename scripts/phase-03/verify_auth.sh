#!/usr/bin/env bash
# Phase 03: check the invoker identity, then call the function with a real Google-signed token.
# Usage: ./scripts/phase-03/verify_auth.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-03/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 03 verification for project: $PROJECT_ID"
echo "Run at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

echo; echo "Offline"
if OUT="$(cd "$REPO_ROOT" && "$PY" -m unittest discover -s tests 2>&1)"; then
  pass "$(printf '%-26s %s' "all unit tests" "$(grep -oE 'Ran [0-9]+ tests' <<<"$OUT")")"
else
  fail "unit tests"; tail -8 <<<"$OUT"
fi

echo; echo "Invoker identity"
check "service account" "$INVOKER" \
  "$(gcloud iam service-accounts describe "$INVOKER" --project="$PROJECT_ID" --format='value(email)' 2>/dev/null)"
if KEYS="$(gcloud iam service-accounts keys list --iam-account="$INVOKER" --project="$PROJECT_ID" --managed-by=user --format='value(name)' 2>/dev/null)"; then
  check "downloadable keys" "0" "$(grep -c . <<<"$KEYS")"
else fail "could not list keys"; fi
if POLICY="$(gcloud projects get-iam-policy "$PROJECT_ID" --format=json 2>/dev/null)"; then
  check "roles on the project" "none" \
    "$(jq -r --arg m "serviceAccount:$INVOKER" '[.bindings[] | select(.members | index($m)) | .role] | join(",") | if . == "" then "none" else . end' <<<"$POLICY")"
else fail "could not read the project policy"; fi

echo; echo "Google-signed token (can take a few minutes after the first apply)"
if TOKEN="$(get_token "$INVOKER" "$AUDIENCE")"; then
  start_function
  check "issuer"   "https://accounts.google.com" "$(claim "$TOKEN" iss)"
  check "audience" "$AUDIENCE" "$(claim "$TOKEN" aud)"
  check "email"    "$INVOKER"  "$(claim "$TOKEN" email)"
  LIFE=$(( $(claim "$TOKEN" exp) - $(claim "$TOKEN" iat) ))
  if (( LIFE > 0 && LIFE <= 3600 )); then pass "$(printf '%-26s %s' "lifetime" "$((LIFE / 60)) minutes")"
  else fail "lifetime ${LIFE}s is longer than an hour"; fi

  echo; echo "Calls to the function"
  check "with the token"    "HTTP 200" "HTTP $(call with-token "$TOKEN")"
  check "event processed"   "PROCESSED HIGH_VALUE" "$(logged with-token status) $(logged with-token detected_rule)"
  check "without the token" "HTTP 401" "HTTP $(call without-token)"
else
  fail "no token, so the function was not called"
fi

echo; echo "Terraform"
terraform -chdir="$TF_DIR" plan -input=false -lock=false -detailed-exitcode >/dev/null 2>&1
check "plan exit code (no drift)" "0" "$?"

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
