"""Cloud Function entry point, called once for each Pub/Sub message."""
import base64
import binascii
import json

import flask
import functions_framework

from auth import AuthError, TokenVerifier
from detector import InvalidEvent, VelocityTracker, evaluate, parse

verifier = TokenVerifier.from_env()
tracker = VelocityTracker()  # lives as long as the function instance


@functions_framework.cloud_event
def detect_anomalies(cloud_event):
    try:
        verifier.verify(flask.request.headers.get("Authorization"))
    except AuthError as error:
        emit({"message_id": cloud_event["id"], "status": "UNAUTHORIZED",
              "http_status": error.status, "reason": error.reason})
        flask.abort(error.status)  # the caller gets the status only, not the reason
    process(cloud_event)


def process(cloud_event):
    message = cloud_event.data["message"]
    message_id = message.get("messageId") or message.get("message_id") or cloud_event["id"]

    try:
        # Pub/Sub wraps the payload in base64, so decode it before reading the JSON.
        raw = base64.b64decode(message.get("data", ""), validate=True)
        transaction = parse(raw)
    except (InvalidEvent, binascii.Error) as error:
        # Returning normally acknowledges the message. Raising would make Pub/Sub redeliver an
        # event that can never succeed.
        emit({"message_id": message_id, "status": "REFUSED", "reason": str(error)})
        return

    rules = evaluate(transaction, message_id, tracker)
    emit({
        "message_id": message_id,
        "status": "PROCESSED",
        "account_id": transaction.account_id,
        "amount": transaction.amount,
        "is_anomaly": bool(rules),
        "detected_rule": "+".join(rules) or None,
    })


def emit(result):
    print(json.dumps(result), flush=True)  # Phase 04 replaces this with structured logging
