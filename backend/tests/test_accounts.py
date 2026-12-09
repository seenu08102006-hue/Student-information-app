"""Sign up, sign in, profile, tokens, deletion."""
from __future__ import annotations

import base64
import json

from sqlalchemy import select

from app.core.models import AuditLog, Bookmark, Device, User
from app.core.security import create_token, decode_token, hash_password, verify_password

from .conftest import PASSWORD, register, seed_events


def test_register_and_login(client):
    user, headers = register(client)
    assert user["domains"] == ["ai", "cse"] and user["role"] == "student"
    assert user["is_premium"] is False and user["domain_limit"] == 3
    r = client.post("/api/auth/login", json={"email": "STUDENT@example.com", "password": PASSWORD})
    assert r.status_code == 200 and r.json()["user"]["email"] == "student@example.com"
    assert client.get("/api/me", headers=headers).json()["name"] == "Test Student"


def test_register_validation(client):
    register(client)
    dup = client.post("/api/auth/register", json={"email": "student@example.com", "password": PASSWORD})
    assert dup.status_code == 409
    assert client.post("/api/auth/register", json={"email": "x@y.com", "password": "short"}).status_code == 422
    assert client.post("/api/auth/register", json={"email": "not-an-email", "password": PASSWORD}).status_code == 422
    assert client.post("/api/auth/register", json={"email": "a@b.co", "password": PASSWORD,
                                                   "graduation_year": 1800}).status_code == 422


def test_wrong_password_and_unknown_user_look_identical(client):
    register(client)
    wrong = client.post("/api/auth/login", json={"email": "student@example.com", "password": "nope-nope-nope"})
    unknown = client.post("/api/auth/login", json={"email": "nobody@example.com", "password": PASSWORD})
    assert wrong.status_code == unknown.status_code == 401
    assert wrong.json() == unknown.json()


def test_login_is_throttled_after_repeated_failures(client):
    register(client)
    for _ in range(8):
        client.post("/api/auth/login", json={"email": "student@example.com", "password": "bad-bad-bad"})
    blocked = client.post("/api/auth/login", json={"email": "student@example.com", "password": PASSWORD})
    assert blocked.status_code == 429


def test_failed_logins_are_audited(client, db):
    register(client)
    client.post("/api/auth/login", json={"email": "student@example.com", "password": "bad-bad-bad"})
    assert db.scalar(select(AuditLog).where(AuditLog.action == "login.failed")) is not None


def test_passwords_are_never_stored_readably(client, db):
    register(client)
    stored = db.scalar(select(User)).password_hash
    assert PASSWORD not in stored and stored.startswith("$pbkdf2_sha256$")
    assert verify_password(PASSWORD, stored) and not verify_password("wrong", stored)
    assert hash_password(PASSWORD) != hash_password(PASSWORD)  # random salt per hash


def test_protected_routes_reject_missing_and_bad_tokens(client):
    assert client.get("/api/feed").status_code == 401
    assert client.get("/api/feed", headers={"Authorization": "Bearer nonsense"}).status_code == 401


def test_token_with_algorithm_none_is_rejected(client):
    user, _ = register(client)
    forged_header = base64.urlsafe_b64encode(b'{"alg":"none","typ":"JWT"}').rstrip(b"=").decode()
    payload = base64.urlsafe_b64encode(json.dumps({"sub": str(user["id"]), "tv": 0, "exp": 9999999999}).encode()).rstrip(b"=").decode()
    for token in (f"{forged_header}.{payload}.", f"{forged_header}.{payload}.AAAA"):
        assert client.get("/api/me", headers={"Authorization": f"Bearer {token}"}).status_code == 401


def test_tampered_token_is_rejected(client):
    user, headers = register(client)
    token = headers["Authorization"].split()[1]
    head, body, sig = token.split(".")
    other = base64.urlsafe_b64encode(json.dumps({"sub": "999", "tv": 0, "exp": 9999999999}).encode()).rstrip(b"=").decode()
    assert decode_token(f"{head}.{other}.{sig}") is None


def test_token_carries_no_personal_data():
    payload = decode_token(create_token(7, 0))
    assert set(payload) == {"sub", "tv", "iat", "exp"}


def test_free_accounts_are_limited_to_three_domains(client):
    too_many = client.post("/api/auth/register", json={
        "email": "greedy@example.com", "password": PASSWORD, "domains": ["ai", "cse", "web", "mobile"]})
    assert too_many.status_code == 403 and "Premium" in too_many.json()["detail"]
    _, headers = register(client)
    r = client.patch("/api/me", headers=headers, json={"domains": ["ai", "cse", "web", "mobile"]})
    assert r.status_code == 403


def test_premium_accounts_can_follow_unlimited_domains(client, db):
    user, headers = register(client)
    from datetime import timedelta
    from app.core.db import now_utc
    row = db.get(User, user["id"]); row.premium_until = now_utc() + timedelta(days=30); db.commit()
    r = client.patch("/api/me", headers=headers, json={"domains": ["ai", "cse", "web", "mobile", "cloud"]})
    assert r.status_code == 200 and r.json()["domain_limit"] is None


def test_changing_password_signs_out_other_devices(client):
    _, old_headers = register(client)
    r = client.post("/api/me/password", headers=old_headers,
                    json={"current_password": PASSWORD, "new_password": "a-brand-new-passphrase"})
    assert r.status_code == 200
    assert client.get("/api/me", headers=old_headers).status_code == 401  # old session dead
    new_headers = {"Authorization": f"Bearer {r.json()['token']}"}
    assert client.get("/api/me", headers=new_headers).status_code == 200
    bad = client.post("/api/me/password", headers=new_headers,
                      json={"current_password": "wrong-wrong", "new_password": "another-passphrase"})
    assert bad.status_code == 401


def test_logout_everywhere_kills_tokens_and_devices(client, db):
    _, headers = register(client)
    client.post("/api/me/device", headers=headers, json={"token": "fcm-token-1"})
    assert client.post("/api/me/logout-all", headers=headers).status_code == 200
    assert client.get("/api/me", headers=headers).status_code == 401
    assert db.scalar(select(Device)) is None


def test_device_registration_moves_with_the_phone(client, db):
    _, a = register(client, "a@example.com")
    _, b = register(client, "b@example.com")
    client.post("/api/me/device", headers=a, json={"token": "shared-phone"})
    client.post("/api/me/device", headers=b, json={"token": "shared-phone"})
    rows = db.scalars(select(Device)).all()
    assert len(rows) == 1 and rows[0].user_id == client.get("/api/me", headers=b).json()["id"]


def test_account_deletion_removes_everything_but_payment_records(client, db):
    ids = seed_events()
    user, headers = register(client)
    client.post(f"/api/events/{ids[0]}/bookmark", headers=headers)
    client.post("/api/me/device", headers=headers, json={"token": "fcm-token-1"})
    assert client.delete("/api/me", headers=headers).status_code == 200
    assert client.get("/api/me", headers=headers).status_code == 401
    assert client.post("/api/auth/login", json={"email": "student@example.com", "password": PASSWORD}).status_code == 401
    db.expire_all()
    assert db.scalar(select(Bookmark)) is None and db.scalar(select(Device)) is None
    assert db.scalar(select(AuditLog).where(AuditLog.action == "account.deleted")) is not None


def test_hosting_database_links_use_the_installed_postgres_driver():
    from app.core.config import normalize_database_url as fix

    assert fix("postgres://u:p@h:5432/d") == "postgresql+psycopg://u:p@h:5432/d"
    assert fix("postgresql://u:p@h/d?sslmode=require") == "postgresql+psycopg://u:p@h/d?sslmode=require"
    assert fix("postgresql+psycopg://u:p@h/d") == "postgresql+psycopg://u:p@h/d"
    assert fix("sqlite:///data/x.sqlite3") == "sqlite:///data/x.sqlite3"
