# Phase 1: Event Schema and Pub/Sub Topic

## Objective
Define the transaction event and create the Pub/Sub topic that receives it, and prove
that a malformed event is refused before it can reach the detection function.

## What Was Built
- `transactions-topic`, with a schema enforced on every publish
- JSON Schema with the full contract, and an Avro schema that Pub/Sub enforces
- `transaction-publisher` service account that can publish to this one topic
- 10 offline contract tests, 12 live checks and 4 negative tests
- $10 project budget with alerts at 50%, 90% and 100%

## Configuration

| Item | Value |
|---|---|
| Project | `your-project-id` |
| Topic schema | `transaction-event`, Avro, JSON encoding |
| Replay window | 7 days |
| Messages stored in | `us-central1` only |
| Publisher role | `roles/pubsub.publisher`, on the topic only |

| Field | Pub/Sub checks (Avro) | The function will also check (JSON Schema) |
|---|---|---|
| `account_id` | Text | 1 to 64 letters, digits, `_` or `-` |
| `amount` | Number | Above zero |
| `timestamp` | Text | RFC 3339 with a time zone |
| `location` | Text | 1 to 64 characters |

**Why two schemas?** Pub/Sub accepts Avro or Protocol Buffers, not JSON Schema. Avro
checks types, so an amount of -50 still passes. The JSON Schema catches it in Phase 2. A
test fails if the two files stop matching.

**Why refuse at publish time?** The sender gets the error immediately. Otherwise a bad
event would sit in the queue and fail on every retry.

## Build

```bash
cd terraform/phase-01
terraform init
terraform plan -out=phase01.tfplan   # 17 to add
terraform apply phase01.tfplan
```

## Verification

| Check | Result |
|---|---|
| `verify_ingestion.sh` | `12 passed, 0 failed` |
| Two events sent and read back | Content unchanged |
| `failure_tests.sh` | `4 passed, 0 failed` |

### Screenshots

**Event schema registered in Pub/Sub**
![Transaction schema](../screenshots/01-transaction-schema.png)

**Topic with schema, retention and storage region**
![Topic details](../screenshots/02-topic-details.png)

**Contract, topic and live events checked**
![Verification passes](../screenshots/03-verify-ingestion-pass.png)

**Malformed and anonymous events refused**
![Failure tests pass](../screenshots/04-ingestion-failure-tests-pass.png)

## Notes & Issues
### Issue: billing could not be linked to the new project
**Symptom:** `Cloud billing quota exceeded`, then `setup_env.sh` failed to enable APIs.

**Cause:** The billing account had reached its limit on linked projects.

**Fix:** Unlinked a finished lab project and made `create-project.sh` safe to rerun.

**Lesson:** Setup scripts should be able to resume after a partial failure.
## Decisions

1. **Terraform instead of `gcloud pubsub topics create`.** The topic, schema and access
   are reviewed as one plan, and drift shows up.
2. **Unknown fields break the contract.** A card number added by mistake should not end up
   in an audit log.
3. **Seven-day replay.** After a fix to the detection rules, past transactions can be run
   again.
4. **Amount as a number, as the brief sets it.** Fine for comparing with a threshold. A
   ledger would use whole cents.
