"""What is new for this student since their phone last asked.

The app's background check calls this every ~15 minutes. Progress is tracked
with the event id, not a timestamp: ids only ever increase (SQLite admits one
writer at a time), so nothing slips through between two checks and nothing is
announced twice.
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel

from ..processing.classifier import is_match, relevance_score
from ..core.db import get_connection, rows_to_dicts
from .deps import current_user, event_out
from .schemas import EventOut

router = APIRouter(prefix="/api/notifications", tags=["notifications"])

# A phone that was off for a week should get a summary, not a flood.
SCAN_LIMIT = 500


class NewItemsResponse(BaseModel):
    cursor: int
    """Pass back as after_id next time."""
    count: int
    """How many new items match, which can be more than len(items)."""
    items: list[EventOut]


@router.get("/new", response_model=NewItemsResponse)
def new_for_me(
    after_id: int | None = Query(default=None, ge=0),
    limit: int = Query(default=5, ge=1, le=20),
    user: dict = Depends(current_user),
) -> NewItemsResponse:
    conn = get_connection()
    latest = conn.execute("SELECT COALESCE(MAX(id), 0) AS m FROM events").fetchone()["m"]

    # First check on a new install: start from now. Announcing the whole
    # existing database as "new" would bury the student on day one.
    if after_id is None:
        return NewItemsResponse(cursor=latest, count=0, items=[])

    rows = rows_to_dicts(
        conn.execute(
            """SELECT e.*, (b.user_id IS NOT NULL) AS is_bookmarked
               FROM events e
               LEFT JOIN bookmarks b ON b.event_id = e.id AND b.user_id = ?
               WHERE e.active = 1 AND e.id > ? AND e.id <= ?
               ORDER BY e.id DESC
               LIMIT ?""",
            (user["id"], after_id, latest, SCAN_LIMIT),
        ).fetchall()
    )

    user_domains = user.get("domains") or []
    user_categories = user.get("categories") or []
    matches = []
    for row in rows:
        domains = row.get("domains") or []
        if is_match(domains, row["category"], user_domains, user_categories):
            score = relevance_score(
                domains,
                row["category"],
                user_domains,
                user_categories,
                row.get("published_at") or row.get("first_seen_at"),
            )
            matches.append((score, row))

    matches.sort(key=lambda pair: pair[0], reverse=True)
    return NewItemsResponse(
        cursor=latest,
        count=len(matches),
        items=[
            event_out(row, bookmarked=bool(row.get("is_bookmarked")), score=score)
            for score, row in matches[:limit]
        ],
    )
