#!/usr/bin/env bash
# Phase 05: check the audit bucket, then run 8 transactions and read back what was archived.
# Usage: ./scripts/phase-05/verify_archive.sh [project-id]
set -uo pipefail
# shellcheck source=scripts/phase-05/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

echo "Phase 05 verification for project: $PROJECT_ID"
echo "Run at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

echo; echo "Offline"
if OUT="$(cd "$REPO_ROOT" && "$PY" -m unittest discover -s tests 2>&1)"; then
  pass "$(printf '%-28s %s' "all unit tests" "$(grep -oE 'Ran [0-9]+ tests' <<<"$OUT")")"
else
  fail "unit tests"; tail -8 <<<"$OUT"
fi

echo; echo "Bucket $BUCKET"
storage GET "storage/v1/b/$BUCKET" "$OWNER_TOKEN" >/dev/null; INFO="$(cat "$BODY")"
check "versioning"            "true"     "$(jq -r '.versioning.enabled' <<<"$INFO")"
check "uniform access"        "true"     "$(jq -r '.iamConfiguration.uniformBucketLevelAccess.enabled' <<<"$INFO")"
check "public access"         "enforced" "$(jq -r '.iamConfiguration.publicAccessPrevention' <<<"$INFO")"
check "retention"             "86400s"   "$(jq -r '.retentionPolicy.retentionPeriod' <<<"$INFO")s"

echo; echo "Access"
storage GET "storage/v1/b/$BUCKET/iam" "$OWNER_TOKEN" >/dev/null
check "function's role" "roles/storage.objectCreator" \
  "$(jq -r --arg m "serviceAccount:$DETECTOR" '[.bindings[]? | select(.members | index($m)) | .role] | join(",")' "$BODY")"
check "reads and writes audited" "DATA_READ,DATA_WRITE" "$(gcloud projects get-iam-policy "$PROJECT_ID" --format=json 2>/dev/null \
  | jq -r '[.auditConfigs[]? | select(.service == "storage.googleapis.com") | .auditLogConfigs[].logType] | sort | join(",")')"

echo; echo "Archive: 1 normal, 1 high value, a burst of 6"
if DETECTOR_TOKEN="$(detector_token)"; then
  start_function
  send "$RUN-normal" NORMAL 250.75 >/dev/null
  send "$RUN-large" LARGE 15000 >/dev/null
  for n in {1..6}; do send "$RUN-burst$n" BURST 40 >/dev/null; done

  storage GET "storage/v1/b/$BUCKET/o?prefix=$(encode "anomalies/$DAY/transaction_$RUN")" "$OWNER_TOKEN" >/dev/null
  FILES="$(jq -r '.items[]?.name' "$BODY")"
  check "files for 8 transactions" "2" "$(grep -c . <<<"$FILES")"
  # shellcheck disable=SC2001  # indents every line
  sed 's/^/         /' <<<"$FILES"
  storage GET "storage/v1/b/$BUCKET/o/$(encode "$(object_path "$RUN-large")")?alt=media" "$OWNER_TOKEN" >/dev/null
  check "high-value record" 'LARGE 15000 HIGH_VALUE' "$(jq -r '"\(.account_id) \(.amount) \(.detected_rules | join("+"))"' "$BODY" 2>/dev/null)"
  check "limit stored with it" "\$10000" "\$$(jq -r '.thresholds.high_value_usd' "$BODY" 2>/dev/null)"
  check "log entry points to file" "$(object_path "$RUN-large")" "$(logged "$RUN-large" | jq -r .archive_path)"
else
  fail "no token for the function's identity, archive not tested"
fi

echo; echo "Terraform"
terraform -chdir="$TF_DIR" plan -input=false -lock=false -detailed-exitcode >/dev/null 2>&1
check "plan exit code (no drift)" "0" "$?"

echo; echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
