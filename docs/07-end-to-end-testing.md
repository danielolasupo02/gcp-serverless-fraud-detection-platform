# Phase 7: End-to-End Testing

## Objective
Send real events through the live pipeline, follow each one from Pub/Sub to the log and the
audit bucket, then break storage on purpose and prove that no anomaly is lost.

## What Was Built
- `verify_pipeline.sh`, which publishes 21 events across 7 scenarios and checks every result
- `failure_tests.sh`, which removes the function's access to storage and then restores it
- No new infrastructure

## Scenarios

| Scenario | Events | Expected |
|---|---|---|
| The brief's own message | 1 | Flagged, archived under `2024/04/05` |
| Normal amount | 5 | Not flagged |
| Exactly $10,000 | 1 | Not flagged |
| $48,000 | 1 | Flagged |
| Burst, 6 in 50 seconds | 6 | Only the sixth flagged |
| Steady, 6 in 100 seconds | 6 | Not flagged |
| Negative amount | 1 | Refused |

**Why test what should not be flagged?** An alert that fires on normal activity gets
ignored. 13 of the 21 events check for false alerts.

**How is the outage created?** The script removes the function's role on the audit bucket,
waits until Cloud Storage refuses it, and publishes a $15,000 event. The role is put back
afterwards, even if the script is interrupted.

## Build

```bash
gcloud pubsub topics publish transactions-topic --message='{"account_id": "A123",
  "amount": 15000, "timestamp": "2024-04-05T10:00:00Z", "location": "NY"}'
./scripts/phase-07/verify_pipeline.sh "$PROJECT_ID"
./scripts/phase-07/failure_tests.sh "$PROJECT_ID"
```

## Verification

| Check | Result |
|---|---|
| Events logged | 21 of 21 |
| Anomalies flagged and archived | 3 of 3, no false alerts |
| `verify_pipeline.sh` | `6 passed, 0 failed` |
| Storage outage | Anomaly logged at once, archived after recovery |
| `failure_tests.sh` | `7 passed, 0 failed` |

### Screenshots

**21 events followed through the pipeline, with detection time**
![Pipeline verification](../screenshots/23-verify-pipeline-pass.png)

**Live anomalies in Logs Explorer**
![Live anomalies](../screenshots/24-live-anomalies-log.png)

**Audit record for the brief's event**
![Audit record](../screenshots/25-audit-record.png)

**Storage outage and recovery**
![Failure tests pass](../screenshots/26-pipeline-failure-tests-pass.png)

## Notes & Issues
<!-- Add real issues here: Symptom, Cause, Fix, Lesson. Delete this section if there were none. -->

## Decisions

1. **Real outage, not a mock.** Only the live system shows whether Pub/Sub retries and the
   function recover together.
2. **New account names on each run.** The live function remembers recent transactions, so
   repeated accounts would trigger the velocity rule by accident.
3. **Dead-letter delivery not forced.** Ten failed tries take over 30 minutes. The setup is
   checked in Phase 6, and here the queue is confirmed empty.
