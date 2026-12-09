"""What is new for this student since their phone last asked.

The app's background check calls this every ~15 minutes. Progress is tracked
with the event id, not a timestamp: ids only ever increase, so nothing slips
through between two checks and nothing is announced twice.

Premium students also get deadline reminders here, so reminders reach phones
that have no Firebase push.
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from ..core.db import get_db, now_utc
from ..core.models import Bookmark, Event, User
from ..processing.classifier import is_match, relevance_score
from ..services.push import due_reminders, reminder_message
from .deps import current_user, event_out
from .schemas import EventOut

router = APIRouter(prefix="/api/notifications", tags=["notifications"])

# A phone that was off for a week should get a summary, not a flood.
SCAN_LIMIT = 500


class Reminder(BaseModel):
    title: str
    body: str
    payload: str
    """`event:<id>` or `saved`, same format the app opens notifications with."""


class NewItemsResponse(BaseModel):
    cursor: int
    """Pass back as after_id next time."""
    count: int
    """How many new items match, which can be more than len(items)."""
    items: list[EventOut]
    reminder: Reminder | None = None


@router.get("/new", response_model=NewItemsResponse)
def new_for_me(
    after_id: int | None = Query(default=None, ge=0),
    limit: int = Query(default=5, ge=1, le=20),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
) -> NewItemsResponse:
    latest = db.scalar(select(func.coalesce(func.max(Event.id), 0))) or 0

    # First check on a new install: start from now. Announcing the whole
    # existing database as "new" would bury the student on day one.
    if after_id is None:
        return NewItemsResponse(cursor=latest, count=0, items=[])

    rows = db.scalars(
        select(Event)
        .where(Event.active.is_(True), Event.id > after_id, Event.id <= latest)
        .order_by(Event.id.desc())
        .limit(SCAN_LIMIT)
    ).all()

    user_domains = list(user.domains or [])
    user_categories = list(user.categories or [])
    matches: list[tuple[float, Event]] = []
    for event in rows:
        if is_match(event.domains, event.category, user_domains, user_categories):
            score = relevance_score(
                event.domains, event.category, user_domains, user_categories,
                event.sort_time.isoformat(),
            )
            matches.append((score, event))
    matches.sort(key=lambda pair: pair[0], reverse=True)

    reminder = None
    due = due_reminders(db, user)  # empty unless premium
    if due:
        title, body, data = reminder_message(due)
        reminder = Reminder(
            title=title, body=body,
            payload=f"event:{data['event_id']}" if "event_id" in data else "saved",
        )
        # Once handed to the phone it is delivered: don't repeat it.
        for bookmark in due:
            bookmark.reminded_at = now_utc()
        db.commit()

    return NewItemsResponse(
        cursor=latest,
        count=len(matches),
        items=[event_out(e, score=s) for s, e in matches[:limit]],
        reminder=reminder,
    )
