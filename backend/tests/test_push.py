"""Push planning and sending, without a Firebase project or any network."""
from __future__ import annotations

import json
from datetime import timedelta

import pytest
from sqlalchemy import select

from app.collectors.base import RawItem
from app.core.db import now_utc
from app.core.models import Bookmark, Device, Event, User
from app.core.security import hash_password
from app.services import push

from .conftest import seed_events


def student(db, email, domains, categories, tokens, premium=False):
    user = User(email=email, password_hash=hash_password("x" * 12), name=email.split("@")[0],
                domains=list(domains), categories=list(categories),
                premium_until=now_utc() + timedelta(days=30) if premium else None)
    user.devices = [Device(token=t) for t in tokens]
    db.add(user); db.commit()
    return user


def fake_service_account(tmp_path):
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa

    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                            serialization.NoEncryption()).decode()
    path = tmp_path / "service-account.json"
    path.write_text(json.dumps({
        "type": "service_account", "project_id": "studentpulse-test", "private_key_id": "t",
        "private_key": pem, "client_email": "push@studentpulse-test.iam.gserviceaccount.com",
        "client_id": "1", "token_uri": "https://oauth2.googleapis.com/token"}), encoding="utf-8")
    return str(path)


class Resp:
    def __init__(self, status, text=""):
        self.status_code, self.text = status, text


def test_push_is_dormant_without_a_key():
    assert push.sender.enabled is False
    assert push.notify_new_events([1, 2, 3])["sent"] == 0
    assert push.send_deadline_reminders() == 0
    missing = push.PushSender("does-not-exist.json")
    assert not missing.enabled and "not found" in (missing.status()["problem"] or "")


def test_who_gets_what(db):
    ids = seed_events([
        RawItem(title="Global AI Hackathon", url="https://devpost.com/a", summary="machine learning",
                organizer="AI Club", category_hint="hackathon"),
        RawItem(title="Rural Health Scholarship", url="https://devpost.com/b",
                summary="medical and nursing students", category_hint="scholarship"),
        RawItem(title="Codeforces Round 999", url="https://devpost.com/c",
                summary="Competitive programming algorithms", category_hint="contest"),
    ])
    ai = student(db, "ai@example.com", ["ai"], [], ["t-ai-1", "t-ai-2"])
    med = student(db, "med@example.com", ["medical"], [], ["t-med"])
    coder = student(db, "coder@example.com", ["cse"], ["contest", "hackathon"], ["t-coder"])
    student(db, "law@example.com", ["law"], [], ["t-law"])
    student(db, "nophone@example.com", ["ai"], [], [])

    plans = {p.user_id: p for p in push.plan_notifications(ids)}
    assert plans[ai.id].title == "New hackathon · AI Club" and plans[ai.id].body == "Global AI Hackathon"
    assert sorted(plans[ai.id].tokens) == ["t-ai-1", "t-ai-2"] and plans[ai.id].data == {"event_id": str(ids[0])}
    assert "Scholarship" in plans[med.id].body
    assert plans[coder.id].title == "2 new opportunities for you" and plans[coder.id].data == {"open": "feed"}
    assert len(plans) == 3  # no match for law, nothing to send to nophone


def test_disabled_accounts_and_hidden_events_get_nothing(db):
    ids = seed_events()
    blocked = student(db, "blocked@example.com", ["ai"], ["hackathon"], ["t-blocked"])
    blocked.is_active = False; db.commit()
    assert push.plan_notifications(ids) == []
    blocked.is_active = True
    for event in db.scalars(select(Event)): event.active = False
    db.commit()
    assert push.plan_notifications(ids) == []


@pytest.fixture
def live_sender(tmp_path, monkeypatch):
    sender = push.PushSender(fake_service_account(tmp_path))
    assert sender.enabled, sender.status()
    sender._token = lambda: "fake-access-token"
    monkeypatch.setattr(push, "sender", sender)
    return sender


def test_sending_handles_every_outcome(db, live_sender, monkeypatch):
    ids = seed_events()
    student(db, "ai@example.com", ["ai"], [], ["t-ok", "t-gone"])
    student(db, "cs@example.com", ["cse"], ["contest"], ["t-error"])
    sent = []

    def fake_post(url, json=None, headers=None, timeout=None):
        sent.append((url, json, headers))
        token = json["message"]["token"]
        if token == "t-gone":
            return Resp(404, '{"error": {"details": [{"errorCode": "UNREGISTERED"}]}}')
        if token == "t-error":
            return Resp(500, "backend error")
        return Resp(200, "{}")

    monkeypatch.setattr(push.httpx, "post", fake_post)
    stats = push.notify_new_events(ids)
    assert stats["sent"] == 1 and stats["gone"] == 1 and stats["failed"] == 1
    url, body, headers = sent[0]
    assert url == "https://fcm.googleapis.com/v1/projects/studentpulse-test/messages:send"
    assert headers["Authorization"] == "Bearer fake-access-token"
    assert body["message"]["android"] == {"priority": "high", "notification": {"channel_id": "opportunities"}}
    db.expire_all()
    left = {d.token for d in db.scalars(select(Device))}
    assert "t-gone" not in left and {"t-ok", "t-error"} <= left  # only dead tokens are removed


def test_deadline_reminders_go_to_premium_students_once(db, live_sender, monkeypatch):
    ids = seed_events()
    event = db.get(Event, ids[0]); event.deadline = now_utc() + timedelta(hours=30); db.commit()
    premium = student(db, "pro@example.com", ["ai"], [], ["t-pro"], premium=True)
    free = student(db, "free@example.com", ["ai"], [], ["t-free"])
    for user in (premium, free):
        db.add(Bookmark(user_id=user.id, event_id=event.id))
    db.commit()
    messages = []
    monkeypatch.setattr(push.httpx, "post",
                        lambda url, json=None, headers=None, timeout=None: (messages.append(json["message"]), Resp(200, "{}"))[1])
    assert push.send_deadline_reminders() == 1
    assert [m["token"] for m in messages] == ["t-pro"] and messages[0]["notification"]["title"].startswith("Deadline in")
    assert push.send_deadline_reminders() == 0  # already reminded


def test_a_reminder_that_could_not_be_delivered_is_retried(db, live_sender, monkeypatch):
    ids = seed_events()
    event = db.get(Event, ids[0]); event.deadline = now_utc() + timedelta(hours=10); db.commit()
    user = student(db, "pro@example.com", ["ai"], [], ["t-pro"], premium=True)
    db.add(Bookmark(user_id=user.id, event_id=event.id)); db.commit()
    monkeypatch.setattr(push.httpx, "post", lambda *a, **k: Resp(500, "down"))
    assert push.send_deadline_reminders() == 0
    monkeypatch.setattr(push.httpx, "post", lambda *a, **k: Resp(200, "{}"))
    assert push.send_deadline_reminders() == 1
