#!/usr/bin/env bash
# Phase 01: point gcloud at the project, enable APIs, write terraform.tfvars and install the
# contract test dependency. Safe to run again.
# Usage: ./scripts/phase-01/setup_env.sh <project-id>
set -euo pipefail

PROJECT_ID="${1:?usage: $0 <project-id>}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

for tool in gcloud terraform jq python3; do
  command -v "$tool" >/dev/null || { echo "missing tool: $tool"; exit 1; }
done

gcloud projects describe "$PROJECT_ID" --format='value(projectId)' >/dev/null
gcloud config set project "$PROJECT_ID" 2>/dev/null

echo "Enabling APIs in $PROJECT_ID (1 to 2 minutes)"
# Read from apis.tf, so the list lives in one place.
mapfile -t APIS < <(grep -oE '"[a-z]+\.googleapis\.com"' "$REPO_ROOT/terraform/phase-01/apis.tf" | tr -d '"')
gcloud services enable "${APIS[@]}" --project="$PROJECT_ID"

echo "project_id = \"$PROJECT_ID\"" > "$REPO_ROOT/terraform/phase-01/terraform.tfvars"
sed -i "s/your-project-id/$PROJECT_ID/g" "$REPO_ROOT"/docs/01-*.md

if ! { python3 -m venv "$REPO_ROOT/.venv" \
  && "$REPO_ROOT/.venv/bin/pip" install -q -r "$REPO_ROOT/tests/requirements.txt"; }; then
  rm -rf "$REPO_ROOT/.venv"
  echo "Could not build .venv. Check the error above and run this script again."
  exit 1
fi

echo "Ready. ${#APIS[@]} APIs enabled, terraform.tfvars written, test environment in .venv"
