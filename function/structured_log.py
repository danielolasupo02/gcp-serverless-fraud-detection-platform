"""Structured logging on top of Python's logging module.

Each record becomes one line of JSON on stdout. Cloud Run sends stdout to Cloud Logging, which
reads "severity" from the line and makes every other field searchable as jsonPayload.<field>.
No client library or network call is needed.
"""
import json
import logging
import sys


class JsonFormatter(logging.Formatter):
    def format(self, record):
        message = record.getMessage()
        if record.exc_info:
            message += "\n" + self.formatException(record.exc_info)
        entry = {"severity": record.levelname, "message": message}
        entry.update(getattr(record, "fields", {}))
        # json.dumps escapes line breaks, so text inside an event cannot start a fake entry.
        return json.dumps(entry, default=str)


def get_logger(name="detect_anomalies", stream=None):
    logger = logging.getLogger(name)
    handler = logging.StreamHandler(stream or sys.stdout)
    handler.setFormatter(JsonFormatter())
    logger.handlers = [handler]  # replaces, so calling this twice does not log twice
    logger.setLevel(logging.INFO)
    logger.propagate = False
    return logger
