"""Unit tests for the audit archive. Offline, with a stand-in for the Cloud Storage client."""
import io
import json
import os
import sys
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest import mock

from google.api_core.exceptions import Forbidden, PreconditionFailed, ServiceUnavailable

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "function"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
os.environ.setdefault("EXPECTED_AUDIENCE", "http://localhost")
os.environ.setdefault("ALLOWED_CALLER", "nobody@example.com")
os.environ.setdefault("AUDIT_BUCKET", "test-bucket")

import main  # noqa: E402
from archive import AnomalyArchive, object_path  # noqa: E402
from detector import Transaction, VelocityTracker  # noqa: E402
from structured_log import get_logger  # noqa: E402
from test_logging import transaction as transaction_event  # noqa: E402

LATE_EVENING = Transaction("A123", 15000, datetime(2027, 1, 1, 23, 59, 59, tzinfo=timezone.utc), "NY")


class Archive(unittest.TestCase):
    def setUp(self):
        self.archive = AnomalyArchive("test-bucket")
        self.archive._client = mock.MagicMock()
        self.upload = self.archive._client.bucket.return_value.blob.return_value.upload_from_string

    def save(self):
        return self.archive.save(LATE_EVENING, ["HIGH_VALUE"], "12345")

    def test_path_uses_the_transaction_date(self):
        self.assertEqual(self.save(), "anomalies/2027/01/01/transaction_12345.json")

    def test_message_id_cannot_change_the_folder(self):
        self.assertEqual(object_path(LATE_EVENING, "../../x"), "anomalies/2027/01/01/transaction_______x.json")

    def test_record_explains_the_decision(self):
        self.save()
        record = json.loads(self.upload.call_args.args[0])
        self.assertEqual((record["account_id"], record["amount"], record["detected_rules"]),
                         ("A123", 15000, ["HIGH_VALUE"]))
        self.assertEqual(record["thresholds"]["high_value_usd"], 10000)

    def test_never_overwrites(self):
        self.save()
        self.assertEqual(self.upload.call_args.kwargs["if_generation_match"], 0)

    def test_repeat_delivery_is_not_an_error(self):
        for error in (PreconditionFailed("exists"),
                      Forbidden("sa does not have storage.objects.delete access to the object")):
            with self.subTest(type(error).__name__):
                self.upload.side_effect = error
                self.assertTrue(self.save())

    def test_real_failures_are_raised(self):
        for error in (Forbidden("sa does not have storage.objects.create access"), ServiceUnavailable("down")):
            with self.subTest(str(error)):
                self.upload.side_effect = error
                with self.assertRaises(type(error)):
                    self.save()


class FunctionWithArchive(unittest.TestCase):
    def setUp(self):
        self.out = io.StringIO()
        main.logger = get_logger(stream=self.out)
        self.addCleanup(get_logger)
        main.tracker = VelocityTracker()

    def entries(self):
        return [json.loads(line) for line in self.out.getvalue().splitlines()]

    def test_only_anomalies_are_archived(self):
        with mock.patch.object(main.archive, "save", return_value="anomalies/x.json") as save:
            main.process(transaction_event(amount=50))
            save.assert_not_called()
            main.process(transaction_event(amount=15000))
            save.assert_called_once()
        self.assertEqual([e["archive_path"] for e in self.entries()], ["NONE", "anomalies/x.json"])

    def test_storage_outage_still_logs_the_anomaly_then_retries(self):
        with mock.patch.object(main.archive, "save", side_effect=ServiceUnavailable("down")):
            with self.assertRaises(ServiceUnavailable):
                main.process(transaction_event(amount=15000))
        anomaly, failure = self.entries()
        self.assertEqual((anomaly["is_anomaly"], anomaly["archive_path"]), (True, "NONE"))
        self.assertEqual((failure["severity"], failure["status"]), ("ERROR", "FAILED"))


if __name__ == "__main__":
    unittest.main()
