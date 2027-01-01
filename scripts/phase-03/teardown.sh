#!/usr/bin/env bash
# Phase 03: destroy everything Terraform manages. The project and its APIs stay.
# Usage: ./scripts/phase-03/teardown.sh --yes-destroy <project-id>
set -euo pipefail

TF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../terraform/phase-03" && pwd)"
[[ "${1:-}" == "--yes-destroy" && -n "${2:-}" ]] || { sed -n '2,3p' "$0" | sed 's/^# //'; exit 1; }
CURRENT="$(terraform -chdir="$TF_DIR" output -raw project_id)"
[[ "$2" == "$CURRENT" ]] || { echo "Refusing: $2 does not match Terraform project $CURRENT"; exit 1; }

echo "Destroying the topic, schema and service accounts in $2 in 10 seconds. Ctrl+C to abort."
sleep 10
terraform -chdir="$TF_DIR" destroy -input=false -auto-approve
