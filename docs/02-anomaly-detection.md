# Phase 2: Anomaly Detection Logic

## Objective
Write the Python function that reads transaction events and flags high amounts and bursts
of activity, and prove it on messages from the live topic before anything is deployed.

## What Was Built
- `detect_anomalies`, the function that runs once for each Pub/Sub message
- `detector.py`, the two rules with no Google Cloud code, so they can be tested offline
- Full contract check, covering what the topic's own schema cannot
- 18 detector tests, 7 live checks and 5 failure tests

## Configuration

| Rule | Flags | Does not flag |
|---|---|---|
| `HIGH_VALUE` | Above $10,000 | Exactly $10,000 |
| `HIGH_VELOCITY` | Sixth transaction within 60 seconds | Fifth, or six spread over 100 seconds |

| Item | Value |
|---|---|
| Velocity state | In memory, per account |
| Late events accepted | Up to 5 minutes behind the newest |
| Memory limits | 10,000 accounts, 1,000 events each |

**Which clock does the window use?** The time in the transaction, not its arrival. Pub/Sub
can deliver late or out of order, and a slow queue should not look like a burst.

**What about duplicates?** Pub/Sub can deliver a message twice. The message ID is stored
with each transaction, so a repeat counts once.

**What happens to a bad event?** It is logged as `REFUSED` and acknowledged. An error would
make Pub/Sub send it again, and it would fail every time.

## Build

```bash
.venv/bin/pip install -r function/requirements.txt
.venv/bin/python -m unittest discover -s tests -v
```

## Verification

The function runs locally on Google's Functions Framework and receives messages pulled from
the live topic.

| Check | Result |
|---|---|
| Unit and contract tests | `28 tests, OK` |
| `verify_detector.sh` | `7 passed, 0 failed` |
| `failure_tests.sh` | `5 passed, 0 failed` |

### Screenshots

**Every rule and edge case tested offline**
![Unit tests pass](../screenshots/05-unit-tests-pass.png)

**15 live events, only the two anomalies flagged**
![Detector verification](../screenshots/06-verify-detector-pass.png)

**Bad events Pub/Sub accepted, refused by the function**
![Failure tests pass](../screenshots/07-detector-failure-tests-pass.png)

**Test traffic on the topic**
![Topic metrics](../screenshots/08-topic-publish-metrics.png)

## Notes & Issues
<!-- Add real issues here: Symptom, Cause, Fix, Lesson. Delete this section if there were none. -->

## Decisions

1. **CloudEvent signature, not `(data, context)`.** The brief's version is for
   first-generation functions, and it reads the payload without decoding base64.
2. **In-memory state.** Each instance has its own copy, so Phase 6 limits the function to
   one. Production would use a shared store such as Redis.
3. **Future timestamps refused.** One event dated 2099 would push real transactions out of
   the window and hide a burst.
4. **Refusals name the field, never the value.** Account data stays out of error logs.
