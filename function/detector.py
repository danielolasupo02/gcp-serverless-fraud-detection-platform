"""Detection rules for transaction events. No Google Cloud code, so it can be tested offline."""
import json
import math
import threading
from bisect import insort
from collections import OrderedDict
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path

from jsonschema import Draft7Validator

HIGH_VALUE_USD = 10_000         # above this, not equal to it
MAX_PER_WINDOW = 5              # the sixth transaction is the anomaly
WINDOW_SECONDS = 60
LATE_SECONDS = 300              # keep a little history, because Pub/Sub can deliver out of order
MAX_EVENTS_PER_ACCOUNT = 1_000  # these two limits stop memory growing without end
MAX_ACCOUNTS = 10_000
MAX_CLOCK_SKEW = timedelta(minutes=5)

SCHEMA_FILE = "transaction-event.schema.json"


def _load_schema():
    here = Path(__file__).resolve().parent
    # Next to this file once deployed (Phase 06 packages it), in schemas/ inside the repo.
    for folder in (here, here.parent / "schemas"):
        if (folder / SCHEMA_FILE).exists():
            return json.loads((folder / SCHEMA_FILE).read_text())
    raise FileNotFoundError(SCHEMA_FILE)


_VALIDATOR = Draft7Validator(_load_schema())


class InvalidEvent(ValueError):
    """The event breaks the contract. Retrying cannot fix it."""


@dataclass(frozen=True)
class Transaction:
    account_id: str
    amount: float
    occurred_at: datetime
    location: str


def parse(raw, now=None):
    """Turn message bytes into a Transaction, or raise InvalidEvent.

    Errors name the field and the rule but never the value, because they end up in logs.
    """
    try:
        event = json.loads(raw)
    except (ValueError, RecursionError):
        raise InvalidEvent("not valid JSON") from None

    error = next(iter(_VALIDATOR.iter_errors(event)), None)
    if error:
        raise InvalidEvent(f"{'.'.join(map(str, error.path)) or 'event'} fails {error.validator}")

    # Python reads NaN and 1e999 as numbers. NaN > 10000 is false, so it would pass as normal.
    try:
        finite = math.isfinite(event["amount"])
    except OverflowError:
        finite = False
    if not finite:
        raise InvalidEvent("amount is not a finite number")

    try:
        occurred_at = datetime.fromisoformat(event["timestamp"].replace("Z", "+00:00"))
        occurred_at = occurred_at.astimezone(timezone.utc)
    except (ValueError, OverflowError):
        raise InvalidEvent("timestamp is not a real date") from None
    if occurred_at > (now or datetime.now(timezone.utc)) + MAX_CLOCK_SKEW:
        raise InvalidEvent("timestamp is in the future")

    return Transaction(event["account_id"], event["amount"], occurred_at, event["location"])


class VelocityTracker:
    """Recent transactions per account, in memory.

    Each function instance has its own copy and loses it on restart. Fine at demo scale with a
    single instance. Production would use a shared store such as Redis.
    """

    def __init__(self):
        self._accounts = OrderedDict()  # account_id -> sorted [(seconds, message_id)]
        self._lock = threading.Lock()

    def record(self, account_id, occurred_at, message_id):
        """Store one transaction and return the busiest 60-second window that contains it."""
        at = occurred_at.timestamp()
        with self._lock:
            events = self._accounts.setdefault(account_id, [])
            self._accounts.move_to_end(account_id)
            # Pub/Sub can deliver a message twice. It must count once.
            if all(seen != message_id for _, seen in events):
                insort(events, (at, message_id))

            times = [t for t, _ in events]
            starts = [t for t in times if 0 <= at - t < WINDOW_SECONDS]
            busiest = max(
                (sum(1 for t in times if 0 <= t - start < WINDOW_SECONDS) for start in starts),
                default=0,
            )

            newest = times[-1]
            events[:] = [e for e in events if newest - e[0] < LATE_SECONDS][-MAX_EVENTS_PER_ACCOUNT:]
            while len(self._accounts) > MAX_ACCOUNTS:
                self._accounts.popitem(last=False)
            return busiest


def evaluate(transaction, message_id, tracker):
    """Apply both rules. Returns the names of the rules that matched."""
    rules = []
    if transaction.amount > HIGH_VALUE_USD:
        rules.append("HIGH_VALUE")
    if tracker.record(transaction.account_id, transaction.occurred_at, message_id) > MAX_PER_WINDOW:
        rules.append("HIGH_VELOCITY")
    return rules
