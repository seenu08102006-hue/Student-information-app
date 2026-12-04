"""Push notification logic, tested without a Firebase project.

Uses a throwaway database, a freshly generated fake service account key, and
an intercepted network call, so nothing leaves this machine.

    cd backend
    .venv/Scripts/python.exe tests/test_push.py
"""
from __future__ import annotations

import json
import os
import sys
import tempfile
from pathlib import Path

# Isolate before the app modules read their configuration.
_TMP = Path(tempfile.mkdtemp(prefix="studentpulse-push-test-"))
os.environ["STUDENTPULSE_DATA_DIR"] = str(_TMP)
os.environ["STUDENTPULSE_DB"] = str(_TMP / "test.db")
os.environ["STUDENTPULSE_COLLECTOR"] = "0"
os.environ.pop("STUDENTPULSE_FCM_CREDENTIALS", None)

# Make "app" importable however this file is launched.
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app.collectors.base import RawItem  # noqa: E402
from app.core.db import get_connection, init_db, now_iso, transaction  # noqa: E402
from app.core.security import hash_password  # noqa: E402
from app.processing.ingest import has_succeeded_before, ingest_items, record_run  # noqa: E402
from app.services import push  # noqa: E402

passed = failed = 0


def check(label: str, condition: bool, detail: str = "") -> None:
    global passed, failed
    if condition:
        passed += 1
        print(f"  PASS  {label}" + (f"  ({detail})" if detail else ""))
    else:
        failed += 1
        print(f"  FAIL  {label}  {detail}")


def make_user(email: str, domains: list[str], categories: list[str], tokens: list[str]) -> int:
    with transaction() as conn:
        cur = conn.execute(
            """INSERT INTO users (email, password_hash, name, domains, categories, created_at)
               VALUES (?, ?, ?, ?, ?, ?)""",
            (email, hash_password("irrelevant-pass"), email.split("@")[0],
             json.dumps(domains), json.dumps(categories), now_iso()),
        )
        uid = cur.lastrowid
        for token in tokens:
            conn.execute(
                "INSERT INTO devices (user_id, token, platform, created_at) VALUES (?, ?, 'android', ?)",
                (uid, token, now_iso()),
            )
    return uid


def fake_service_account() -> Path:
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa

    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pem = key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    ).decode()
    path = _TMP / "service-account.json"
    path.write_text(json.dumps({
        "type": "service_account",
        "project_id": "studentpulse-test",
        "private_key_id": "test",
        "private_key": pem,
        "client_email": "push@studentpulse-test.iam.gserviceaccount.com",
        "client_id": "1",
        "token_uri": "https://oauth2.googleapis.com/token",
    }), encoding="utf-8")
    return path


def main() -> int:
    init_db()

    print("\n[1] dormant without Firebase")
    check("sender is off with no credentials", push.sender.enabled is False)
    check("notify is a no-op when off", push.notify_new_events([1, 2, 3])["sent"] == 0)
    bad = push.PushSender(str(_TMP / "missing.json"))
    check("missing key file is reported, not raised",
          not bad.enabled and "not found" in (bad.status()["problem"] or ""))

    print("\n[2] first run of a source never notifies")
    check("brand-new source is not warmed up", has_succeeded_before("devpost") is False)
    record_run("devpost", now_iso(), 1, 1)
    check("after one clean run it is", has_succeeded_before("devpost") is True)
    record_run("flaky", now_iso(), 0, 0, "TimeoutError")
    check("a failed run does not count", has_succeeded_before("flaky") is False)

    print("\n[3] ingest returns the ids it inserted")
    items = [
        RawItem(title="Global AI Hackathon", url="https://example.com/ai-hack",
                summary="Build machine learning apps", organizer="AI Club",
                category_hint="hackathon"),
        RawItem(title="Rural Health Scholarship", url="https://example.com/health",
                summary="Scholarship for medical and nursing students",
                category_hint="scholarship"),
        RawItem(title="Codeforces Round 999", url="https://example.com/cf999",
                summary="Competitive programming", category_hint="contest"),
    ]
    found, new_ids = ingest_items("devpost", items)
    check("three new rows", found == 3 and len(new_ids) == 3, str(new_ids))
    _, again = ingest_items("devpost", items)
    check("re-ingesting the same items inserts nothing", again == [])

    print("\n[4] who gets what")
    ai = make_user("ai@example.com", ["ai"], [], ["tok-ai-1", "tok-ai-2"])
    med = make_user("med@example.com", ["medical"], [], ["tok-med"])
    coder = make_user("coder@example.com", ["cse"], ["contest", "hackathon"], ["tok-coder"])
    make_user("law@example.com", ["law"], [], ["tok-law"])
    make_user("nodevice@example.com", ["ai"], [], [])

    plans = {p.user_id: p for p in push.plan_notifications(new_ids)}
    check("AI student gets one message", ai in plans and plans[ai].match_count == 1)
    check("...about the AI hackathon", plans[ai].body == "Global AI Hackathon")
    check("...with a specific title", plans[ai].title.startswith("New hackathon"),
          plans[ai].title)
    check("...sent to both their phones", sorted(plans[ai].tokens) == ["tok-ai-1", "tok-ai-2"])
    check("...and opens that event", plans[ai].data.get("event_id") == str(new_ids[0]))
    check("medical student gets the scholarship",
          med in plans and "Scholarship" in plans[med].body)
    check("coder gets ONE summary for two matches, not two pings",
          coder in plans and plans[coder].match_count == 2
          and plans[coder].title == "2 new opportunities for you", plans[coder].title)
    check("summary opens the feed", plans[coder].data == {"open": "feed"})
    check("law student with no match gets nothing",
          all(p.tokens != ["tok-law"] for p in plans.values()))
    check("student without a device is skipped", len(plans) == 3, f"{len(plans)} planned")

    print("\n[5] sending (network intercepted)")
    key = fake_service_account()
    sender = push.PushSender(str(key))
    check("sender turns on with a valid key file", sender.enabled,
          str(sender.status().get("problem")))
    sender._token = lambda: "fake-access-token"  # skip the real OAuth exchange

    sent_bodies: list[dict] = []

    class FakeResponse:
        def __init__(self, status: int, text: str = "") -> None:
            self.status_code = status
            self.text = text

    def fake_post(url, json=None, headers=None, timeout=None):  # noqa: A002
        sent_bodies.append({"url": url, "json": json, "headers": headers})
        token = json["message"]["token"]
        if token == "tok-ai-2":
            return FakeResponse(404, '{"error": {"status": "NOT_FOUND", "details": '
                                     '[{"errorCode": "UNREGISTERED"}]}}')
        if token == "tok-med":
            return FakeResponse(500, "backend error")
        return FakeResponse(200, "{}")

    original_post = push.httpx.post
    original_sender = push.sender
    push.httpx.post = fake_post
    push.sender = sender
    try:
        stats = push.notify_new_events(new_ids)
    finally:
        push.httpx.post = original_post
        push.sender = original_sender

    check("three students notified", stats["users"] == 3, str(stats))
    check("two delivered, one token gone, one server error",
          stats["sent"] == 2 and stats["gone"] == 1 and stats["failed"] == 1, str(stats))
    first = sent_bodies[0]
    check("uses the FCM v1 endpoint for the project",
          first["url"] == "https://fcm.googleapis.com/v1/projects/studentpulse-test/messages:send")
    check("authenticates with a bearer token",
          first["headers"]["Authorization"] == "Bearer fake-access-token")
    check("high priority on the app's channel",
          first["json"]["message"]["android"] == {
              "priority": "high", "notification": {"channel_id": "opportunities"}})
    remaining = [r["token"] for r in get_connection().execute("SELECT token FROM devices")]
    check("uninstalled phone's token is deleted", "tok-ai-2" not in remaining)
    check("other tokens are kept, even after a server error",
          {"tok-ai-1", "tok-med", "tok-coder", "tok-law"} <= set(remaining))

    print(f"\n{'=' * 52}\n  {passed} passed, {failed} failed\n{'=' * 52}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
