#!/usr/bin/env bash
# Phase 01: create a project, link billing and add a small budget.
# Usage: ./scripts/phase-01/create-project.sh [project-id]
set -euo pipefail

PROJECT_ID="${1:-txn-anomaly-$((RANDOM % 9000 + 1000))}"
BUDGET=10

BILLING="$(gcloud billing accounts list --filter='open=true' --format='value(name.basename())' --limit=1)"
if [[ -z "$BILLING" ]]; then
  echo "No open billing account. If the free trial has ended, upgrade it first:"
  echo "  https://console.cloud.google.com/billing"
  exit 1
fi

echo "Creating project $PROJECT_ID"
gcloud projects create "$PROJECT_ID" --name="Txn Anomaly Alerting"

if ! gcloud billing projects link "$PROJECT_ID" --billing-account="$BILLING" >/dev/null; then
  echo "Billing was not linked. The usual cause is the limit on projects per billing account."
  echo "Unlink one you no longer use, then run:"
  echo "  gcloud billing projects link $PROJECT_ID --billing-account=$BILLING"
  exit 1
fi
echo "Billing linked"

gcloud services enable billingbudgets.googleapis.com --project="$PROJECT_ID"
if gcloud billing budgets create --billing-account="$BILLING" --billing-project="$PROJECT_ID" \
  --display-name="$PROJECT_ID lab budget" --budget-amount="${BUDGET}USD" \
  --filter-projects="projects/$PROJECT_ID" \
  --threshold-rule=percent=0.5 --threshold-rule=percent=0.9 --threshold-rule=percent=1.0 >/dev/null 2>&1; then
  echo "Budget of \$$BUDGET created, alerts at 50%, 90% and 100%"
else
  echo "Budget not created. Add one by hand: https://console.cloud.google.com/billing/$BILLING/budgets"
fi

echo
echo "Next, run:"
echo "  export PROJECT_ID=$PROJECT_ID"
echo "  ./scripts/phase-01/setup_env.sh \"\$PROJECT_ID\""
