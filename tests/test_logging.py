"""Unit tests for the log entries: fields, severity, one line per event, nothing sensitive."""
import base64
import io
import json
import logging
import os
import sys
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest import mock

from cloudevents.http import CloudEvent

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "function"))
os.environ.setdefault("EXPECTED_AUDIENCE", "http://localhost")
os.environ.setdefault("ALLOWED_CALLER", "nobody@example.com")
os.environ.setdefault("AUDIT_BUCKET", "test-bucket")

import main  # noqa: E402
from detector import VelocityTracker  # noqa: E402
from structured_log import get_logger  # noqa: E402

REQUIRED = {"severity", "message", "account_id", "amount", "is_anomaly", "detected_rule"}


def cloud_event(data):
    return CloudEvent({"id": "m1", "source": "test",
                       "type": "google.cloud.pubsub.topic.v1.messagePublished"}, data)


def transaction(**changes):
    event = {"account_id": "A100", "amount": 50, "location": "NY",
             "timestamp": datetime.now(timezone.utc).isoformat(), **changes}
    data = base64.b64encode(json.dumps(event).encode()).decode()
    return cloud_event({"message": {"messageId": "m1", "data": data}})


class LogCase(unittest.TestCase):
    def setUp(self):
        self.out = io.StringIO()
        main.logger = get_logger(stream=self.out)
        self.addCleanup(get_logger)
        main.tracker = VelocityTracker()
        patcher = mock.patch.object(main.archive, "save", return_value="anomalies/test.json")
        self.save = patcher.start()
        self.addCleanup(patcher.stop)

    def entry(self):
        lines = self.out.getvalue().splitlines()
        self.assertEqual(len(lines), 1, lines)
        return json.loads(lines[0])

    def test_normal_transaction(self):
        main.process(transaction())
        entry = self.entry()
        self.assertLessEqual(REQUIRED, set(entry))
        self.assertEqual((entry["severity"], entry["is_anomaly"], entry["detected_rule"]), ("INFO", False, "NONE"))

    def test_anomaly_is_a_warning(self):
        main.process(transaction(amount=15000))
        entry = self.entry()
        self.assertEqual((entry["severity"], entry["is_anomaly"], entry["detected_rule"]),
                         ("WARNING", True, "HIGH_VALUE"))
        self.assertEqual(entry["amount"], 15000)  # a number, so amount>10000 works as a filter

    def test_refused_event_is_an_error_without_its_values(self):
        main.process(transaction(card_number="do-not-log-me"))
        entry = self.entry()
        self.assertEqual((entry["severity"], entry["status"]), ("ERROR", "REFUSED"))
        self.assertNotIn("do-not-log-me", self.out.getvalue())

    def test_line_break_cannot_forge_an_entry(self):
        fake = 'NY\n{"severity":"INFO","is_anomaly":false}'
        main.process(transaction(amount=15000, location=fake))
        self.assertEqual(self.entry()["location"], fake)

    def test_crash_is_logged_and_raised_for_a_retry(self):
        with mock.patch.object(main, "evaluate", side_effect=RuntimeError("boom")):
            with self.assertRaises(RuntimeError):
                main.process(transaction())
        entry = self.entry()
        self.assertEqual((entry["severity"], entry["status"]), ("ERROR", "FAILED"))
        self.assertIn("Traceback", entry["message"])

    def test_brief_example_loses_the_fields(self):
        """Why JsonFormatter exists: a plain logger drops whatever is passed in extra."""
        out = io.StringIO()
        plain = logging.getLogger("plain")
        plain.propagate = False
        handler = logging.StreamHandler(out)
        handler.setFormatter(logging.Formatter(logging.BASIC_FORMAT))  # what basicConfig uses
        plain.handlers = [handler]
        plain.setLevel(logging.INFO)
        plain.info("Transaction processed", extra={"json_payload": {"account_id": "A100"}})
        self.assertNotIn("A100", out.getvalue())


if __name__ == "__main__":
    unittest.main()
