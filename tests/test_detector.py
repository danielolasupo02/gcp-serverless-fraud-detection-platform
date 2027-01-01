"""Unit tests for the detection rules. Offline, and time is always passed in."""
import json
import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "function"))

import detector  # noqa: E402
from detector import InvalidEvent, VelocityTracker, evaluate, parse  # noqa: E402

START = datetime(2027, 1, 1, 10, 0, 0, tzinfo=timezone.utc)
NOW = START + timedelta(hours=1)


def raw(**changes):
    event = {"account_id": "A100", "amount": 50, "timestamp": "2027-01-01T10:00:00Z", "location": "NY"}
    event.update(changes)
    return json.dumps(event).encode()


class DetectorCase(unittest.TestCase):
    def setUp(self):
        self.tracker = VelocityTracker()
        self.sent = 0

    def send(self, second=0, amount=50, account="A100", message_id=None):
        self.sent += 1
        at = (START + timedelta(seconds=second)).isoformat()
        transaction = parse(raw(account_id=account, amount=amount, timestamp=at), now=NOW)
        return evaluate(transaction, message_id or f"m{self.sent}", self.tracker)


class HighValue(DetectorCase):
    def test_normal_amount(self):
        self.assertEqual(self.send(amount=250.75), [])

    def test_exactly_10000_is_normal(self):
        self.assertEqual(self.send(amount=10_000), [])

    def test_one_cent_over_is_flagged(self):
        self.assertEqual(self.send(amount=10_000.01), ["HIGH_VALUE"])


class HighVelocity(DetectorCase):
    def test_sixth_in_a_minute_is_flagged(self):
        results = [self.send(second=s) for s in (0, 10, 20, 30, 40, 50)]
        self.assertEqual(results, [[]] * 5 + [["HIGH_VELOCITY"]])

    def test_window_slides(self):
        for s in (0, 1, 2, 3, 4):
            self.send(second=s)
        self.assertEqual(self.send(second=60), [])               # second 0 has just left
        self.assertEqual(self.send(second=61), [])
        self.assertEqual(self.send(second=61.5), ["HIGH_VELOCITY"])  # 2, 3, 4, 60, 61, 61.5

    def test_burst_across_a_minute_boundary(self):
        results = [self.send(second=s) for s in (55, 56, 57, 62, 63, 64)]
        self.assertEqual(results[-1], ["HIGH_VELOCITY"])

    def test_accounts_are_separate(self):
        for s in range(5):
            self.send(second=s, account="A100")
        self.assertEqual(self.send(second=5, account="B200"), [])

    def test_out_of_order_delivery(self):
        results = [self.send(second=s) for s in (50, 10, 40, 0, 30, 20)]
        self.assertEqual(results, [[]] * 5 + [["HIGH_VELOCITY"]])

    def test_duplicate_delivery_counts_once(self):
        for _ in range(10):
            self.assertEqual(self.send(message_id="same"), [])

    def test_both_rules_together(self):
        for s in range(5):
            self.send(second=s)
        self.assertEqual(self.send(second=5, amount=20_000), ["HIGH_VALUE", "HIGH_VELOCITY"])


class MemoryLimits(DetectorCase):
    def test_old_events_are_dropped(self):
        for s in range(0, 1200, 30):
            self.send(second=s)
        self.assertLessEqual(len(self.tracker._accounts["A100"]), detector.LATE_SECONDS / 30)

    def test_oldest_account_is_dropped(self):
        original, detector.MAX_ACCOUNTS = detector.MAX_ACCOUNTS, 3
        self.addCleanup(setattr, detector, "MAX_ACCOUNTS", original)
        for account in ("A", "B", "C", "D"):
            self.send(account=account)
        self.assertEqual(list(self.tracker._accounts), ["B", "C", "D"])


class BadEvents(unittest.TestCase):
    def refused(self, message, reason):
        with self.assertRaises(InvalidEvent) as caught:
            parse(message, now=NOW)
        self.assertIn(reason, str(caught.exception))

    def test_not_json(self):
        self.refused(b"account=A123", "not valid JSON")
        self.refused(b"\xff\xfe\xfa", "not valid JSON")

    def test_negative_amount(self):
        self.refused(raw(amount=-50), "amount")

    def test_nan_and_infinity(self):
        self.refused(raw(amount=float("nan")), "amount")
        self.refused(raw().replace(b"50", b"1e999"), "amount")

    def test_impossible_date(self):
        self.refused(raw(timestamp="2027-13-45T10:00:00Z"), "timestamp")

    def test_future_date(self):
        self.refused(raw(timestamp="2099-01-01T00:00:00Z"), "future")

    def test_reason_never_contains_the_value(self):
        with self.assertRaises(InvalidEvent) as caught:
            parse(raw(account_id="secret value!"), now=NOW)
        self.assertNotIn("secret", str(caught.exception))


if __name__ == "__main__":
    unittest.main()
