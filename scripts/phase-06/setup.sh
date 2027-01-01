#!/usr/bin/env bash
# Phase 06: install the function's packages, move the Terraform state from phase-05 to
# phase-06 and write terraform.tfvars. Safe to run again.
# Usage: ./scripts/phase-06/setup.sh <project-id>
set -euo pipefail

PROJECT_ID="${1:?usage: $0 <project-id>}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OLD="$REPO_ROOT/terraform/phase-05"; NEW="$REPO_ROOT/terraform/phase-06"

"$REPO_ROOT/.venv/bin/pip" install -q -r "$REPO_ROOT/function/requirements.txt" -r "$REPO_ROOT/tests/requirements.txt"

# Moved and not copied, so only one folder can ever change the live resources.
if [[ -f "$NEW/terraform.tfstate" ]]; then
  echo "State already in terraform/phase-06"
elif [[ -f "$OLD/terraform.tfstate" ]]; then
  mv "$OLD/terraform.tfstate" "$NEW/terraform.tfstate"
  echo "State moved to terraform/phase-06"
else
  echo "No state in terraform/phase-05. Apply Phase 05 first."; exit 1
fi

OPERATOR="$(gcloud config get-value account 2>/dev/null)"
[[ "$OPERATOR" == *@* ]] || { echo "No active gcloud account. Run: gcloud auth login"; exit 1; }
printf 'project_id     = "%s"\noperator_email = "%s"\n' "$PROJECT_ID" "$OPERATOR" > "$NEW/terraform.tfvars"
sed -i "s/your-project-id/$PROJECT_ID/g" "$REPO_ROOT"/docs/06-*.md
grep -qx ".build/" "$REPO_ROOT/.gitignore" || echo ".build/" >> "$REPO_ROOT/.gitignore"
echo "Ready. Next: terraform init and plan in terraform/phase-06"
