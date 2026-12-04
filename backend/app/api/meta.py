"""Taxonomy, health and operator endpoints."""
from __future__ import annotations

import hmac
import os

from fastapi import APIRouter, Header, HTTPException, Query

from ..collectors import REGISTRY
from ..core.db import get_connection
from ..services.push import sender as push_sender
from ..services.scheduler import scheduler
from ..processing.taxonomy import CATEGORIES, DOMAINS

router = APIRouter(prefix="/api", tags=["meta"])

ADMIN_TOKEN = os.environ.get("STUDENTPULSE_ADMIN_TOKEN", "")


def _require_admin(token: str | None) -> None:
    """Operator endpoints are off unless an admin token is configured."""
    if not ADMIN_TOKEN:
        raise HTTPException(
            status_code=404,
            detail="Admin endpoints are disabled. Set STUDENTPULSE_ADMIN_TOKEN to enable them.",
        )
    if not token or not hmac.compare_digest(token, ADMIN_TOKEN):
        raise HTTPException(status_code=403, detail="Forbidden.")


@router.get("/meta/taxonomy")
def taxonomy() -> dict:
    """What the app shows on the interests screen."""
    return {
        "domains": [{"key": k, "label": v} for k, v in DOMAINS.items()],
        "categories": [{"key": k, "label": v} for k, v in CATEGORIES.items()],
    }


@router.get("/status")
def status() -> dict:
    conn = get_connection()
    totals = conn.execute(
        "SELECT COUNT(*) AS events, COUNT(DISTINCT source) AS sources FROM events"
    ).fetchone()
    users = conn.execute("SELECT COUNT(*) AS n FROM users").fetchone()["n"]
    by_category = {
        row["category"]: row["n"]
        for row in conn.execute(
            "SELECT category, COUNT(*) AS n FROM events GROUP BY category ORDER BY n DESC"
        ).fetchall()
    }
    recent = conn.execute(
        """SELECT source, started_at, found, inserted, error
           FROM collector_runs ORDER BY id DESC LIMIT 12"""
    ).fetchall()
    return {
        "ok": True,
        "events": totals["events"],
        "sources_with_data": totals["sources"],
        "registered_sources": len(REGISTRY),
        "users": users,
        "events_by_category": by_category,
        "collector": scheduler.status(),
        "push": push_sender.status(),
        "recent_runs": [dict(r) for r in recent],
    }


@router.get("/meta/sources")
def sources() -> dict:
    return {
        "sources": [
            {
                "name": c.name,
                "label": c.label,
                "interval_seconds": c.interval_seconds,
                "enabled": c.enabled,
            }
            for c in REGISTRY
        ]
    }


@router.post("/admin/collect")
async def trigger_collect(
    source: str | None = Query(default=None),
    x_admin_token: str | None = Header(default=None),
) -> dict:
    """Run one source, or every due source, right now."""
    _require_admin(x_admin_token)
    if source and not any(c.name == source for c in REGISTRY):
        raise HTTPException(status_code=404, detail=f"No source named {source!r}.")
    results = await scheduler.run_once(only=source)
    return {
        "ran": len(results),
        "results": {k: {"found": v[0], "inserted": v[1]} for k, v in results.items()},
    }
