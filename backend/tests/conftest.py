"""Test setup.

By default tests run on a throwaway SQLite file. Set TEST_DATABASE_URL to a
PostgreSQL URL (CI does) to run the very same tests against PostgreSQL.
Nothing here touches the network: sources are never fetched, payment calls
are replaced by fakes.
"""
from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path

# Must happen before any "app" import: configuration is read at import time.
_TMP = Path(tempfile.mkdtemp(prefix="studentpulse-test-"))
os.environ["STUDENTPULSE_DATA_DIR"] = str(_TMP)
os.environ["DATABASE_URL"] = os.environ.get("TEST_DATABASE_URL") or f"sqlite:///{(_TMP / 'test.db').as_posix()}"
os.environ["STUDENTPULSE_COLLECTOR"] = "0"
os.environ["STUDENTPULSE_SECRET"] = "test-secret-not-used-anywhere-else"
os.environ["RAZORPAY_KEY_ID"] = "rzp_test_key"
os.environ["RAZORPAY_KEY_SECRET"] = "test-key-secret"
os.environ["RAZORPAY_WEBHOOK_SECRET"] = "test-webhook-secret"
os.environ.pop("STUDENTPULSE_FCM_CREDENTIALS", None)

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import delete  # noqa: E402

from app.api import auth as auth_module  # noqa: E402
from app.collectors.base import RawItem  # noqa: E402
from app.core.db import SessionLocal, migrate  # noqa: E402
from app.core.models import (  # noqa: E402
    AuditLog, Base, CollectorRun, Event, Payment, Plan, Subscription, User, WebhookEvent,
)
from app.core.security import hash_password  # noqa: E402
from app.main import app  # noqa: E402
from app.processing.ingest import ingest_items  # noqa: E402

PASSWORD = "correct-horse-battery"

# Tables wiped between tests. "plans" keeps its seeded rows.
_WIPE = [t for t in reversed(Base.metadata.sorted_tables) if t.name != "plans"]


@pytest.fixture(scope="session", autouse=True)
def _schema():
    migrate()  # the real migrations, so they are tested too
    yield


@pytest.fixture(autouse=True)
def clean():
    with SessionLocal() as db:
        for table in _WIPE:
            db.execute(delete(table))
        # Plans survive the wipe but tests change them: restore the seed.
        for code, price in (("monthly", 4900), ("quarterly", 12900), ("yearly", 49900)):
            plan = db.get(Plan, code)
            plan.price_paise, plan.provider_plan_id, plan.active = price, None, True
        db.commit()
    auth_module._attempts.clear()
    auth_module._otp_requests.clear()
    yield


@pytest.fixture
def client():
    with TestClient(app) as c:
        yield c


@pytest.fixture
def db():
    with SessionLocal() as session:
        yield session


# --- helpers ----------------------------------------------------------------------

def register(client, email="student@example.com", domains=("ai", "cse"),
             categories=("hackathon", "contest"), password=PASSWORD):
    r = client.post("/api/auth/register", json={
        "email": email, "password": password, "name": "Test Student",
        "institution": "Test College", "graduation_year": 2028,
        "domains": list(domains), "categories": list(categories),
    })
    assert r.status_code == 201, r.text
    body = r.json()
    return body["user"], {"Authorization": f"Bearer {body['token']}"}


def make_owner(client, email="owner@example.com"):
    """Owners can only be created server-side, never through the API."""
    with SessionLocal() as db:
        db.add(User(email=email, password_hash=hash_password(PASSWORD), name="Owner", role="owner"))
        db.commit()
    r = client.post("/api/auth/login", json={"email": email, "password": PASSWORD})
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['token']}"}


def seed_events(items=None, source="devpost", hosts=("devpost.com",)):
    """Insert events through the real ingest path. Returns their ids."""
    items = items if items is not None else [
        RawItem(title="Global AI Hackathon", url="https://devpost.com/ai-hack",
                summary="Build machine learning apps. Open to all undergraduate students. "
                        "Last date to register: 31 Dec 2099.",
                organizer="AI Club", location="Online", prize="$ 5,000", category_hint="hackathon"),
        RawItem(title="Rural Health Scholarship", url="https://devpost.com/health",
                summary="Scholarship for medical and nursing students.", category_hint="scholarship"),
        RawItem(title="Codeforces Round 999", url="https://devpost.com/cf999",
                summary="Competitive programming algorithms contest.", category_hint="contest"),
        RawItem(title="Quantum paper on transformers", url="https://elsewhere.example.org/paper",
                summary="We propose a new transformer model for natural language processing.",
                category_hint="research"),
    ]
    _, ids = ingest_items(source, items, hosts)
    return ids
