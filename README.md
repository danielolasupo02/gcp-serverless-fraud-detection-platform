# Serverless Fraud Detection Platform on Google Cloud

A payments company needs to spot a suspicious transaction while it is happening, and to prove later
what was flagged and when. This project builds that on Google Cloud without a server to manage. I
then tried to fool it, break it and tamper with its records.

**What I built**

- A function that checks every transaction as it arrives. It flags amounts above $10,000, and more
  than five transactions on one account within 60 seconds.
- Detection in 1.7 seconds (median), with no false alerts across 21 live test events.
- An audit trail that cannot be quietly changed. When the project owner edited a record, the original
  stayed, and deleting that original was refused.
- An entrance that accepts one trusted caller. The project owner is refused too.
- An email alert when more than 10 anomalies appear in 5 minutes, and another if events stop being
  processed.

![Serverless transaction anomaly alerting architecture](screenshots/serverless-transaction-anomaly-alerting-architecture.png)


## What it does

| Area | Implementation |
|---|---|
| Ingestion | Pub/Sub topic that refuses malformed events at publish time, with 7 days of replay |
| Detection | Two rules in Python that cope with late, out-of-order and duplicate messages |
| Authentication | Google-signed JWT checked by Cloud Run IAM, then the caller checked again in code |
| Permissions | Separate identities to publish, invoke, run and build. No service account keys |
| Logging | One JSON entry per event, searchable by account, amount and rule |
| Audit | One file per anomaly in Cloud Storage, with versioning, retention and access logging |
| Failure handling | Retries 10 seconds to 10 minutes apart, then a dead-letter topic |
| Alerting | Log-based metric, two alert policies and a runbook inside the email |
| Infrastructure | Terraform, with drift checked by the verification scripts |

## Results

| Test | Result |
|---|---|
| 21 live events in 7 scenarios | 3 anomalies flagged and archived, 0 false alerts |
| Time from transaction to detection | 1.7 seconds median, 2.2 seconds slowest |
| Access to storage removed on purpose | Anomaly logged at once, archived on the third delivery, nothing lost |
| Audit record edited by the project owner | Original kept, and its deletion refused |
| One anomaly delivered 3 times | 1 audit record |
| 10 anomalies among 28 events | Counted exactly, no alert |
| 12 anomalies | Alert opened 252 seconds after the first event, email received |
| Every phase | 57 offline tests, 83 verification checks and 40 failure tests, all passed |

## Evidence

**21 events followed from Pub/Sub to the log and the audit bucket**

![Pipeline verification](screenshots/23-verify-pipeline-pass.png)

**Storage outage and recovery:** the anomaly is logged during the outage and archived afterwards.

![Outage and recovery test](screenshots/26-pipeline-failure-tests-pass.png)

**Attempts to read, change and destroy an audit record**

![Archive failure tests](screenshots/17-archive-failure-tests-pass.png)

**Edited record, with the original still there**

![Record version history](screenshots/18-record-version-history.png)

**Direct calls refused:** Cloud Run stops the first three, and the function stops the project owner.

![Deployment failure tests](screenshots/22-deployment-failure-tests-pass.png)

**Borrowed and forged tokens refused**

![Token failure tests](screenshots/11-auth-failure-tests-pass.png)

**Live anomalies found with one filter**

![Logs Explorer](screenshots/24-live-anomalies-log.png)

**Alert opened by 12 live anomalies**

![Open alert](screenshots/29-alert-incident.png)

**The email, with its runbook**

![Alert email](screenshots/30-alert-email.png)

## What I learned

- **Pub/Sub does not take JSON Schema.** It enforces Avro, which checks types only, so a payment of
  -50 got through. The function applies the stricter rules. [Phase 1](docs/01-event-schema-pubsub.md)
- **Cloud Run removes the token's signature before the code sees it.** Verifying it a second time
  would refuse every real event, so the function checks the other claims. [Phase 3](docs/03-jwt-authentication.md)
- **Versioning alone is not an audit trail.** An owner could still delete the original. It needs a
  retention policy too. [Phase 5](docs/05-audit-archive.md)
- **Detection is fast, alerting is not.** An anomaly is logged in about 2 seconds, but the alert took
  just over 4 minutes to open. Anything that must block a payment belongs in the function.
  [Phase 8](docs/08-monitoring-alerting.md)

## Phases

Each phase has its own write-up with configuration, verification results and decisions.

| # | Phase | Doc |
|---|---|---|
| 1 | Event schema and Pub/Sub topic | [01](docs/01-event-schema-pubsub.md) |
| 2 | Anomaly detection in Python | [02](docs/02-anomaly-detection.md) |
| 3 | JWT authentication and IAM | [03](docs/03-jwt-authentication.md) |
| 4 | Structured logging | [04](docs/04-structured-logging.md) |
| 5 | Versioned audit archive | [05](docs/05-audit-archive.md) |
| 6 | Function deployment | [06](docs/06-function-deployment.md) |
| 7 | End-to-end and outage tests | [07](docs/07-end-to-end-testing.md) |
| 8 | Monitoring and alerting | [08](docs/08-monitoring-alerting.md) |

Every phase has a `verify_*.sh` script that checks the result and a `failure_tests.sh` that passes
only when bad input, misuse or an outage is handled for the right reason.

## Repository layout

```
function                         The Cloud Function: token check, rules, archive, logging
schemas                          Event contract: JSON Schema and the Avro version Pub/Sub enforces
samples                          Example events
tests                            57 offline tests
terraform/phase-08               Final configuration
terraform/phase-01 ... phase-06  Earlier snapshots, kept as history (phases 2, 4 and 7 needed none)
scripts/phase-01 ... phase-08    Setup, verification and failure tests
docs                             One write-up per phase
screenshots                      Evidence, numbered 01 to 30, plus the architecture diagram
```

## Quick start

Needs `gcloud`, `jq`, Python 3.11 or newer and Terraform 1.5 or newer. Cloud Shell works.

```bash
# 1. Project and APIs
./scripts/phase-01/create-project.sh
export PROJECT_ID=your-project-id        # printed by the script above
./scripts/phase-01/setup_env.sh "$PROJECT_ID"

# 2. Everything, from the final configuration
./scripts/phase-08/setup.sh "$PROJECT_ID"
terraform -chdir=terraform/phase-08 init
terraform -chdir=terraform/phase-08 apply

# 3. Test it live
./scripts/phase-06/verify_deployment.sh "$PROJECT_ID"
./scripts/phase-07/verify_pipeline.sh "$PROJECT_ID"
./scripts/phase-08/verify_monitoring.sh "$PROJECT_ID"
```

On a new project the first apply can stop while Google sets up its service accounts. Wait two
minutes and run it again.

## Key decisions

- **Time taken from the transaction, not its arrival.** A slow queue should not look like a burst.
- **Write-only access to the audit bucket.** A compromised function could not read or remove records.
- **Log first, then fail.** If storage is down, the anomaly is still logged, and Pub/Sub retries.
- **Direct Pub/Sub trigger instead of Eventarc.** It gives control of the token, retries and dead letter.
- **Alert on a count, not on every anomaly.** Each one is already logged and archived, and constant
  emails are soon ignored.

## Known limits

- **Velocity is counted in memory**, so the function runs as a single instance. Production would keep
  the count in a shared store such as Redis.
- **Retention is one day and not locked**, so the lab can be deleted. A regulated system would keep
  records for years and lock the policy.
- **The dead-letter path is configured and monitored, but was never triggered.** Ten failed tries take
  over 30 minutes.

## Cost

The function scales to zero, so an idle lab costs close to nothing. A $10 Cloud Billing budget alerts
at 50%, 90% and 100%.

## Teardown

```bash
./scripts/phase-08/teardown.sh --yes-destroy "$PROJECT_ID"
```

Removes the retention policy first, because it protects every record, then destroys everything.
Deleting the project removes whatever is left.