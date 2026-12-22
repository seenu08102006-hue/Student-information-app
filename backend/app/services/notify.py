"""Supabase-mode notifications: plan into the outbox, push what is due.

Planning (public.sp_plan_new) decides who hears about what. The app's
background check collects due rows itself, so nothing here is required for
notifications to work. When Firebase credentials are configured
(STUDENTPULSE_FCM_CREDENTIALS), dispatch_outbox() pushes due rows first.
"""
from __future__ import annotations

import logging

from sqlalchemy import text

from ..core.db import engine

log = logging.getLogger("studentpulse.notify")

_TITLES = {
    "new": "New match: {category}",
    "deadline_extended": "Deadline extended",
    "cancelled": "Cancelled",
    "postponed": "Postponed",
    "reopened": "Registration reopened",
    "category_available": "Now available: {category}",
}


def _available(function: str) -> bool:
    if engine.dialect.name != "postgresql":
        return False
    with engine.connect() as conn:
        return bool(conn.scalar(text("select to_regprocedure(:f) is not null"), {"f": function}))


def plan_new(event_ids: list[int]) -> int:
    """Queue notifications for new items. Never raises."""
    if not event_ids:
        return 0
    try:
        if not _available("public.sp_plan_new(integer[])"):
            return 0
        with engine.begin() as conn:
            return int(conn.scalar(text("select public.sp_plan_new(:ids)"), {"ids": list(event_ids)}) or 0)
    except Exception:  # noqa: BLE001 - a planning problem must not fail ingestion
        log.exception("could not plan notifications")
        return 0


def plan_watches(event_ids: list[int]) -> int:
    """Tell students who follow an empty category that items arrived. Runs on
    a source's first fill too (unlike plan_new). Never raises."""
    if not event_ids:
        return 0
    try:
        if not _available("public.sp_plan_category_watches(integer[])"):
            return 0
        with engine.begin() as conn:
            return int(
                conn.scalar(text("select public.sp_plan_category_watches(:ids)"), {"ids": list(event_ids)}) or 0
            )
    except Exception:  # noqa: BLE001 - a planning problem must not fail ingestion
        log.exception("could not plan category notifications")
        return 0


def dispatch_outbox(limit: int = 100) -> dict[str, int]:
    """Push due outbox rows to registered devices, if Firebase is configured."""
    from .push import sender

    stats = {"sent": 0, "gone": 0, "failed": 0}
    if not sender.enabled or not _available("public.sp_outbox_claim(integer)"):
        return stats
    with engine.begin() as conn:
        rows = conn.execute(text("select * from public.sp_outbox_claim(:n)"), {"n": limit}).all()
    sent: list[int] = []
    dead: list[str] = []
    for row in rows:
        row_id, _user, event_id, kind, title, tokens = row[:6]
        category = row[6] if len(row) > 6 and row[6] else "opportunity"
        heading = _TITLES.get(kind, "StudentSphere").format(category=category)
        delivered = False
        for token in tokens or []:
            outcome = sender.send(token, heading, title[:180], {"payload": f"event:{event_id}"})
            stats[outcome] = stats.get(outcome, 0) + 1
            if outcome == "sent":
                delivered = True
            elif outcome == "gone":
                dead.append(token)
        if delivered:
            sent.append(row_id)
    with engine.begin() as conn:
        conn.execute(
            text("select public.sp_outbox_done(cast(:sent as bigint[]), cast(:dead as text[]))"),
            {"sent": sent, "dead": dead},
        )
    return stats
