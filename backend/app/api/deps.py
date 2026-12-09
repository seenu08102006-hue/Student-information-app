"""Shared FastAPI dependencies: who is calling, and JSON shaping."""
from __future__ import annotations

import re
from datetime import datetime

from fastapi import Depends, Header, HTTPException, status
from sqlalchemy.orm import Session

from ..collectors import REGISTRY
from ..core.config import FREE_DOMAIN_LIMIT
from ..core.db import get_db
from ..core.models import Event, User
from ..core.security import decode_token
from ..processing.taxonomy import CATEGORIES, DOMAINS
from .schemas import EventOut, UserOut

CREDENTIALS_ERROR = HTTPException(
    status_code=status.HTTP_401_UNAUTHORIZED,
    detail="Not authenticated",
    headers={"WWW-Authenticate": "Bearer"},
)


def _user_from_header(authorization: str | None, db: Session) -> User | None:
    if not authorization or not authorization.lower().startswith("bearer "):
        return None
    payload = decode_token(authorization.split(" ", 1)[1].strip())
    if not payload:
        return None
    try:
        user = db.get(User, int(payload.get("sub", 0)))
    except (TypeError, ValueError):
        return None
    # Disabled accounts and tokens issued before "sign out everywhere" fail.
    if user is None or not user.is_active:
        return None
    if int(payload.get("tv", 0)) != user.token_version:
        return None
    return user


def current_user(
    authorization: str | None = Header(default=None),
    db: Session = Depends(get_db),
) -> User:
    user = _user_from_header(authorization, db)
    if user is None:
        raise CREDENTIALS_ERROR
    return user


def optional_user(
    authorization: str | None = Header(default=None),
    db: Session = Depends(get_db),
) -> User | None:
    return _user_from_header(authorization, db)


def owner_user(user: User = Depends(current_user)) -> User:
    """Admin portal access. The owner role is granted only from the command
    line on the server (python -m app.cli create-owner), never over the API."""
    if user.role != "owner":
        raise HTTPException(status_code=403, detail="Owner access only.")
    return user


def iso(value: datetime | None) -> str | None:
    return value.isoformat(timespec="seconds") if value else None


def domain_limit_for(user: User) -> int | None:
    return None if user.is_premium() else FREE_DOMAIN_LIMIT


def user_out(user: User) -> UserOut:
    return UserOut(
        id=user.id,
        email=user.email,
        name=user.name or "",
        institution=user.institution or "",
        graduation_year=user.graduation_year,
        domains=list(user.domains or []),
        categories=list(user.categories or []),
        created_at=iso(user.created_at) or "",
        role=user.role,
        is_premium=user.is_premium(),
        premium_until=iso(user.premium_until),
        domain_limit=domain_limit_for(user),
    )


def source_label(name: str) -> str:
    """Human name for a collector key: "devpost" -> "Devpost hackathons"."""
    for collector in REGISTRY:
        if collector.name == name:
            return collector.label
    return name.replace("_", " ").title()


def event_out(event: Event, bookmarked: bool = False, score: float | None = None) -> EventOut:
    domains = event.domains
    return EventOut(
        id=event.id,
        title=event.title,
        summary=event.summary or "",
        short_summary=event.short_summary or "",
        url=event.url,
        source=event.source,
        source_label=source_label(event.source),
        category=event.category,
        category_label=CATEGORIES.get(event.category, event.category.title()),
        domains=domains,
        domain_labels=[DOMAINS.get(d, d) for d in domains],
        organizer=event.organizer or "",
        location=event.location or "",
        mode=event.mode or "",
        prize=re.sub(r"^\$\s+", "$", event.prize or ""),
        eligibility=event.eligibility or "",
        verified=bool(event.verified),
        verification_note=event.verification_note or "",
        deadline=iso(event.deadline),
        starts_at=iso(event.starts_at),
        published_at=iso(event.published_at),
        first_seen_at=iso(event.first_seen_at) or "",
        bookmarked=bookmarked,
        score=score,
    )
