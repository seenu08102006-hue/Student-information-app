"""Subscriptions through Razorpay.

Rules this file enforces:
- The server decides who is premium. The app's "payment successful" screen
  proves nothing; only a valid provider signature counts.
- Every webhook is signature-checked and recorded by event id, so a webhook
  delivered twice is applied once.
- Cancelling keeps premium until the end of the period already paid for. A
  failed renewal gets a grace period while the provider retries. A refund
  ends premium immediately.
- With no keys configured, nothing pretends to work: purchase calls raise
  PaymentsNotConfigured and the API answers 503.

Distribution note: an APK shared directly may use Razorpay. An app published
on Google Play must use Google Play Billing for digital subscriptions.
"""
from __future__ import annotations

import hashlib
import hmac
import logging
from datetime import datetime, timedelta, timezone

import httpx
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..core import config
from ..core.audit import audit
from ..core.db import now_utc
from ..core.models import Payment, Plan, Subscription, User, WebhookEvent

log = logging.getLogger("studentpulse.billing")

_API = "https://api.razorpay.com/v1"
# Subscriptions that are still able to bill or are billing.
LIVE_STATUSES = {"created", "authenticated", "active", "pending"}


class PaymentsNotConfigured(Exception):
    pass


class BillingError(Exception):
    pass


# --- signatures ------------------------------------------------------------------

def _hmac_hex(secret: str, message: bytes) -> str:
    return hmac.new(secret.encode(), message, hashlib.sha256).hexdigest()


def verify_checkout_signature(payment_id: str, subscription_id: str, signature: str,
                              secret: str | None = None) -> bool:
    """Razorpay subscription checkout: HMAC-SHA256(payment_id|subscription_id)."""
    secret = secret if secret is not None else config.RAZORPAY_KEY_SECRET
    if not (secret and payment_id and subscription_id and signature):
        return False
    expected = _hmac_hex(secret, f"{payment_id}|{subscription_id}".encode())
    return hmac.compare_digest(expected, signature)


def verify_webhook_signature(body: bytes, signature: str, secret: str | None = None) -> bool:
    """Razorpay webhook: HMAC-SHA256 of the raw request body."""
    secret = secret if secret is not None else config.RAZORPAY_WEBHOOK_SECRET
    if not (secret and signature):
        return False
    return hmac.compare_digest(_hmac_hex(secret, body), signature)


# --- provider API ------------------------------------------------------------------

class RazorpayClient:
    def __init__(self, key_id: str | None = None, key_secret: str | None = None) -> None:
        self.key_id = key_id if key_id is not None else config.RAZORPAY_KEY_ID
        self.key_secret = key_secret if key_secret is not None else config.RAZORPAY_KEY_SECRET

    def _post(self, path: str, payload: dict) -> dict:
        if not (self.key_id and self.key_secret):
            raise PaymentsNotConfigured()
        try:
            response = httpx.post(f"{_API}{path}", json=payload,
                                  auth=(self.key_id, self.key_secret), timeout=20)
        except httpx.HTTPError as exc:
            raise BillingError(f"Could not reach the payment provider: {exc}") from exc
        if response.status_code >= 400:
            try:
                message = response.json()["error"]["description"]
            except Exception:  # noqa: BLE001
                message = response.text[:200]
            raise BillingError(f"Payment provider refused: {message}")
        return response.json()

    def create_subscription(self, plan_id: str, total_count: int, notes: dict) -> dict:
        return self._post("/subscriptions", {
            "plan_id": plan_id,
            "total_count": total_count,
            "quantity": 1,
            "customer_notify": 1,
            "notes": notes,
        })

    def cancel_subscription(self, subscription_id: str, at_cycle_end: bool = True) -> dict:
        return self._post(f"/subscriptions/{subscription_id}/cancel",
                          {"cancel_at_cycle_end": 1 if at_cycle_end else 0})


client = RazorpayClient()


# --- helpers -------------------------------------------------------------------------

def _from_unix(seconds) -> datetime | None:
    try:
        return datetime.fromtimestamp(int(seconds), tz=timezone.utc) if seconds else None
    except (TypeError, ValueError, OverflowError, OSError):
        return None


def _extend_premium(user: User, until: datetime | None) -> None:
    """Premium only ever moves later here; revoking is explicit (refunds)."""
    if until and (user.premium_until is None or until > user.premium_until):
        user.premium_until = until


def live_subscription(db: Session, user: User) -> Subscription | None:
    return db.scalar(
        select(Subscription)
        .where(Subscription.user_id == user.id, Subscription.status.in_(LIVE_STATUSES))
        .order_by(Subscription.created_at.desc())
    )


# --- student actions ------------------------------------------------------------------

def start_subscription(db: Session, user: User, plan_code: str) -> dict:
    if not config.PAYMENTS_ENABLED:
        raise PaymentsNotConfigured()
    plan = db.get(Plan, plan_code)
    if plan is None or not plan.active:
        raise BillingError("That plan is not available.")
    if not plan.provider_plan_id:
        raise BillingError("That plan is not set up with the payment provider yet.")
    existing = live_subscription(db, user)
    if existing and existing.status in {"active", "authenticated", "pending"}:
        raise BillingError("You already have a running subscription.")

    # Ten years of renewals; the student can cancel any time.
    total_count = max(1, 120 // plan.period_months)
    created = client.create_subscription(
        plan.provider_plan_id, total_count, {"user_id": str(user.id), "plan": plan.code}
    )
    sub = Subscription(
        user_id=user.id,
        plan_code=plan.code,
        provider="razorpay",
        provider_subscription_id=created["id"],
        status=created.get("status", "created"),
    )
    db.add(sub)
    audit(db, "billing.subscription_created", actor_id=user.id,
          target=created["id"], detail={"plan": plan.code}, commit=False)
    db.commit()
    return {
        "subscription_id": created["id"],
        # Razorpay's hosted payment page: works from any browser, no SDK.
        "checkout_url": created.get("short_url", ""),
        "key_id": config.RAZORPAY_KEY_ID,
    }


def confirm_checkout(db: Session, user: User, payment_id: str,
                     subscription_id: str, signature: str) -> Subscription:
    """The app reports a finished checkout. Trust only the signature."""
    if not verify_checkout_signature(payment_id, subscription_id, signature):
        audit(db, "billing.bad_checkout_signature", actor_id=user.id, target=subscription_id)
        raise BillingError("Payment could not be verified.")
    sub = db.scalar(select(Subscription).where(
        Subscription.provider_subscription_id == subscription_id,
        Subscription.user_id == user.id,
    ))
    if sub is None:
        raise BillingError("Unknown subscription.")
    now = now_utc()
    sub.status = "active"
    # Provisional end of period; the webhook replaces it with the exact one.
    provisional = now + timedelta(days=31 * sub.plan.period_months)
    sub.current_period_end = sub.current_period_end or provisional
    _extend_premium(user, sub.current_period_end)
    _record_payment(db, user.id, sub.id, payment_id, sub.plan.price_paise, "captured")
    audit(db, "billing.checkout_confirmed", actor_id=user.id, target=subscription_id,
          detail={"payment": payment_id}, commit=False)
    db.commit()
    return sub


def cancel(db: Session, user: User) -> Subscription:
    sub = live_subscription(db, user)
    if sub is None:
        raise BillingError("You have no running subscription.")
    if config.PAYMENTS_ENABLED:
        client.cancel_subscription(sub.provider_subscription_id, at_cycle_end=True)
    sub.cancel_at_period_end = True
    audit(db, "billing.cancel_requested", actor_id=user.id,
          target=sub.provider_subscription_id, commit=False)
    db.commit()
    return sub


def cancel_all_for_deletion(db: Session, user: User) -> None:
    """Account deletion: stop all future charges at once (not at period end).

    The subscription rows themselves are deleted with the account (they tie
    a payment plan to a person), so nothing is marked on them here: updating a
    row that the database is about to cascade-delete makes the ORM fail. If
    the provider cannot be reached, the provider subscription id is written to
    the audit log so the owner can cancel it by hand and nobody is billed
    after deleting their account.
    """
    subs = db.scalars(select(Subscription).where(
        Subscription.user_id == user.id, Subscription.status.in_(LIVE_STATUSES)
    )).all()
    for sub in subs:
        if not config.PAYMENTS_ENABLED:
            audit(db, "billing.cancel_needed_on_deletion", actor_id=user.id,
                  target=sub.provider_subscription_id,
                  detail={"reason": "payments not configured on this server"}, commit=False)
            continue
        try:
            client.cancel_subscription(sub.provider_subscription_id, at_cycle_end=False)
            audit(db, "billing.cancelled_on_deletion", actor_id=user.id,
                  target=sub.provider_subscription_id, commit=False)
        except (BillingError, PaymentsNotConfigured):
            log.exception("could not cancel %s at the provider", sub.provider_subscription_id)
            audit(db, "billing.cancel_failed_on_deletion", actor_id=user.id,
                  target=sub.provider_subscription_id,
                  detail={"action": "cancel this subscription in the Razorpay dashboard"}, commit=False)


def _record_payment(db: Session, user_id: int | None, subscription_id: int | None,
                    provider_payment_id: str, amount: int, status: str) -> None:
    existing = db.scalar(select(Payment).where(Payment.provider_payment_id == provider_payment_id))
    if existing:
        existing.status = status
        return
    db.add(Payment(user_id=user_id, subscription_id=subscription_id,
                   provider_payment_id=provider_payment_id, amount_paise=amount, status=status))


# --- webhooks ------------------------------------------------------------------------

def handle_webhook(db: Session, event_id: str, event: dict) -> str:
    """Apply one verified provider event. Returns what happened, for logs."""
    event_type = str(event.get("event", ""))
    if not event_id:
        event_id = f"{event_type}:{event.get('created_at', '')}:{hashlib.sha256(repr(event).encode()).hexdigest()[:16]}"

    # Idempotency: the unique (provider, event_id) row is the lock.
    db.add(WebhookEvent(provider="razorpay", event_id=event_id[:128], event_type=event_type[:64]))
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        return "duplicate ignored"

    payload = event.get("payload", {}) or {}
    now = now_utc()

    if event_type == "refund.processed":
        refund = (payload.get("refund") or {}).get("entity") or {}
        payment = db.scalar(select(Payment).where(
            Payment.provider_payment_id == refund.get("payment_id", "")))
        if payment is None:
            db.commit()
            return "refund for unknown payment"
        payment.status = "refunded"
        if payment.user_id:
            user = db.get(User, payment.user_id)
            if user:
                user.premium_until = now  # refund ends premium immediately
        audit(db, "billing.refunded", actor_id=payment.user_id,
              target=payment.provider_payment_id, commit=False)
        db.commit()
        return "refunded"

    entity = (payload.get("subscription") or {}).get("entity") or {}
    sub = db.scalar(select(Subscription).where(
        Subscription.provider_subscription_id == entity.get("id", "")))
    if sub is None:
        db.commit()
        log.warning("webhook %s for unknown subscription %s", event_type, entity.get("id"))
        return "unknown subscription"
    user = db.get(User, sub.user_id)

    period_end = _from_unix(entity.get("current_end"))
    if period_end:
        sub.current_period_end = period_end

    outcome = "ignored"
    if event_type in {"subscription.activated", "subscription.charged",
                      "subscription.authenticated", "subscription.resumed"}:
        sub.status = "active"
        if user:
            _extend_premium(user, sub.current_period_end)
        payment = (payload.get("payment") or {}).get("entity") or {}
        if payment.get("id"):
            _record_payment(db, sub.user_id, sub.id, payment["id"],
                            int(payment.get("amount", 0) or 0), "captured")
        outcome = "premium extended"
    elif event_type == "subscription.pending":
        sub.status = "pending"
        if user:
            _extend_premium(user, now + timedelta(days=config.PAYMENT_GRACE_DAYS))
        outcome = "grace period"
    elif event_type == "subscription.halted":
        sub.status = "halted"
        outcome = "halted; premium ends at period end"
    elif event_type == "subscription.cancelled":
        sub.status = "cancelled"
        outcome = "cancelled; premium ends at period end"
    elif event_type == "subscription.completed":
        sub.status = "completed"
        outcome = "completed"

    audit(db, f"billing.{event_type}", actor_id=sub.user_id,
          target=sub.provider_subscription_id, detail={"outcome": outcome}, commit=False)
    db.commit()
    return outcome
