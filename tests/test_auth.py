"""Unit tests for the token check. Offline: the tests act as Google and sign their own tokens."""
import base64
import json
import sys
import time
import unittest
from pathlib import Path
from unittest import mock

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from google.auth import crypt, exceptions, jwt

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "function"))

from auth import STRIPPED_SIGNATURE, AuthError, TokenVerifier  # noqa: E402

AUDIENCE = "https://detect-anomalies.example.com"
CALLER = "transaction-invoker@test-project.iam.gserviceaccount.com"


def new_key(key_id):
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    private = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.TraditionalOpenSSL,
                                serialization.NoEncryption())
    public = key.public_key().public_bytes(serialization.Encoding.PEM,
                                           serialization.PublicFormat.SubjectPublicKeyInfo)
    return crypt.RSASigner.from_string(private, key_id), public.decode()


GOOGLE, GOOGLE_PUBLIC = new_key("google")
ATTACKER, _ = new_key("google")  # claims to be the same key


def claims(**changes):
    now = int(time.time())
    return {"iss": "https://accounts.google.com", "aud": AUDIENCE, "email": CALLER,
            "email_verified": True, "iat": now, "exp": now + 3600, **changes}


def token(signer=GOOGLE, **changes):
    return jwt.encode(signer, claims(**changes)).decode()


def segment(data):
    return base64.urlsafe_b64encode(json.dumps(data).encode()).decode().rstrip("=")


def stripped(**changes):
    return token(**changes).rsplit(".", 1)[0] + "." + STRIPPED_SIGNATURE


class AuthCase(unittest.TestCase):
    def setUp(self):
        patcher = mock.patch("google.oauth2.id_token._fetch_certs", return_value={"google": GOOGLE_PUBLIC})
        self.fetch = patcher.start()
        self.addCleanup(patcher.stop)
        self.verifier = TokenVerifier(AUDIENCE, CALLER)

    def refused(self, header, status, reason, verifier=None):
        with self.assertRaises(AuthError) as caught:
            (verifier or self.verifier).verify(header)
        self.assertEqual((caught.exception.status, caught.exception.reason), (status, reason))


class SignedToken(AuthCase):
    def test_right_caller_is_accepted(self):
        self.assertEqual(self.verifier.verify(f"Bearer {token()}"), CALLER)

    def test_no_token(self):
        for header in (None, "", "Bearer ", "Basic abc"):
            with self.subTest(header):
                self.refused(header, 401, "no bearer token")

    def test_garbage_token(self):
        self.refused("Bearer not-a-token", 401, "malformed token")

    def test_expired_token(self):
        past = int(time.time()) - 7200
        self.refused(f"Bearer {token(iat=past, exp=past + 3600)}", 401, "token expired")

    def test_token_for_another_service(self):
        self.refused(f"Bearer {token(aud='https://other.example.com')}", 401, "wrong audience")

    def test_wrong_issuer(self):
        self.refused(f"Bearer {token(iss='https://evil.example.com')}", 401, "wrong issuer")

    def test_signed_by_an_attacker(self):
        self.refused(f"Bearer {token(signer=ATTACKER)}", 401, "signature does not match")

    def test_edited_after_signing(self):
        head, _, signature = token(email="someone@example.com").split(".")
        self.refused(f"Bearer {head}.{segment(claims())}.{signature}", 401, "signature does not match")

    def test_alg_none(self):
        forged = f"{segment({'alg': 'none', 'typ': 'JWT'})}.{segment(claims())}."
        with self.assertRaises(AuthError) as caught:
            self.verifier.verify(f"Bearer {forged}")
        self.assertEqual(caught.exception.status, 401)

    def test_valid_token_from_another_identity(self):
        self.refused(f"Bearer {token(email='other@example.com')}", 403, "caller is not allowed")
        self.refused(f"Bearer {token(email_verified=False)}", 403, "caller is not allowed")

    def test_key_server_down_asks_for_a_retry(self):
        self.fetch.side_effect = exceptions.TransportError("down")
        self.refused(f"Bearer {token()}", 503, "could not fetch Google's public keys")


class StrippedSignature(AuthCase):
    def setUp(self):
        super().setUp()
        self.trusting = TokenVerifier(AUDIENCE, CALLER, trust_platform_signature=True)

    def test_refused_by_default(self):
        self.refused(f"Bearer {stripped()}", 401, "signature missing")

    def test_accepted_when_the_platform_checks_it(self):
        self.assertEqual(self.trusting.verify(f"Bearer {stripped()}"), CALLER)

    def test_claims_are_still_checked(self):
        self.refused(f"Bearer {stripped(aud='other')}", 401, "wrong audience", self.trusting)
        self.refused(f"Bearer {stripped(iss='other')}", 401, "wrong issuer", self.trusting)
        self.refused(f"Bearer {stripped(exp=1)}", 401, "token expired", self.trusting)
        self.refused(f"Bearer {stripped(email='other@example.com')}", 403, "caller is not allowed", self.trusting)


class Settings(unittest.TestCase):
    def test_missing_setting_stops_startup(self):
        with mock.patch.dict("os.environ", {"EXPECTED_AUDIENCE": AUDIENCE}, clear=True):
            with self.assertRaises(KeyError):
                TokenVerifier.from_env()
        with self.assertRaises(ValueError):
            TokenVerifier(AUDIENCE, "")


if __name__ == "__main__":
    unittest.main()
