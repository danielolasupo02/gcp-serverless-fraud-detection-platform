# Phase 4: Structured Logging

## Objective
Log every transaction as structured JSON, so an anomaly can be found with one filter in
Logs Explorer, and make sure the log itself cannot be forged or leak data.

## What Was Built
- `structured_log.py`, a JSON formatter on top of Python's `logging` module
- One log entry per event, with the same fields every time
- A severity for each outcome, so failures stand out from anomalies
- 6 offline logging tests, 11 live checks and 4 failure tests

## Configuration

| Outcome | Severity | Status |
|---|---|---|
| Normal transaction | `INFO` | `PROCESSED` |
| Anomaly | `WARNING` | `PROCESSED` |
| Token refused | `WARNING` | `UNAUTHORIZED` |
| Event breaks the contract | `ERROR` | `REFUSED` |
| Unexpected crash | `ERROR` | `FAILED` |

| Field | Example |
|---|---|
| `account_id`, `amount`, `location` | `LARGE`, `15000`, `NY` |
| `is_anomaly` | `true` |
| `detected_rule` | `HIGH_VALUE`, `HIGH_VELOCITY` or `NONE` |
| `message_id` | Links the entry to the Pub/Sub message |

**How does it reach Cloud Logging?** The function prints one line of JSON, and Cloud Run
turns it into a searchable entry. There is no logging library to call and no network
request to slow the function down.

**Why not the brief's example?** It passes fields through `extra`, and Python's default
format drops them. Only the text "Transaction processed" would be stored. A test proves it.

## Build

No new infrastructure. The log entries use the project's default log bucket.

```bash
.venv/bin/python -m unittest discover -s tests
./scripts/phase-04/verify_logging.sh "$PROJECT_ID"
```

## Verification

The function is not deployed yet, so the script sends its exact output to Cloud Logging and
searches it there. Phase 7 repeats this with the deployed function.

| Check | Result |
|---|---|
| `verify_logging.sh` | `11 passed, 0 failed` |
| Filter for anomalies | 3 of 12 entries |
| `failure_tests.sh` | `4 passed, 0 failed` |

### Screenshots

**Anomalies found with one filter**
![Logs Explorer](../screenshots/12-logs-explorer-anomalies.png)

**Entries written and searched by field**
![Logging verification](../screenshots/13-verify-logging-pass.png)

**Forged entry, card number, crash and token handled**
![Failure tests pass](../screenshots/14-logging-failure-tests-pass.png)

## Notes & Issues
<!-- Add real issues here: Symptom, Cause, Fix, Lesson. Delete this section if there were none. -->

## Decisions

1. **Anomaly is a warning, not an error.** The function did its job. Errors are kept for
   things an engineer has to fix.
2. **Amount stored as a number.** `amount>10000` works as a filter, which it would not on
   text.
3. **Crashes are logged, then raised.** Pub/Sub delivers the event again, so a
   transaction is not lost.
4. **Refused events log the rule they broke, not their content.** A card number sent by
   mistake never reaches the log.
