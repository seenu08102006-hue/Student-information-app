"""Student-facing subscription endpoints, plus the provider's webhook."""
from __future__ import annotations

import json

from fastapi import APIRouter, Depends, Header, HTTPException, Request
from pydantic import BaseModel
from sqlalchemy.orm import Session

from ..core import config
from ..core.db import get_db
from ..core.models import User
from ..services import billing
from .deps import current_user, iso

router = APIRouter(prefix="/api/billing", tags=["billing"])


class StartRequest(BaseModel):
    plan: str


class ConfirmRequest(BaseModel):
    razorpay_payment_id: str
    razorpay_subscription_id: str
    razorpay_signature: str


def _wrap(call):
    """Turn billing failures into clean HTTP errors."""
    try:
        return call()
    except billing.PaymentsNotConfigured:
        raise HTTPException(
            status_code=503,
            detail="Payments are not switched on for this server yet.",
        )
    except billing.BillingError as exc:
        raise HTTPException(status_code=400, detail=str(exc))


@router.get("/status")
def my_subscription(user: User = Depends(current_user), db: Session = Depends(get_db)) -> dict:
    sub = billing.live_subscription(db, user)
    return {
        "payments_enabled": config.PAYMENTS_ENABLED,
        "is_premium": user.is_premium(),
        "premium_until": iso(user.premium_until),
        "subscription": None
        if sub is None
        else {
            "plan": sub.plan_code,
            "status": sub.status,
            "renews_or_ends": iso(sub.current_period_end),
            "will_cancel_at_period_end": sub.cancel_at_period_end,
        },
    }


@router.post("/subscribe")
def subscribe(
    payload: StartRequest, user: User = Depends(current_user), db: Session = Depends(get_db)
) -> dict:
    return _wrap(lambda: billing.start_subscription(db, user, payload.plan))


@router.post("/confirm")
def confirm(
    payload: ConfirmRequest, user: User = Depends(current_user), db: Session = Depends(get_db)
) -> dict:
    """The app reports a finished checkout. Premium turns on only if the
    provider's signature is valid; the app's own claim proves nothing."""
    sub = _wrap(
        lambda: billing.confirm_checkout(
            db, user, payload.razorpay_payment_id,
            payload.razorpay_subscription_id, payload.razorpay_signature,
        )
    )
    return {"is_premium": user.is_premium(), "premium_until": iso(user.premium_until),
            "status": sub.status}


@router.post("/cancel")
def cancel(user: User = Depends(current_user), db: Session = Depends(get_db)) -> dict:
    """Stop renewing. Premium continues until the period already paid for ends."""
    sub = _wrap(lambda: billing.cancel(db, user))
    return {"status": sub.status, "premium_until": iso(user.premium_until),
            "will_cancel_at_period_end": True}


@router.post("/webhook/razorpay", include_in_schema=False)
async def razorpay_webhook(
    request: Request,
    x_razorpay_signature: str | None = Header(default=None),
    x_razorpay_event_id: str | None = Header(default=None),
    db: Session = Depends(get_db),
) -> dict:
    """Razorpay calls this. The raw body is signature-checked before anything
    is read from it, and each event id is applied only once."""
    body = await request.body()
    if not billing.verify_webhook_signature(body, x_razorpay_signature or ""):
        raise HTTPException(status_code=400, detail="Bad signature.")
    try:
        event = json.loads(body)
    except json.JSONDecodeError:
        raise HTTPException(status_code=400, detail="Bad payload.")
    result = billing.handle_webhook(db, x_razorpay_event_id or "", event)
    return {"ok": True, "result": result}
