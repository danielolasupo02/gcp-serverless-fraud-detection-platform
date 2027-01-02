#!/usr/bin/env bash
# Phase 08: install the function's packages, move the Terraform state from phase-06 to
# phase-08 and write terraform.tfvars. Also the starting point for a new project, where there
# is no earlier state. Safe to run again.
# Usage: ./scripts/phase-08/setup.sh <project-id>
set -euo pipefail

PROJECT_ID="${1:?usage: $0 <project-id>}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OLD="$REPO_ROOT/terraform/phase-06"; NEW="$REPO_ROOT/terraform/phase-08"

"$REPO_ROOT/.venv/bin/pip" install -q -r "$REPO_ROOT/function/requirements.txt" -r "$REPO_ROOT/tests/requirements.txt"

# Moved and not copied, so only one folder can ever change the live resources.
if [[ -f "$NEW/terraform.tfstate" ]]; then
  echo "State already in terraform/phase-08"
elif [[ -f "$OLD/terraform.tfstate" ]]; then
  mv "$OLD/terraform.tfstate" "$NEW/terraform.tfstate"
  echo "State moved to terraform/phase-08"
elif compgen -G "$REPO_ROOT/terraform/phase-0[1-5]/terraform.tfstate" >/dev/null; then
  echo "State found in an earlier phase. Run scripts/phase-03, 05 and 06 setup.sh in order first."; exit 1
else
  echo "No earlier state, so this creates everything from the beginning"
fi

OPERATOR="$(gcloud config get-value account 2>/dev/null)"
[[ "$OPERATOR" == *@* ]] || { echo "No active gcloud account. Run: gcloud auth login"; exit 1; }
printf 'project_id     = "%s"\noperator_email = "%s"\n' "$PROJECT_ID" "$OPERATOR" > "$NEW/terraform.tfvars"
echo "Ready. Alerts will go to $OPERATOR. Next: terraform init and plan in terraform/phase-08"
