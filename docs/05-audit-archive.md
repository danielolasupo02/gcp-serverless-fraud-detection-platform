# Phase 5: Versioned Audit Archive

## Objective
Store every anomaly as a file in Cloud Storage, and prove that a record cannot be quietly
changed or destroyed, even by the project owner.

## What Was Built
- Audit bucket with versioning, uniform access, no public access and a retention policy
- `archive.py`, which writes one JSON file per anomaly
- `anomaly-detector` service account, the identity the function runs as
- Audit logging of every read and write in Cloud Storage
- 8 offline archive tests, 12 live checks and 6 failure tests

## Configuration

| Item | Value |
|---|---|
| Bucket | `your-project-id-anomaly-audit` |
| Path | `anomalies/2027/01/01/transaction_<message id>.json` |
| Retention | 1 day, not locked |
| Function's role | `roles/storage.objectCreator`, on this bucket only |

Each record holds the transaction, the rules it broke and the limits that applied, so an
old decision can still be explained after the limits change.

**Is versioning enough for an audit?** No. It keeps the original when a file is edited, but
an owner could delete that original. The retention policy blocks the deletion.

**What if an event arrives twice?** The file name comes from the message ID and the
transaction date, so a repeat finds the file already there and changes nothing.

**What if Cloud Storage is down?** The anomaly is logged first, so the alert still goes out.
The function then fails on purpose, and Pub/Sub retries.

## Build

```bash
./scripts/phase-05/setup.sh "$PROJECT_ID"
cd terraform/phase-05
terraform init
terraform plan -out=phase05.tfplan   # 5 to add
terraform apply phase05.tfplan
```

## Verification

The function runs locally, using the identity it will have once deployed.

| Check | Result |
|---|---|
| `verify_archive.sh` | `12 passed, 0 failed` |
| Files for 8 transactions | 2, one per anomaly |
| `failure_tests.sh` | `6 passed, 0 failed` |

### Screenshots

**Bucket protection settings**
![Bucket configuration](../screenshots/15-audit-bucket-configuration.png)

**Anomalies archived by date**
![Archive verification](../screenshots/16-verify-archive-pass.png)

**Attempts to change or destroy a record**
![Failure tests pass](../screenshots/17-archive-failure-tests-pass.png)

**Edited record, with the original still there**
![Version history](../screenshots/18-record-version-history.png)

## Notes & Issues
<!-- Add real issues here: Symptom, Cause, Fix, Lesson. Delete this section if there were none. -->

## Decisions

1. **Write-only identity.** A compromised function can add files but not read, replace or
   delete them.
2. **Retention not locked.** An owner can still remove the policy. A regulated system would
   lock it, which cannot be undone and blocks deleting the project.
3. **Date taken from the transaction.** The detection date could differ between two
   deliveries around midnight and store one anomaly twice.
4. **Only anomalies archived.** Normal transactions stay in Cloud Logging.
