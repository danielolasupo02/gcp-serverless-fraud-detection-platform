"""Writes each anomaly to the audit bucket as one JSON file that is never overwritten."""
import json
import os
import re
from datetime import datetime, timezone

from google.api_core.exceptions import Forbidden, PreconditionFailed
from google.cloud import storage

import detector

TIMEOUT_SECONDS = 10


class AnomalyArchive:
    def __init__(self, bucket_name):
        if not bucket_name:
            raise ValueError("bucket name must be set")
        self.bucket_name = bucket_name
        self._client = None

    @classmethod
    def from_env(cls):
        return cls(os.environ["AUDIT_BUCKET"])

    def save(self, transaction, rules, message_id):
        """Store one anomaly and return its path. Saving the same message again changes nothing."""
        if self._client is None:
            self._client = storage.Client()
        path = object_path(transaction, message_id)
        record = {
            "message_id": message_id,
            "account_id": transaction.account_id,
            "amount": transaction.amount,
            "location": transaction.location,
            "occurred_at": transaction.occurred_at.isoformat(),
            "detected_at": datetime.now(timezone.utc).isoformat(),
            "detected_rules": rules,
            # Thresholds may change later, so the record keeps the ones that applied.
            "thresholds": {
                "high_value_usd": detector.HIGH_VALUE_USD,
                "max_per_window": detector.MAX_PER_WINDOW,
                "window_seconds": detector.WINDOW_SECONDS,
            },
        }
        blob = self._client.bucket(self.bucket_name).blob(path)
        try:
            blob.upload_from_string(
                json.dumps(record, indent=2),
                content_type="application/json",
                if_generation_match=0,  # write only if nothing is there yet
                timeout=TIMEOUT_SECONDS,
            )
        except PreconditionFailed:
            pass  # a repeat delivery, already archived
        except Forbidden as error:
            # Replacing a file needs the delete permission, which this identity does not have.
            # Cloud Storage asks for it only when the file exists, so this is a repeat too.
            if "storage.objects.delete" not in str(error):
                raise
        return path


def object_path(transaction, message_id):
    # The date comes from the transaction. The date of detection could differ between two
    # deliveries of one message around midnight, which would store it twice.
    safe_id = re.sub(r"[^A-Za-z0-9_-]", "_", message_id)
    return f"anomalies/{transaction.occurred_at:%Y/%m/%d}/transaction_{safe_id}.json"
