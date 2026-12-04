"""Shared FastAPI dependencies and row mapping helpers."""
from __future__ import annotations

import json
import re

from fastapi import Depends, Header, HTTPException, status

from ..collectors import REGISTRY
from ..core.db import get_connection, row_to_dict
from .schemas import EventOut, UserOut
from ..core.security import decode_token
from ..processing.taxonomy import CATEGORIES, DOMAINS

CREDENTIALS_ERROR = HTTPException(
    status_code=status.HTTP_401_UNAUTHORIZED,
    detail="Not authenticated",
    headers={"WWW-Authenticate": "Bearer"},
)


def current_user(authorization: str | None = Header(default=None)) -> dict:
    if not authorization or not authorization.lower().startswith("bearer "):
        raise CREDENTIALS_ERROR
    payload = decode_token(authorization.split(" ", 1)[1].strip())
    if not payload:
        raise CREDENTIALS_ERROR

    conn = get_connection()
    row = conn.execute(
        "SELECT * FROM users WHERE id = ?", (payload.get("sub"),)
    ).fetchone()
    user = row_to_dict(row)
    if user is None:
        raise CREDENTIALS_ERROR
    return user


def optional_user(authorization: str | None = Header(default=None)) -> dict | None:
    try:
        return current_user(authorization)
    except HTTPException:
        return None


CurrentUser = Depends(current_user)
OptionalUser = Depends(optional_user)


def user_out(user: dict) -> UserOut:
    return UserOut(
        id=user["id"],
        email=user["email"],
        name=user.get("name", ""),
        institution=user.get("institution", ""),
        graduation_year=user.get("graduation_year"),
        domains=user.get("domains", []),
        categories=user.get("categories", []),
        created_at=user["created_at"],
    )


def source_label(name: str) -> str:
    """Human name for a collector key: "devpost" -> "Devpost hackathons"."""
    for collector in REGISTRY:
        if collector.name == name:
            return collector.label
    return name.replace("_", " ").title()


def event_out(row: dict, bookmarked: bool = False, score: float | None = None) -> EventOut:
    domains = row.get("domains")
    if isinstance(domains, str):
        try:
            domains = json.loads(domains)
        except json.JSONDecodeError:
            domains = []
    domains = domains or []
    return EventOut(
        id=row["id"],
        title=row["title"],
        summary=row.get("summary", ""),
        url=row["url"],
        source=row["source"],
        source_label=source_label(row["source"]),
        category=row["category"],
        category_label=CATEGORIES.get(row["category"], row["category"].title()),
        domains=domains,
        domain_labels=[DOMAINS.get(d, d) for d in domains],
        organizer=row.get("organizer", ""),
        location=row.get("location", ""),
        mode=row.get("mode", ""),
        prize=re.sub(r"^\$\s+", "$", row.get("prize", "") or ""),
        deadline=row.get("deadline"),
        starts_at=row.get("starts_at"),
        published_at=row.get("published_at"),
        first_seen_at=row["first_seen_at"],
        bookmarked=bookmarked,
        score=score,
    )
