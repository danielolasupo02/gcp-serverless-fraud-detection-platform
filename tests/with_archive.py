"""Runs the function locally with the real audit bucket, for scripts/phase-05.

It skips the token check and uses a one-hour access token of the function's own service
account, so the bucket sees the same identity as after deployment. Never part of a deployment.
"""
import os
import sys
from pathlib import Path

import functions_framework
from google.cloud import storage
from google.oauth2.credentials import Credentials

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "function"))
os.environ.setdefault("EXPECTED_AUDIENCE", "http://localhost")
os.environ.setdefault("ALLOWED_CALLER", "nobody@example.com")

import main  # noqa: E402

main.archive._client = storage.Client(
    project=os.environ["PROJECT_ID"], credentials=Credentials(os.environ["DETECTOR_TOKEN"]))


@functions_framework.cloud_event
def with_archive(cloud_event):
    main.process(cloud_event)
