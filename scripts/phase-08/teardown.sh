#!/usr/bin/env bash
# Phase 08: destroy everything Terraform manages, audit records included. The project stays.
# Usage: ./scripts/phase-08/teardown.sh --yes-destroy <project-id>
set -euo pipefail

TF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../terraform/phase-08" && pwd)"
[[ "${1:-}" == "--yes-destroy" && -n "${2:-}" ]] || { sed -n '2,3p' "$0" | sed 's/^# //'; exit 1; }
CURRENT="$(terraform -chdir="$TF_DIR" output -raw project_id)"
[[ "$2" == "$CURRENT" ]] || { echo "Refusing: $2 does not match Terraform project $CURRENT"; exit 1; }

echo "Destroying the function, topics, identities, alerts and ALL audit records in $2 in 10 seconds. Ctrl+C to abort."
sleep 10
# The retention policy protects every record, so it has to be removed before the destroy.
OFF=(-var audit_retention_days=0 -var audit_force_destroy=true)
terraform -chdir="$TF_DIR" apply -input=false -auto-approve "${OFF[@]}"
terraform -chdir="$TF_DIR" destroy -input=false -auto-approve "${OFF[@]}"
