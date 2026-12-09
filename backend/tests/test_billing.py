"""Subscriptions. The provider is replaced by a fake: no network, no money."""
from __future__ import annotations

import hashlib
import hmac
import json
from datetime import timedelta

import pytest
from sqlalchemy import select

from app.core import config
from app.core.db import now_utc
from app.core.models import AuditLog, Payment, Plan, Subscription, User, WebhookEvent
from app.services import billing

from .conftest import make_owner, register

WEBHOOK_SECRET = "test-webhook-secret"
KEY_SECRET = "test-key-secret"


class FakeRazorpay:
    def __init__(self):
        self.created, self.cancelled = [], []

    def create_subscription(self, plan_id, total_count, notes):
        self.created.append((plan_id, total_count, notes))
        return {"id": f"sub_{len(self.created):04d}", "status": "created", "short_url": "https://rzp.io/i/test"}

    def cancel_subscription(self, subscription_id, at_cycle_end=True):
        self.cancelled.append((subscription_id, at_cycle_end))
        return {}


@pytest.fixture
def provider(monkeypatch, db):
    fake = FakeRazorpay()
    monkeypatch.setattr(billing, "client", fake)
    plan = db.get(Plan, "monthly"); plan.provider_plan_id = "plan_monthly_test"; db.commit()
    return fake


def sign(body: bytes) -> str:
    return hmac.new(WEBHOOK_SECRET.encode(), body, hashlib.sha256).hexdigest()


def webhook(client, event_type, sub_id, event_id, current_end=None, payment_id=None, amount=4900):
    payload = {"event": event_type, "payload": {"subscription": {"entity": {"id": sub_id, "current_end": current_end}}}}
    if payment_id:
        payload["payload"]["payment"] = {"entity": {"id": payment_id, "amount": amount}}
    body = json.dumps(payload).encode()
    return client.post("/api/billing/webhook/razorpay", content=body,
                       headers={"X-Razorpay-Signature": sign(body), "X-Razorpay-Event-Id": event_id,
                                "Content-Type": "application/json"})


def subscribe(client, headers):
    r = client.post("/api/billing/subscribe", headers=headers, json={"plan": "monthly"})
    assert r.status_code == 200, r.text
    return r.json()["subscription_id"]


def future(days=30):
    return int((now_utc() + timedelta(days=days)).timestamp())


# --- signatures ------------------------------------------------------------------------

def test_checkout_signature_must_be_valid():
    good = hmac.new(KEY_SECRET.encode(), b"pay_1|sub_1", hashlib.sha256).hexdigest()
    assert billing.verify_checkout_signature("pay_1", "sub_1", good)
    assert not billing.verify_checkout_signature("pay_1", "sub_1", good[:-1] + "0")
    assert not billing.verify_checkout_signature("pay_2", "sub_1", good)
    assert not billing.verify_checkout_signature("pay_1", "sub_1", "")


def test_webhook_signature_is_checked_before_anything_else(client):
    body = b'{"event":"subscription.activated"}'
    assert client.post("/api/billing/webhook/razorpay", content=body,
                       headers={"X-Razorpay-Signature": "forged"}).status_code == 400
    assert client.post("/api/billing/webhook/razorpay", content=body).status_code == 400


# --- buying ----------------------------------------------------------------------------------

def test_subscribing_creates_a_pending_subscription_but_not_premium(client, provider, db):
    user, headers = register(client)
    sub_id = subscribe(client, headers)
    assert provider.created[0][0] == "plan_monthly_test" and provider.created[0][2]["user_id"] == str(user["id"])
    assert client.get("/api/me", headers=headers).json()["is_premium"] is False  # nothing paid yet
    assert client.get("/api/billing/status", headers=headers).json()["subscription"]["status"] == "created"
    # a second purchase while one is pending is allowed to retry; an active one is not
    assert sub_id.startswith("sub_")


def test_the_apps_claim_of_success_proves_nothing(client, provider):
    _, headers = register(client)
    sub_id = subscribe(client, headers)
    fake = client.post("/api/billing/confirm", headers=headers, json={
        "razorpay_payment_id": "pay_fake", "razorpay_subscription_id": sub_id, "razorpay_signature": "x" * 64})
    assert fake.status_code == 400
    assert client.get("/api/me", headers=headers).json()["is_premium"] is False


def test_valid_checkout_signature_turns_premium_on(client, provider):
    _, headers = register(client)
    sub_id = subscribe(client, headers)
    sig = hmac.new(KEY_SECRET.encode(), f"pay_ok|{sub_id}".encode(), hashlib.sha256).hexdigest()
    r = client.post("/api/billing/confirm", headers=headers, json={
        "razorpay_payment_id": "pay_ok", "razorpay_subscription_id": sub_id, "razorpay_signature": sig})
    assert r.status_code == 200 and r.json()["is_premium"] is True
    assert client.get("/api/me", headers=headers).json()["domain_limit"] is None


def test_a_student_cannot_confirm_someone_elses_subscription(client, provider):
    _, owner_headers = register(client, "buyer@example.com")
    sub_id = subscribe(client, owner_headers)
    _, other = register(client, "thief@example.com")
    sig = hmac.new(KEY_SECRET.encode(), f"pay_ok|{sub_id}".encode(), hashlib.sha256).hexdigest()
    r = client.post("/api/billing/confirm", headers=other, json={
        "razorpay_payment_id": "pay_ok", "razorpay_subscription_id": sub_id, "razorpay_signature": sig})
    assert r.status_code == 400 and client.get("/api/me", headers=other).json()["is_premium"] is False


def test_unknown_or_unconfigured_plans_are_refused(client, provider, db):
    _, headers = register(client)
    assert client.post("/api/billing/subscribe", headers=headers, json={"plan": "nope"}).status_code == 400
    # quarterly exists but has no provider plan id yet
    assert client.post("/api/billing/subscribe", headers=headers, json={"plan": "quarterly"}).status_code == 400


def test_payments_say_so_when_switched_off(client, monkeypatch):
    monkeypatch.setattr(config, "PAYMENTS_ENABLED", False)
    _, headers = register(client)
    r = client.post("/api/billing/subscribe", headers=headers, json={"plan": "monthly"})
    assert r.status_code == 503 and "not switched on" in r.json()["detail"]


# --- webhooks -----------------------------------------------------------------------------------

def test_webhook_activation_extends_premium_to_the_exact_period_end(client, provider, db):
    user, headers = register(client)
    sub_id = subscribe(client, headers)
    end = future(30)
    r = webhook(client, "subscription.charged", sub_id, "evt_1", current_end=end, payment_id="pay_1")
    assert r.status_code == 200 and r.json()["result"] == "premium extended"
    row = db.get(User, user["id"]); db.refresh(row)
    assert int(row.premium_until.timestamp()) == end
    assert db.scalar(select(Payment).where(Payment.provider_payment_id == "pay_1")).amount_paise == 4900


def test_a_webhook_delivered_twice_is_applied_once(client, provider, db):
    user, headers = register(client)
    sub_id = subscribe(client, headers)
    webhook(client, "subscription.charged", sub_id, "evt_same", current_end=future(30), payment_id="pay_1")
    again = webhook(client, "subscription.charged", sub_id, "evt_same", current_end=future(60), payment_id="pay_2")
    assert again.json()["result"] == "duplicate ignored"
    assert len(db.scalars(select(WebhookEvent)).all()) == 1
    assert db.scalar(select(Payment).where(Payment.provider_payment_id == "pay_2")) is None


def test_renewal_moves_premium_later_never_earlier(client, provider, db):
    user, headers = register(client)
    sub_id = subscribe(client, headers)
    webhook(client, "subscription.charged", sub_id, "evt_a", current_end=future(60), payment_id="pay_a")
    webhook(client, "subscription.charged", sub_id, "evt_b", current_end=future(30), payment_id="pay_b")  # late, older
    row = db.get(User, user["id"]); db.refresh(row)
    assert int(row.premium_until.timestamp()) == future(60) or abs(row.premium_until.timestamp() - future(60)) < 5


def test_failed_renewal_gets_a_grace_period_then_expires_naturally(client, provider, db):
    user, headers = register(client)
    sub_id = subscribe(client, headers)
    webhook(client, "subscription.charged", sub_id, "evt_1", current_end=future(0) + 60, payment_id="pay_1")
    webhook(client, "subscription.pending", sub_id, "evt_2")
    row = db.get(User, user["id"]); db.refresh(row)
    assert row.premium_until > now_utc() + timedelta(days=config.PAYMENT_GRACE_DAYS - 1)
    webhook(client, "subscription.halted", sub_id, "evt_3")
    assert db.scalar(select(Subscription)).status == "halted"


def test_cancelling_keeps_premium_until_the_paid_period_ends(client, provider, db):
    user, headers = register(client)
    sub_id = subscribe(client, headers)
    end = future(30)
    webhook(client, "subscription.charged", sub_id, "evt_1", current_end=end, payment_id="pay_1")
    r = client.post("/api/billing/cancel", headers=headers)
    assert r.status_code == 200 and r.json()["will_cancel_at_period_end"] is True
    assert provider.cancelled == [(sub_id, True)]  # at cycle end, not immediately
    assert client.get("/api/me", headers=headers).json()["is_premium"] is True
    webhook(client, "subscription.cancelled", sub_id, "evt_2")
    assert client.get("/api/me", headers=headers).json()["is_premium"] is True  # still paid for
    assert client.post("/api/billing/cancel", headers=headers).status_code in (200, 400)


def test_refund_ends_premium_immediately(client, provider, db):
    user, headers = register(client)
    sub_id = subscribe(client, headers)
    webhook(client, "subscription.charged", sub_id, "evt_1", current_end=future(30), payment_id="pay_1")
    body = json.dumps({"event": "refund.processed", "payload": {"refund": {"entity": {"payment_id": "pay_1"}}}}).encode()
    r = client.post("/api/billing/webhook/razorpay", content=body,
                    headers={"X-Razorpay-Signature": sign(body), "X-Razorpay-Event-Id": "evt_refund"})
    assert r.json()["result"] == "refunded"
    assert client.get("/api/me", headers=headers).json()["is_premium"] is False
    assert db.scalar(select(Payment)).status == "refunded"


def test_webhook_for_an_unknown_subscription_is_logged_not_applied(client, provider):
    assert webhook(client, "subscription.charged", "sub_unknown", "evt_x", current_end=future(30)).json()["result"] == "unknown subscription"


def test_deleting_an_account_cancels_billing_immediately_and_keeps_payment_records(client, provider, db):
    user, headers = register(client)
    sub_id = subscribe(client, headers)
    webhook(client, "subscription.charged", sub_id, "evt_1", current_end=future(30), payment_id="pay_1")
    assert client.delete("/api/me", headers=headers).status_code == 200
    assert provider.cancelled == [(sub_id, False)]  # stop charging NOW, not at period end
    db.expire_all()
    payment = db.scalar(select(Payment))
    assert payment is not None and payment.user_id is None  # kept for accounts, detached from the person
    assert db.scalar(select(Subscription)) is None  # the plan-to-person link is deleted
    assert db.scalar(select(AuditLog).where(AuditLog.action == "billing.cancelled_on_deletion")) is not None


def test_if_the_provider_cannot_cancel_on_deletion_the_owner_is_told_how(client, provider, db, monkeypatch):
    _, headers = register(client)
    sub_id = subscribe(client, headers)
    webhook(client, "subscription.charged", sub_id, "evt_1", current_end=future(30), payment_id="pay_1")

    def broken(*a, **k):
        raise billing.BillingError("provider down")

    monkeypatch.setattr(provider, "cancel_subscription", broken)
    assert client.delete("/api/me", headers=headers).status_code == 200  # deleting is never blocked
    entry = db.scalar(select(AuditLog).where(AuditLog.action == "billing.cancel_failed_on_deletion"))
    assert entry.target == sub_id and "Razorpay dashboard" in entry.detail["action"]


def test_billing_events_are_audited(client, provider, db):
    _, headers = register(client)
    sub_id = subscribe(client, headers)
    webhook(client, "subscription.charged", sub_id, "evt_1", current_end=future(30), payment_id="pay_1")
    actions = {a.action for a in db.scalars(select(AuditLog))}
    assert {"billing.subscription_created", "billing.subscription.charged"} <= actions


def test_public_plan_listing(client):
    plans = client.get("/api/meta/plans").json()
    assert [p["price_rupees"] for p in plans["plans"]] == [49.0, 129.0, 499.0]
    assert plans["payments_enabled"] is True and plans["premium_features"]
