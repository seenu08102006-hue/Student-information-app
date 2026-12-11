"""Public information: taxonomy, plans and a minimal status page.

Anything operational (user counts, collector errors, payment state) is NOT
here: it lives behind the owner login in api/admin.py.
"""
from __future__ import annotations

from fastapi import APIRouter, Depends
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from ..collectors import REGISTRY
from ..core import config
from ..core.db import get_db
from ..core.models import Event, Plan
from ..processing.taxonomy import CATEGORIES, DOMAINS
from ..services.push import sender as push_sender
from ..services.scheduler import scheduler

router = APIRouter(prefix="/api", tags=["meta"])


@router.get("/meta/taxonomy")
def taxonomy() -> dict:
    """What the app shows on the interests screen."""
    return {
        "domains": [{"key": k, "label": v} for k, v in DOMAINS.items()],
        "categories": [{"key": k, "label": v} for k, v in CATEGORIES.items()],
        "free_domain_limit": config.FREE_DOMAIN_LIMIT,
    }


@router.get("/meta/plans")
def plans(db: Session = Depends(get_db)) -> dict:
    rows = db.scalars(select(Plan).where(Plan.active.is_(True)).order_by(Plan.price_paise)).all()
    return {
        "payments_enabled": config.PAYMENTS_ENABLED,
        "plans": [
            {
                "code": p.code,
                "name": p.name,
                "price_rupees": p.price_paise / 100,
                "period_months": p.period_months,
            }
            for p in rows
        ],
        # Only features that exist and are enforced by the server are listed.
        "free_features": [
            "Hackathon, contest, research and news discovery",
            f"Up to {config.FREE_DOMAIN_LIMIT} study domains",
            "Notifications for new matches",
            "Event calendar, registration links and bookmarks",
        ],
        "premium_features": [
            "Follow unlimited study domains",
            "Deadline reminders for saved items",
        ],
    }


@router.get("/meta/sources")
def sources() -> dict:
    return {
        "sources": [
            {"name": c.name, "label": c.label, "interval_seconds": c.interval_seconds}
            for c in REGISTRY
            if c.enabled
        ]
    }


@router.get("/status")
def status(db: Session = Depends(get_db)) -> dict:
    """Safe to show anyone: no user numbers, errors or secrets."""
    events = db.scalar(select(func.count()).select_from(Event)) or 0
    return {
        "ok": True,
        "email_verification": config.REQUIRE_EMAIL_OTP,
        "password_reset": config.EMAIL_ENABLED,
        "events": events,
        "registered_sources": len(REGISTRY),
        "collector": {"running": scheduler.status()["running"]},
        "push": {"enabled": push_sender.enabled},
        "payments": {"enabled": config.PAYMENTS_ENABLED},
    }
