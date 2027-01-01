# Phase 6: Function Deployment

## Objective
Deploy the detection function with a Pub/Sub trigger and the fewest permissions it can
work with, and prove that nobody can call it directly, the project owner included.

## What Was Built
- `detect-anomalies` function on Python 3.11, limited to one instance
- Push subscription that delivers each event with a signed token
- Dead-letter topic for events that keep failing
- `function-builder` service account, so builds do not use the default account
- 13 live checks and 5 failure tests

## Configuration

| Item | Value |
|---|---|
| URL | `https://detect-anomalies-<project number>.us-central1.run.app` |
| Instances | 0 to 1, up to 10 requests at once |
| Retries | 10 seconds to 10 minutes apart, then dead letter after 10 tries |

| Identity | Permission |
|---|---|
| `transaction-invoker` | Invoke this function |
| `anomaly-detector` | Add files to the audit bucket |
| `function-builder` | Build logs, images and source, but not the audit bucket |

**Why one instance?** The velocity rule counts in memory. Two instances would each see half
of a burst, and neither would flag it.

**Why does the function need so few permissions?** Pub/Sub pushes events to it, so it needs
no subscriber role. Cloud Run collects its output, so it needs no logging role.

**Who can still get past Cloud Run?** A project owner can. The function then checks the
caller itself and refuses anyone except `transaction-invoker`.

## Build

```bash
./scripts/phase-06/setup.sh "$PROJECT_ID"
cd terraform/phase-06
terraform init
terraform plan -out=phase06.tfplan   # 14 to add
terraform apply phase06.tfplan
```

## Verification

| Check | Result |
|---|---|
| `verify_deployment.sh` | `13 passed, 0 failed` |
| $15,000 event sent to the topic | Logged and archived by the live function |
| `failure_tests.sh` | `5 passed, 0 failed` |

### Screenshots

**Function requires authentication**
![Function security](../screenshots/19-function-security.png)

**Trigger with signed delivery and dead letter**
![Push subscription](../screenshots/20-push-subscription.png)

**Deployment, access and a live event checked**
![Deployment verification](../screenshots/21-verify-deployment-pass.png)

**Direct calls refused**
![Failure tests pass](../screenshots/22-deployment-failure-tests-pass.png)

## Notes & Issues
<!-- Add real issues here: Symptom, Cause, Fix, Lesson. Delete this section if there were none. -->

## Decisions

1. **Direct Pub/Sub trigger, not Eventarc.** It gives control of the token, the retries and
   the dead-letter topic, and Google recommends it for simple setups.
2. **Fewer roles than the brief lists.** The Pub/Sub and logging roles would have no use.
3. **Scales to zero.** An idle function costs nothing. A restart clears the velocity count,
   which covers only the last minute.
4. **Public address, private access.** Requests can arrive from anywhere, and Cloud Run
   refuses them without a token. Production could allow internal traffic only.
