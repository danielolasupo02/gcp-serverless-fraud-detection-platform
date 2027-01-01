"""Local versions of the function for the test scripts. Nothing is written to the audit bucket.

rules_only        skips the token check
detect_anomalies  the real entry point, token check included

It lives in tests/ and not in function/, so it is never part of a deployment.
"""
import os
import sys
from pathlib import Path

import functions_framework

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "function"))
os.environ.setdefault("EXPECTED_AUDIENCE", "http://localhost")
os.environ.setdefault("ALLOWED_CALLER", "nobody@example.com")
os.environ.setdefault("AUDIT_BUCKET", "not-used")

import main  # noqa: E402
from main import detect_anomalies  # noqa: E402, F401


class NoArchive:
    def save(self, transaction, rules, message_id):
        return "NOT_ARCHIVED_IN_THIS_TEST"


main.archive = NoArchive()


@functions_framework.cloud_event
def rules_only(cloud_event):
    main.process(cloud_event)
