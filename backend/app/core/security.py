"""Password hashing and bearer tokens, standard library only.

Passwords are stored as PBKDF2-HMAC-SHA256 with a per-user random salt. The
plaintext is never written anywhere: not to the database, not to the logs, and
there is deliberately no endpoint that can read one back. An administrator can
disable an account or trigger a reset, but cannot look up a password.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import re
import time
from typing import Any

from .config import SECRET_KEY, TOKEN_TTL_SECONDS

_ITERATIONS = 240_000
_ALGO = "pbkdf2_sha256"

EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[A-Za-z]{2,}$")


# --- passwords -------------------------------------------------------------

def hash_password(password: str) -> str:
    salt = os.urandom(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, _ITERATIONS)
    return "${}${}${}${}".format(
        _ALGO,
        _ITERATIONS,
        base64.b64encode(salt).decode(),
        base64.b64encode(digest).decode(),
    )


def verify_password(password: str, stored: str) -> bool:
    try:
        _, algo, iterations, salt_b64, digest_b64 = stored.split("$")
        if algo != _ALGO:
            return False
        salt = base64.b64decode(salt_b64)
        expected = base64.b64decode(digest_b64)
        actual = hashlib.pbkdf2_hmac(
            "sha256", password.encode("utf-8"), salt, int(iterations)
        )
    except (ValueError, TypeError):
        return False
    return hmac.compare_digest(actual, expected)


def password_problem(password: str) -> str | None:
    """Return a human readable reason the password is unacceptable, or None."""
    if len(password) < 8:
        return "Password must be at least 8 characters."
    if len(password) > 256:
        return "Password must be at most 256 characters."
    if password.lower() in {"password", "12345678", "qwertyui", "studentpulse"}:
        return "That password is too common."
    return None


# --- tokens ----------------------------------------------------------------

def _b64url(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


def _b64url_decode(data: str) -> bytes:
    padding = "=" * (-len(data) % 4)
    return base64.urlsafe_b64decode(data + padding)


def create_token(user_id: int, token_version: int = 0) -> str:
    """Signed login token.

    Carries no personal data (tokens can be decoded by whoever holds them).
    "tv" must match the user's current token_version, so bumping that number
    (disable account, sign out everywhere) kills every older token at once.
    """
    header = {"alg": "HS256", "typ": "JWT"}
    issued = int(time.time())
    payload = {
        "sub": str(user_id),
        "tv": token_version,
        "iat": issued,
        "exp": issued + TOKEN_TTL_SECONDS,
    }
    segments = [
        _b64url(json.dumps(header, separators=(",", ":")).encode()),
        _b64url(json.dumps(payload, separators=(",", ":")).encode()),
    ]
    signing_input = ".".join(segments).encode("ascii")
    signature = hmac.new(SECRET_KEY.encode(), signing_input, hashlib.sha256).digest()
    segments.append(_b64url(signature))
    return ".".join(segments)


def decode_token(token: str) -> dict[str, Any] | None:
    try:
        header_b64, payload_b64, signature_b64 = token.split(".")
    except ValueError:
        return None
    # Only our own algorithm is accepted ("alg": "none" tricks fail here).
    try:
        header = json.loads(_b64url_decode(header_b64))
    except (ValueError, TypeError, json.JSONDecodeError):
        return None
    if not isinstance(header, dict) or header.get("alg") != "HS256":
        return None
    signing_input = f"{header_b64}.{payload_b64}".encode("ascii")
    expected = hmac.new(SECRET_KEY.encode(), signing_input, hashlib.sha256).digest()
    try:
        provided = _b64url_decode(signature_b64)
    except (ValueError, TypeError):
        return None
    if not hmac.compare_digest(expected, provided):
        return None
    try:
        payload = json.loads(_b64url_decode(payload_b64))
    except (ValueError, TypeError, json.JSONDecodeError):
        return None
    if not isinstance(payload, dict):
        return None
    if int(payload.get("exp", 0)) < int(time.time()):
        return None
    return payload
