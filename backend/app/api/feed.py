"""Personalised feed, browsing, search, calendar and bookmarks."""
from __future__ import annotations

from datetime import datetime, timedelta

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import func, or_, select
from sqlalchemy.dialects import postgresql
from sqlalchemy.orm import Session

from ..core.config import FEED_MAX_AGE_DAYS
from ..core.db import get_db, now_utc
from ..core.models import Bookmark, Event, EventDomain, Seen, User
from ..processing.classifier import is_match, relevance_score
from .deps import current_user, event_out, optional_user
from .schemas import EventOut, FeedResponse, MessageResponse

router = APIRouter(prefix="/api", tags=["feed"])

# Scoring happens in Python, so we pull a bounded candidate window first.
# Large enough that ranking is meaningful, small enough to stay fast on a
# 1 vCPU server.
CANDIDATE_LIMIT = 600


def _recent_events():
    """Active events from the last FEED_MAX_AGE_DAYS (or still open)."""
    cutoff = now_utc() - timedelta(days=FEED_MAX_AGE_DAYS)
    return select(Event).where(
        Event.active.is_(True),
        or_(
            func.coalesce(Event.published_at, Event.first_seen_at) >= cutoff,
            Event.deadline >= now_utc(),
        ),
    )


def _bookmarked_ids(db: Session, user: User | None, event_ids: list[int]) -> set[int]:
    if user is None or not event_ids:
        return set()
    return set(
        db.scalars(
            select(Bookmark.event_id).where(
                Bookmark.user_id == user.id, Bookmark.event_id.in_(event_ids)
            )
        )
    )


def _page(items: list, page: int, page_size: int) -> tuple[list, int, bool]:
    start = (page - 1) * page_size
    return items[start : start + page_size], len(items), start + page_size < len(items)


def _sort_time(event: Event) -> datetime:
    return event.sort_time


@router.get("/feed", response_model=FeedResponse)
def personalised_feed(
    category: str | None = Query(default=None),
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=50),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
) -> FeedResponse:
    """Rank recent events for this student.

    A student who has chosen no domains yet still gets a feed: it falls back
    to recency, so the app is never empty on first launch.
    """
    query = _recent_events()
    if category:
        query = query.where(Event.category == category)
    query = query.order_by(
        func.coalesce(Event.published_at, Event.first_seen_at).desc()
    ).limit(CANDIDATE_LIMIT)
    events = db.scalars(query).all()

    user_domains = list(user.domains or [])
    user_categories = list(user.categories or [])

    scored: list[tuple[float, Event]] = []
    matching: list[tuple[float, Event]] = []
    for event in events:
        score = relevance_score(
            event.domains, event.category, user_domains, user_categories,
            event.sort_time.isoformat(),
        )
        scored.append((score, event))
        if is_match(event.domains, event.category, user_domains, user_categories):
            matching.append((score, event))

    # Fall back to everything only when nothing fits, so a student with very
    # narrow interests still sees a feed instead of a blank page.
    if (user_domains or user_categories) and matching:
        scored = matching

    # Two stable passes: newest first, then highest score first.
    scored.sort(key=lambda pair: _sort_time(pair[1]), reverse=True)
    scored.sort(key=lambda pair: pair[0], reverse=True)

    window, total, has_more = _page(scored, page, page_size)
    saved = _bookmarked_ids(db, user, [e.id for _, e in window])
    return FeedResponse(
        items=[event_out(e, bookmarked=e.id in saved, score=s) for s, e in window],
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
    user: User | None = Depends(optional_user),
    db: Session = Depends(get_db),
) -> FeedResponse:
    """Browse or search everything, personalisation aside."""
    query = _recent_events()
    if category:
        query = query.where(Event.category == category)
    if domain:
        query = query.where(
            Event.id.in_(select(EventDomain.event_id).where(EventDomain.domain == domain))
        )
    if q:
        like = f"%{q.strip()}%"
        query = query.where(
            or_(Event.title.ilike(like), Event.summary.ilike(like), Event.organizer.ilike(like))
        )

    total = db.scalar(select(func.count()).select_from(query.subquery()))
    rows = db.scalars(
        query.order_by(func.coalesce(Event.published_at, Event.first_seen_at).desc())
        .limit(page_size)
        .offset((page - 1) * page_size)
    ).all()
    saved = _bookmarked_ids(db, user, [e.id for e in rows])
    return FeedResponse(
        items=[event_out(e, bookmarked=e.id in saved) for e in rows],
        page=page,
        page_size=page_size,
        total=total or 0,
        has_more=(page - 1) * page_size + len(rows) < (total or 0),
    )


@router.get("/calendar", response_model=FeedResponse)
def calendar(
    days: int = Query(default=60, ge=1, le=365),
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=50, ge=1, le=100),
    user: User | None = Depends(optional_user),
    db: Session = Depends(get_db),
) -> FeedResponse:
    """What is closing or starting soon, soonest first.

    Only items with a real date from the source or one the text explicitly
    calls a deadline: nothing is guessed to fill the calendar.
    """
    now = now_utc()
    horizon = now + timedelta(days=days)
    soonest = func.coalesce(Event.deadline, Event.starts_at)
    query = select(Event).where(
        Event.active.is_(True), soonest >= now, soonest <= horizon
    )
    total = db.scalar(select(func.count()).select_from(query.subquery()))
    rows = db.scalars(
        query.order_by(soonest).limit(page_size).offset((page - 1) * page_size)
    ).all()
    saved = _bookmarked_ids(db, user, [e.id for e in rows])
    return FeedResponse(
        items=[event_out(e, bookmarked=e.id in saved) for e in rows],
        page=page,
        page_size=page_size,
        total=total or 0,
        has_more=(page - 1) * page_size + len(rows) < (total or 0),
    )


@router.get("/events/{event_id}", response_model=EventOut)
def read_event(
    event_id: int,
    user: User | None = Depends(optional_user),
    db: Session = Depends(get_db),
) -> EventOut:
    event = db.get(Event, event_id)
    if event is None:
        raise HTTPException(status_code=404, detail="Event not found.")
    return event_out(event, bookmarked=event_id in _bookmarked_ids(db, user, [event_id]))


@router.post("/events/{event_id}/bookmark", response_model=MessageResponse)
def add_bookmark(
    event_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)
) -> MessageResponse:
    if db.get(Event, event_id) is None:
        raise HTTPException(status_code=404, detail="Event not found.")
    if db.get(Bookmark, (user.id, event_id)) is None:
        db.add(Bookmark(user_id=user.id, event_id=event_id))
        db.commit()
    return MessageResponse(message="Saved.")


@router.delete("/events/{event_id}/bookmark", response_model=MessageResponse)
def remove_bookmark(
    event_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)
) -> MessageResponse:
    bookmark = db.get(Bookmark, (user.id, event_id))
    if bookmark:
        db.delete(bookmark)
        db.commit()
    return MessageResponse(message="Removed.")


@router.get("/bookmarks", response_model=FeedResponse)
def list_bookmarks(
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=50),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
) -> FeedResponse:
    base = select(Bookmark).where(Bookmark.user_id == user.id)
    total = db.scalar(select(func.count()).select_from(base.subquery())) or 0
    rows = db.scalars(
        base.order_by(Bookmark.created_at.desc()).limit(page_size).offset((page - 1) * page_size)
    ).all()
    return FeedResponse(
        items=[event_out(b.event, bookmarked=True) for b in rows],
        page=page,
        page_size=page_size,
        total=total,
        has_more=(page - 1) * page_size + len(rows) < total,
    )


@router.post("/events/{event_id}/seen", response_model=MessageResponse)
def mark_seen(
    event_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)
) -> MessageResponse:
    if db.get(Event, event_id) is not None and db.get(Seen, (user.id, event_id)) is None:
        db.add(Seen(user_id=user.id, event_id=event_id))
        db.commit()
    return MessageResponse(message="Marked as read.")
