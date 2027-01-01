#!/usr/bin/env bash
# Phase 03: install the function's packages, move the Terraform state from phase-01 to
# phase-03 and write terraform.tfvars. Safe to run again.
# Usage: ./scripts/phase-03/setup.sh <project-id>
set -euo pipefail

PROJECT_ID="${1:?usage: $0 <project-id>}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OLD="$REPO_ROOT/terraform/phase-01"; NEW="$REPO_ROOT/terraform/phase-03"

"$REPO_ROOT/.venv/bin/pip" install -q -r "$REPO_ROOT/function/requirements.txt" -r "$REPO_ROOT/tests/requirements.txt"

# Moved and not copied, so only one folder can ever change the live resources.
if [[ -f "$NEW/terraform.tfstate" ]]; then
  echo "State already in terraform/phase-03"
elif [[ -f "$OLD/terraform.tfstate" ]]; then
  mv "$OLD/terraform.tfstate" "$NEW/terraform.tfstate"
  echo "State moved to terraform/phase-03"
else
  echo "No state in terraform/phase-01. Apply Phase 01 first."; exit 1
fi

OPERATOR="$(gcloud config get-value account 2>/dev/null)"
[[ "$OPERATOR" == *@* ]] || { echo "No active gcloud account. Run: gcloud auth login"; exit 1; }
printf 'project_id     = "%s"\noperator_email = "%s"\n' "$PROJECT_ID" "$OPERATOR" > "$NEW/terraform.tfvars"
echo "Ready. Next: terraform init and plan in terraform/phase-03"
