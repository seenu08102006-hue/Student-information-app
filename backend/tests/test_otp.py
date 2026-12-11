"""Email verification at sign-up. No real email is sent: the mailer is faked."""
from __future__ import annotations

import pytest

from app.core import config
from app.core.models import EmailOtp, User
from app.services import mailer

from .conftest import PASSWORD

EMAIL = "new.student@example.com"


@pytest.fixture
def otp_on(monkeypatch):
    sent: list[tuple[str, str]] = []
    monkeypatch.setattr(config, "EMAIL_ENABLED", True)
    monkeypatch.setattr(config, "REQUIRE_EMAIL_OTP", True)
    monkeypatch.setattr(config, "OTP_RESEND_SECONDS", 0)
    monkeypatch.setattr(mailer, "send_email", lambda to, subject, body: sent.append((to, body)))
    return sent


def _code(sent) -> str:
    return sent[-1][1].split("code is ")[1][:6]


def _register(client, otp: str = "", email: str = EMAIL):
    return client.post(
        "/api/auth/register", json={"email": email, "password": PASSWORD, "otp": otp}
    )


def test_registration_without_code_is_refused(client, otp_on):
    assert _register(client).status_code == 400


def test_code_is_emailed_and_creates_a_verified_account(client, otp_on, db):
    assert client.post("/api/auth/otp/request", json={"email": EMAIL}).status_code == 200
    assert otp_on[0][0] == EMAIL
    assert _register(client, _code(otp_on)).status_code == 201
    user = db.query(User).filter_by(email=EMAIL).one()
    assert user.email_verified_at is not None
    assert db.get(EmailOtp, (EMAIL, "signup")) is None  # a code works once


def test_wrong_code_is_refused_and_locks_after_too_many_tries(client, otp_on, db):
    client.post("/api/auth/otp/request", json={"email": EMAIL})
    good = _code(otp_on)
    wrong = "000000" if good != "000000" else "111111"
    for _ in range(config.OTP_MAX_TRIES):
        assert _register(client, wrong).status_code == 400
    assert _register(client, good).status_code == 400  # row is gone: request a new code
    assert db.query(User).filter_by(email=EMAIL).count() == 0


def test_expired_code_is_refused(client, otp_on, db):
    client.post("/api/auth/otp/request", json={"email": EMAIL})
    from datetime import timedelta
    from app.core.db import now_utc
    row = db.get(EmailOtp, (EMAIL, "signup"))
    row.expires_at = now_utc() - timedelta(seconds=1)
    db.commit()
    assert _register(client, _code(otp_on)).status_code == 400


def test_code_is_bound_to_its_email(client, otp_on):
    client.post("/api/auth/otp/request", json={"email": EMAIL})
    assert _register(client, _code(otp_on), email="someone.else@example.com").status_code == 400


def test_only_a_hash_is_stored(client, otp_on, db):
    client.post("/api/auth/otp/request", json={"email": EMAIL})
    assert _code(otp_on) not in db.get(EmailOtp, (EMAIL, "signup")).code_hash


def test_resend_cooldown(client, otp_on, monkeypatch):
    monkeypatch.setattr(config, "OTP_RESEND_SECONDS", 60)
    assert client.post("/api/auth/otp/request", json={"email": EMAIL}).status_code == 200
    assert client.post("/api/auth/otp/request", json={"email": EMAIL}).status_code == 429


def test_existing_account_cannot_request_a_code(client, otp_on):
    assert client.post(
        "/api/auth/otp/request", json={"email": EMAIL}
    ).status_code == 200
    assert _register(client, _code(otp_on)).status_code == 201
    assert client.post("/api/auth/otp/request", json={"email": EMAIL}).status_code == 409


def test_mail_failure_returns_503_and_leaves_no_code(client, otp_on, monkeypatch, db):
    def boom(*a, **k):
        raise mailer.MailError("down")
    monkeypatch.setattr(mailer, "send_email", boom)
    assert client.post("/api/auth/otp/request", json={"email": EMAIL}).status_code == 503
    assert db.get(EmailOtp, (EMAIL, "signup")) is None


def test_required_but_email_unconfigured_blocks_signup(client, monkeypatch):
    monkeypatch.setattr(config, "REQUIRE_EMAIL_OTP", True)
    monkeypatch.setattr(config, "EMAIL_ENABLED", False)
    assert client.post("/api/auth/otp/request", json={"email": EMAIL}).status_code == 503
    assert _register(client).status_code == 503


def test_when_not_required_signup_works_as_before(client):
    assert client.post("/api/auth/otp/request", json={"email": EMAIL}).status_code == 404
    assert _register(client).status_code == 201
    assert client.get("/api/status").json()["email_verification"] is False


# --- early check of the sign-up code ------------------------------------------

def test_verify_endpoint_checks_without_using_up_the_code(client, otp_on):
    client.post("/api/auth/otp/request", json={"email": EMAIL})
    code = _code(otp_on)
    wrong = "000000" if code != "000000" else "111111"
    assert client.post("/api/auth/otp/verify", json={"email": EMAIL, "code": wrong}).status_code == 400
    assert client.post("/api/auth/otp/verify", json={"email": EMAIL, "code": code}).status_code == 200
    assert _register(client, code).status_code == 201  # still valid for registration


def test_verify_guesses_count_toward_lockout(client, otp_on):
    client.post("/api/auth/otp/request", json={"email": EMAIL})
    code = _code(otp_on)
    wrong = "000000" if code != "000000" else "111111"
    for _ in range(config.OTP_MAX_TRIES):
        client.post("/api/auth/otp/verify", json={"email": EMAIL, "code": wrong})
    assert client.post("/api/auth/otp/verify", json={"email": EMAIL, "code": code}).status_code == 400


# --- forgotten password ---------------------------------------------------------

NEW_PASSWORD = "a-brand-new-passphrase"


@pytest.fixture
def mail_on(monkeypatch):
    sent: list[tuple[str, str]] = []
    monkeypatch.setattr(config, "EMAIL_ENABLED", True)
    monkeypatch.setattr(config, "OTP_RESEND_SECONDS", 0)
    monkeypatch.setattr(mailer, "send_email", lambda to, subject, body: sent.append((to, body)))
    return sent


def _make_account(client):
    assert client.post("/api/auth/register", json={"email": EMAIL, "password": PASSWORD}).status_code == 201


def _reset(client, code, password=NEW_PASSWORD):
    return client.post(
        "/api/auth/password/reset", json={"email": EMAIL, "code": code, "new_password": password}
    )


def test_password_reset_happy_path_signs_out_old_tokens(client, mail_on):
    _make_account(client)
    old = client.post("/api/auth/login", json={"email": EMAIL, "password": PASSWORD}).json()["token"]
    assert client.post("/api/auth/password/forgot", json={"email": EMAIL}).status_code == 200
    r = _reset(client, _code(mail_on))
    assert r.status_code == 200 and r.json()["token"]
    assert client.get("/api/me", headers={"Authorization": f"Bearer {old}"}).status_code == 401
    assert client.post("/api/auth/login", json={"email": EMAIL, "password": PASSWORD}).status_code == 401
    assert client.post("/api/auth/login", json={"email": EMAIL, "password": NEW_PASSWORD}).status_code == 200
    assert _reset(client, _code(mail_on)).status_code == 400  # single use


def test_forgot_does_not_reveal_whether_an_account_exists(client, mail_on):
    _make_account(client)
    known = client.post("/api/auth/password/forgot", json={"email": EMAIL})
    unknown = client.post("/api/auth/password/forgot", json={"email": "nobody@example.com"})
    assert known.status_code == unknown.status_code == 200
    assert known.json() == unknown.json()
    assert [to for to, _ in mail_on] == [EMAIL]  # only the real account got mail


def test_reset_code_cannot_be_used_for_signup_or_vice_versa(client, mail_on, monkeypatch):
    _make_account(client)
    client.post("/api/auth/password/forgot", json={"email": EMAIL})
    reset_code = _code(mail_on)
    monkeypatch.setattr(config, "REQUIRE_EMAIL_OTP", True)
    assert client.post("/api/auth/otp/verify", json={"email": EMAIL, "code": reset_code}).status_code == 400


def test_reset_rejects_wrong_code_and_weak_password(client, mail_on):
    _make_account(client)
    client.post("/api/auth/password/forgot", json={"email": EMAIL})
    code = _code(mail_on)
    wrong = "000000" if code != "000000" else "111111"
    assert _reset(client, wrong).status_code == 400
    assert _reset(client, code, password="short").status_code == 422
    assert _reset(client, code).status_code == 200


def test_reset_needs_email_configured(client, monkeypatch):
    monkeypatch.setattr(config, "EMAIL_ENABLED", False)
    assert client.post("/api/auth/password/forgot", json={"email": EMAIL}).status_code == 503
    assert _reset(client, "123456").status_code == 503


def test_messages_say_how_many_tries_are_left(client, otp_on, monkeypatch):
    monkeypatch.setattr(config, "OTP_MAX_TRIES", 3)
    client.post("/api/auth/otp/request", json={"email": EMAIL})
    wrong = "000000" if _code(otp_on) != "000000" else "111111"
    check = lambda: client.post("/api/auth/otp/verify", json={"email": EMAIL, "code": wrong}).json()["detail"]
    assert check() == "That code is not right. 2 tries left."
    assert check() == "That code is not right. 1 try left."
    assert check() == "Too many wrong tries. Request a new code."
    assert check() == "That code has expired. Request a new one."
