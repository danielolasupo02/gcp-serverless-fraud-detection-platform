"""Checks the Google-signed JWT on every request before the event is read.

Two layers protect the deployed function (Phase 06):
  1. Cloud Run IAM verifies the token and lets in only identities with roles/run.invoker.
  2. This module checks that the caller is the one identity that should deliver events.

Cloud Run removes the signature before it passes the token on, so layer 2 cannot verify it
again there. TRUST_PLATFORM_SIGNATURE=true accepts such a token, and is safe only while
Cloud Run requires authentication. It is off unless the deployment turns it on.
"""
import os
import time

import cachecontrol
import requests
from google.auth import exceptions, jwt
from google.auth.transport.requests import Request
from google.oauth2 import id_token

ISSUERS = ("accounts.google.com", "https://accounts.google.com")
STRIPPED_SIGNATURE = "SIGNATURE_REMOVED_BY_GOOGLE"
CLOCK_SKEW_SECONDS = 10


class AuthError(Exception):
    def __init__(self, status, reason):
        super().__init__(reason)
        self.status = status  # HTTP status to answer with
        self.reason = reason  # goes to the log, so it never contains the token


class TokenVerifier:
    def __init__(self, audience, allowed_caller, trust_platform_signature=False):
        if not audience or not allowed_caller:
            raise ValueError("audience and allowed caller must both be set")
        self.audience = audience
        self.allowed_caller = allowed_caller
        self.trust_platform_signature = trust_platform_signature
        # Google's public keys are cached for as long as their response headers allow.
        self._request = Request(session=cachecontrol.CacheControl(requests.Session()))

    @classmethod
    def from_env(cls):
        """A missing setting stops the function from starting, instead of leaving it open."""
        return cls(
            audience=os.environ["EXPECTED_AUDIENCE"],
            allowed_caller=os.environ["ALLOWED_CALLER"],
            trust_platform_signature=os.environ.get("TRUST_PLATFORM_SIGNATURE") == "true",
        )

    def verify(self, authorization):
        """Return the caller's email, or raise AuthError."""
        scheme, _, token = (authorization or "").partition(" ")
        token = token.strip()
        if scheme.lower() != "bearer" or not token:
            raise AuthError(401, "no bearer token")

        if token.endswith("." + STRIPPED_SIGNATURE):
            claims = self._claims_checked_by_platform(token)
        else:
            claims = self._claims_checked_here(token)

        if claims.get("email") != self.allowed_caller or claims.get("email_verified") is not True:
            raise AuthError(403, "caller is not allowed")
        return claims["email"]

    def _claims_checked_here(self, token):
        try:
            return id_token.verify_oauth2_token(
                token, self._request, audience=self.audience,
                clock_skew_in_seconds=CLOCK_SKEW_SECONDS)
        except exceptions.TransportError:
            # Not the caller's fault, and a retry can succeed.
            raise AuthError(503, "could not fetch Google's public keys") from None
        except (ValueError, exceptions.GoogleAuthError) as error:
            raise AuthError(401, _reason(error)) from None

    def _claims_checked_by_platform(self, token):
        if not self.trust_platform_signature:
            raise AuthError(401, "signature missing")
        try:
            claims = jwt.decode(token, verify=False)
            expires = float(claims["exp"])
        except (ValueError, KeyError, TypeError, exceptions.GoogleAuthError):
            raise AuthError(401, "malformed token") from None
        if claims.get("iss") not in ISSUERS:
            raise AuthError(401, "wrong issuer")
        if claims.get("aud") != self.audience:
            raise AuthError(401, "wrong audience")
        if expires + CLOCK_SKEW_SECONDS < time.time():
            raise AuthError(401, "token expired")
        return claims


def _reason(error):
    """Short reason for the log. The library's own text can include parts of the token."""
    text = str(error).lower()
    for word, reason in (("expired", "token expired"), ("audience", "wrong audience"),
                         ("issuer", "wrong issuer"), ("signature", "signature does not match"),
                         ("certificate", "signed by an unknown key")):
        if word in text:
            return reason
    return "malformed token"
