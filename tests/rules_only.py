"""Runs the detection rules without the token check, for scripts/phase-02 on localhost.

It lives in tests/ and not in function/, so it is never part of a deployment.
"""
import os
import sys
from pathlib import Path

import functions_framework

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "function"))
os.environ.setdefault("EXPECTED_AUDIENCE", "http://localhost")
os.environ.setdefault("ALLOWED_CALLER", "nobody@example.com")

from main import process  # noqa: E402


@functions_framework.cloud_event
def rules_only(cloud_event):
    process(cloud_event)
