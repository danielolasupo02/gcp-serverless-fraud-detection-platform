# Phase 8: Monitoring and Alerting

## Objective
Turn anomaly log entries into a metric, email someone when more than 10 appear in 5
minutes, and prove that the alert opens when it should and stays silent when it should not.

## What Was Built
- `transaction_anomalies`, a metric counted from the function's log entries
- Alert for more than 10 anomalies in 5 minutes, sent by email with a runbook
- Second alert for events that could not be processed at all
- 10 live checks and 3 failure tests

## Configuration

| Alert | Opens when | Severity |
|---|---|---|
| Too many anomalies | More than 10 in 5 minutes, both rules together | Warning |
| Transactions not processed | Anything in the dead-letter queue | Error |

| Item | Value |
|---|---|
| Metric filter | `jsonPayload.is_anomaly=true` on the live function |
| Metric label | `rule`, to separate high value from high velocity |
| Closes by itself | 30 minutes after data stops |

**Why alert on a count and not on every anomaly?** Every anomaly is already logged and
archived. An email for each one would soon be ignored. Ten in 5 minutes points to an
attack or a faulty upstream system.

**Why the second alert?** If the function keeps failing, no anomalies are counted and the
first alert stays silent. A quiet alert must not be mistaken for a healthy system.

**What does the email say?** It links to the log and the audit bucket, and explains how to
tell one suspicious account from an upstream fault.

## Build

```bash
./scripts/phase-08/setup.sh "$PROJECT_ID"
cd terraform/phase-08
terraform init
terraform plan -out=phase08.tfplan   # 5 to add
terraform apply phase08.tfplan
```

## Verification

| Check | Result |
|---|---|
| 10 anomalies among 28 events | Counted exactly, no alert |
| 12 anomalies | Alert opened and email sent |
| Alert switched off by hand | Reported by `terraform plan` |
| `failure_tests.sh` | `3 passed, 0 failed` |
| `verify_monitoring.sh` | `10 passed, 0 failed` |

### Screenshots

**Alert silent at 10 anomalies**
![Failure tests pass](../screenshots/27-alert-failure-tests-pass.png)

**Alert opened by live events**
![Monitoring verification](../screenshots/28-verify-monitoring-pass.png)

**Open alert with the anomaly count**
![Open alert](../screenshots/29-alert-incident.png)

**Email with the runbook**
![Alert email](../screenshots/30-alert-email.png)

## Notes & Issues
<!-- Add real issues here: Symptom, Cause, Fix, Lesson. Delete this section if there were none. -->

## Decisions

1. **Metric label for the rule, not the account.** A label per account would create a time
   series for every customer.
2. **Retries can count twice.** During a storage outage an anomaly is logged on each try.
   Counting it again is safer than missing it.
3. **Email only.** Enough for a lab. A bank would send the same alerts to an on-call tool.
