"""Personalised feed, browsing, search and bookmarks."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query

from ..processing.classifier import is_match, relevance_score
from ..core.config import FEED_MAX_AGE_DAYS
from ..core.db import get_connection, now_iso, row_to_dict, rows_to_dicts, transaction
from .deps import current_user, event_out, optional_user
from .schemas import EventOut, FeedResponse, MessageResponse

router = APIRouter(prefix="/api", tags=["feed"])

# Scoring happens in Python, so we pull a bounded candidate window first.
# Large enough that ranking is meaningful, small enough to stay fast on a
# 1 vCPU server.
CANDIDATE_LIMIT = 600

_BASE_SELECT = """
SELECT e.*, (b.user_id IS NOT NULL) AS is_bookmarked
FROM events e
LEFT JOIN bookmarks b ON b.event_id = e.id AND b.user_id = ?
WHERE e.active = 1
  AND datetime(COALESCE(e.published_at, e.first_seen_at)) >= datetime('now', ?)
"""


def _age_clause() -> str:
    return f"-{FEED_MAX_AGE_DAYS} days"


def _paginate(items: list, page: int, page_size: int) -> tuple[list, int, bool]:
    total = len(items)
    start = (page - 1) * page_size
    window = items[start : start + page_size]
    return window, total, start + page_size < total


@router.get("/feed", response_model=FeedResponse)
def personalised_feed(
    category: str | None = Query(default=None),
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=50),
    user: dict = Depends(current_user),
) -> FeedResponse:
    """Rank recent events for this student.

    A student who has chosen no domains yet still gets a feed: it simply falls
    back to recency, so the app is never empty on first launch.
    """
    conn = get_connection()
    sql = _BASE_SELECT
    params: list = [user["id"], _age_clause()]

    if category:
        sql += " AND e.category = ?"
        params.append(category)

    sql += " ORDER BY COALESCE(e.published_at, e.first_seen_at) DESC LIMIT ?"
    params.append(CANDIDATE_LIMIT)

    rows = rows_to_dicts(conn.execute(sql, params).fetchall())

    user_domains = user.get("domains") or []
    user_categories = user.get("categories") or []

    scored = []
    matching = []
    for row in rows:
        event_domains = row.get("domains") or []
        score = relevance_score(
            event_domains,
            row["category"],
            user_domains,
            user_categories,
            row.get("published_at") or row.get("first_seen_at"),
        )
        scored.append((score, row))
        if is_match(event_domains, row["category"], user_domains, user_categories):
            matching.append((score, row))

    if (user_domains or user_categories) and matching:
        # Fall back to everything only when nothing fits, so a new student
        # with very narrow interests still sees a feed instead of a blank page.
        scored = matching

    # Two stable passes: newest first, then highest score first. Python's sort
    # is stable, so items of equal score keep the newest-first order.
    scored.sort(
        key=lambda pair: pair[1].get("published_at") or pair[1]["first_seen_at"],
        reverse=True,
    )
    scored.sort(key=lambda pair: pair[0], reverse=True)

    window, total, has_more = _paginate(scored, page, page_size)
    return FeedResponse(
        items=[
            event_out(row, bookmarked=bool(row.get("is_bookmarked")), score=score)
            for score, row in window
        ],
        page=page,
        page_size=page_size,
        total=total,
        has_more=has_more,
    )


@router.get("/events", response_model=FeedResponse)
def browse_events(
    q: str | None = Query(default=None, max_length=120),
    category: str | None = None,
    domain: str | None = None,
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=50),
    user: dict | None = Depends(optional_user),
) -> FeedResponse:
    """Browse or search everything, personalisation aside."""
    conn = get_connection()
    user_id = user["id"] if user else -1

    sql = _BASE_SELECT
    params: list = [user_id, _age_clause()]

    if category:
        sql += " AND e.category = ?"
        params.append(category)
    if domain:
        sql += " AND EXISTS (SELECT 1 FROM json_each(e.domains) WHERE value = ?)"
        params.append(domain)
    if q:
        sql += " AND (e.title LIKE ? OR e.summary LIKE ? OR e.organizer LIKE ?)"
        like = f"%{q.strip()}%"
        params.extend([like, like, like])

    count_sql = f"SELECT COUNT(*) AS n FROM ({sql})"
    total = conn.execute(count_sql, params).fetchone()["n"]

    sql += " ORDER BY COALESCE(e.published_at, e.first_seen_at) DESC LIMIT ? OFFSET ?"
    params.extend([page_size, (page - 1) * page_size])
    rows = rows_to_dicts(conn.execute(sql, params).fetchall())

    return FeedResponse(
        items=[event_out(r, bookmarked=bool(r.get("is_bookmarked"))) for r in rows],
        page=page,
        page_size=page_size,
        total=total,
        has_more=(page - 1) * page_size + len(rows) < total,
    )


@router.get("/events/{event_id}", response_model=EventOut)
def read_event(
    event_id: int, user: dict | None = Depends(optional_user)
) -> EventOut:
    conn = get_connection()
    row = row_to_dict(
        conn.execute(
            """SELECT e.*, (b.user_id IS NOT NULL) AS is_bookmarked
               FROM events e
               LEFT JOIN bookmarks b ON b.event_id = e.id AND b.user_id = ?
               WHERE e.id = ?""",
            (user["id"] if user else -1, event_id),
        ).fetchone()
    )
    if row is None:
        raise HTTPException(status_code=404, detail="Event not found.")
    return event_out(row, bookmarked=bool(row.get("is_bookmarked")))


@router.post("/events/{event_id}/bookmark", response_model=MessageResponse)
def add_bookmark(event_id: int, user: dict = Depends(current_user)) -> MessageResponse:
    conn = get_connection()
    if conn.execute("SELECT 1 FROM events WHERE id = ?", (event_id,)).fetchone() is None:
        raise HTTPException(status_code=404, detail="Event not found.")
    with transaction() as write:
        write.execute(
            """INSERT OR IGNORE INTO bookmarks (user_id, event_id, created_at)
               VALUES (?, ?, ?)""",
            (user["id"], event_id, now_iso()),
        )
    return MessageResponse(message="Saved.")


@router.delete("/events/{event_id}/bookmark", response_model=MessageResponse)
def remove_bookmark(
    event_id: int, user: dict = Depends(current_user)
) -> MessageResponse:
    with transaction() as conn:
        conn.execute(
            "DELETE FROM bookmarks WHERE user_id = ? AND event_id = ?",
            (user["id"], event_id),
        )
    return MessageResponse(message="Removed.")


@router.get("/bookmarks", response_model=FeedResponse)
def list_bookmarks(
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=50),
    user: dict = Depends(current_user),
) -> FeedResponse:
    conn = get_connection()
    total = conn.execute(
        "SELECT COUNT(*) AS n FROM bookmarks WHERE user_id = ?", (user["id"],)
    ).fetchone()["n"]
    rows = rows_to_dicts(
        conn.execute(
            """SELECT e.*, 1 AS is_bookmarked
               FROM bookmarks b JOIN events e ON e.id = b.event_id
               WHERE b.user_id = ?
               ORDER BY b.created_at DESC
               LIMIT ? OFFSET ?""",
            (user["id"], page_size, (page - 1) * page_size),
        ).fetchall()
    )
    return FeedResponse(
        items=[event_out(r, bookmarked=True) for r in rows],
        page=page,
        page_size=page_size,
        total=total,
        has_more=(page - 1) * page_size + len(rows) < total,
    )


@router.post("/events/{event_id}/seen", response_model=MessageResponse)
def mark_seen(event_id: int, user: dict = Depends(current_user)) -> MessageResponse:
    with transaction() as conn:
        conn.execute(
            "INSERT OR IGNORE INTO seen (user_id, event_id, seen_at) VALUES (?, ?, ?)",
            (user["id"], event_id, now_iso()),
        )
    return MessageResponse(message="Marked as read.")
