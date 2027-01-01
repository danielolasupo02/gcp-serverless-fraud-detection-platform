"""Cloud Function entry point, called once for each Pub/Sub message."""
import base64
import binascii
import logging

import flask
import functions_framework

from archive import AnomalyArchive
from auth import AuthError, TokenVerifier
from detector import InvalidEvent, VelocityTracker, evaluate, parse
from structured_log import get_logger

logger = get_logger()
verifier = TokenVerifier.from_env()
archive = AnomalyArchive.from_env()
tracker = VelocityTracker()  # lives as long as the function instance


@functions_framework.cloud_event
def detect_anomalies(cloud_event):
    try:
        verifier.verify(flask.request.headers.get("Authorization"))
    except AuthError as error:
        log(logging.WARNING, "Request refused", message_id=cloud_event["id"],
            status="UNAUTHORIZED", http_status=error.status, reason=error.reason)
        flask.abort(error.status)  # the caller gets the status only, not the reason
    process(cloud_event)


def process(cloud_event):
    try:
        handle(cloud_event)
    except Exception:
        # Unexpected, so let it fail: Pub/Sub delivers the message again.
        logger.exception("Event processing failed",
                         extra={"fields": {"message_id": cloud_event["id"], "status": "FAILED"}})
        raise


def handle(cloud_event):
    message = cloud_event.data["message"]
    message_id = message.get("messageId") or message.get("message_id") or cloud_event["id"]

    try:
        # Pub/Sub wraps the payload in base64, so decode it before reading the JSON.
        raw = base64.b64decode(message.get("data", ""), validate=True)
        transaction = parse(raw)
    except (InvalidEvent, binascii.Error) as error:
        # Returning normally acknowledges the message. Raising would make Pub/Sub redeliver an
        # event that can never succeed.
        log(logging.ERROR, "Event refused", message_id=message_id, status="REFUSED", reason=str(error))
        return

    rules = evaluate(transaction, message_id, tracker)
    archive_path, archive_error = "NONE", None
    if rules:
        try:
            archive_path = archive.save(transaction, rules, message_id)
        except Exception as error:
            archive_error = error  # the alert must not depend on storage, so log first
    log(logging.WARNING if rules else logging.INFO,
        "Anomaly detected" if rules else "Transaction processed",
        message_id=message_id,
        status="PROCESSED",
        account_id=transaction.account_id,
        amount=transaction.amount,
        location=transaction.location,
        occurred_at=transaction.occurred_at.isoformat(),
        is_anomaly=bool(rules),
        detected_rule="+".join(rules) or "NONE",
        archive_path=archive_path)
    if archive_error:
        raise archive_error  # Pub/Sub delivers the message again until it is archived


def log(level, message, **fields):
    logger.log(level, message, extra={"fields": fields})
