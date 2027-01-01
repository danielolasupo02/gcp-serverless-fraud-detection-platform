# Phase 3: JWT Authentication and IAM

## Objective
Make sure only one trusted identity can invoke the function, and prove that missing,
borrowed and forged tokens are refused before the event is read.

## What Was Built
- `auth.py`, which verifies Google-signed JWTs with the `google-auth` library
- `transaction-invoker` service account, the only caller the function accepts
- Tests that use real Google-signed tokens, with no key file
- 15 offline token tests, 12 live checks and 6 failure tests

## Configuration

| Check on each request | If it fails |
|---|---|
| Bearer token is present | 401 |
| Signature matches Google's public keys | 401 |
| Issuer is Google, token not expired | 401 |
| Audience is this function | 401 |
| Email is `transaction-invoker` | 403 |
| Google's public keys can be fetched | 503, so the sender retries |

| Identity | Can publish events | Can invoke the function |
|---|---|---|
| `transaction-publisher` | Yes | No |
| `transaction-invoker` | No | Yes |

**Why two identities?** A leaked publisher credential can add events to the queue, where
the schema still applies. It cannot call the function directly.

**Why check again if Cloud Run IAM already does?** IAM lets in anyone holding the invoker
role, and owners can grant that role by accident. The function accepts one named caller.

**What happens to the signature on Cloud Run?** Cloud Run verifies it, then removes it
before passing the token on. Verifying it a second time would refuse every real event. One
setting, off by default, accepts such a token. The other claims are still checked.

## Build

```bash
./scripts/phase-03/setup.sh "$PROJECT_ID"
cd terraform/phase-03
terraform init
terraform plan -out=phase03.tfplan   # 3 to add
terraform apply phase03.tfplan
```

## Verification

The function runs locally and receives tokens issued by Google. Phase 6 repeats the test
on the deployed function.

| Check | Result |
|---|---|
| `verify_auth.sh` | `12 passed, 0 failed` |
| `failure_tests.sh` | `6 passed, 0 failed` |

### Screenshots

**Separate identities, neither with a key**
![Service accounts](../screenshots/09-service-accounts.png)

**Real token checked and accepted**
![Auth verification](../screenshots/10-verify-auth-pass.png)

**Missing, borrowed and forged tokens refused**
![Failure tests pass](../screenshots/11-auth-failure-tests-pass.png)

## Notes & Issues
<!-- Add real issues here: Symptom, Cause, Fix, Lesson. Delete this section if there were none. -->

## Decisions

1. **`verify_oauth2_token`, not `fetch_id_token`.** The brief suggests the second, which
   requests a token and does not check one.
2. **No service account keys.** Tests ask Google for one-hour tokens, so nothing can leak
   from the repo.
3. **Missing settings stop the function from starting.** An open function would be worse
   than a stopped one.
4. **Callers see only the status code.** The reason goes to the log, without the token.
