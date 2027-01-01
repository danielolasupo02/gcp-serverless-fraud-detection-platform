"""Contract tests for the transaction event. They run offline, with no Google Cloud access.

Usage: python3 -m unittest discover -s tests
"""
import json
import unittest
from pathlib import Path

from jsonschema import Draft7Validator

ROOT = Path(__file__).resolve().parent.parent
JSON_SCHEMA = json.loads((ROOT / "schemas/transaction-event.schema.json").read_text())
AVRO = json.loads((ROOT / "schemas/transaction-event.avsc").read_text())
VALIDATOR = Draft7Validator(JSON_SCHEMA)

# JSON Schema type -> Avro type
TYPE_MAP = {"string": "string", "number": "double"}


def event(**changes):
    base = {"account_id": "A100", "amount": 250.75,
            "timestamp": "2027-01-04T10:00:00Z", "location": "NY"}
    base.update(changes)
    return base


class SchemasAgree(unittest.TestCase):
    """Two files describe one event, so a change to one must be made in the other."""

    def test_same_fields_and_types(self):
        from_json = {n: TYPE_MAP[p["type"]] for n, p in JSON_SCHEMA["properties"].items()}
        from_avro = {f["name"]: f["type"] for f in AVRO["fields"]}
        self.assertEqual(from_json, from_avro)

    def test_every_field_is_required_in_both(self):
        self.assertEqual(set(JSON_SCHEMA["required"]), {f["name"] for f in AVRO["fields"]})
        self.assertFalse([f["name"] for f in AVRO["fields"] if "default" in f])


class ContractRules(unittest.TestCase):
    def refused(self, candidate, field):
        errors = list(VALIDATOR.iter_errors(candidate))
        self.assertTrue(errors, f"accepted: {candidate}")
        self.assertTrue(any(field in str(list(e.path)) + e.message for e in errors), errors)

    def test_samples_are_valid(self):
        for path in sorted((ROOT / "samples").glob("*.json")):
            with self.subTest(path.name):
                VALIDATOR.validate(json.loads(path.read_text()))

    def test_time_zone_offset_is_valid(self):
        VALIDATOR.validate(event(timestamp="2027-01-04T11:00:00+01:00"))

    def test_missing_field(self):
        for field in JSON_SCHEMA["required"]:
            with self.subTest(field):
                candidate = event()
                del candidate[field]
                self.refused(candidate, field)

    def test_amount_as_text(self):
        self.refused(event(amount="15000"), "amount")

    # Avro accepts the next three, because it checks types and not values.
    def test_zero_or_negative_amount(self):
        self.refused(event(amount=0), "amount")
        self.refused(event(amount=-50), "amount")

    def test_timestamp_without_time_zone(self):
        self.refused(event(timestamp="2027-01-04T10:00:00"), "timestamp")
        self.refused(event(timestamp="yesterday"), "timestamp")

    def test_empty_account(self):
        self.refused(event(account_id=""), "account_id")

    def test_unexpected_field(self):
        self.refused(event(card_number="test"), "card_number")


if __name__ == "__main__":
    unittest.main()
