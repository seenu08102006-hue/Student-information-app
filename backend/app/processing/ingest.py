"""Turn raw collector output into classified, verified, de-duplicated events.

For each item: normalise -> classify -> extract facts -> verify the source ->
fingerprint -> store if new. Runs inside the processing queue's worker
(services/pipeline.py), one batch per source run.
"""
from __future__ import annotations

import hashlib
import json
import logging
import re
from datetime import datetime, timedelta

from sqlalchemy import exists, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..collectors.base import RawItem
from ..core.db import now_utc, session_scope
from ..core.models import CollectorRun, Event, EventDomain
from .classifier import (
    canonical_url,
    category_scores,
    classify_domains,
    classify_with_doubt,
    content_hash,
    detect_mode,
    normalise_text,
    title_key,
)
from .taxonomy import CATEGORIES
from .extract import find_deadline, find_eligibility, parse_datetime, short_summary
from .verify import verify

log = logging.getLogger("studentpulse.ingest")

# Only things a student can apply to or join have eligibility rules and
# deadlines. News and papers mention "students" and "deadlines" all the
# time without meaning either, so no facts are pulled out of their text.
OPPORTUNITY_CATEGORIES = {
    "hackathon", "contest", "quiz", "internship", "scholarship", "workshop", "conference",
}


# Fields a source may legitimately change after first publishing: a deadline
# extension, a prize update, a corrected title, a moved venue.
MUTABLE_FIELDS = (
    "title", "summary", "short_summary", "url", "application_url", "organizer", "location",
    "mode", "prize", "eligibility", "deadline", "starts_at",
)
# Details (contest duration, registration counts, paper authors) are kept
# current silently: a changing registration count is not news, so it bumps
# neither updated_at nor version_hash, and so sends no live update.


def clean_details(raw) -> dict:
    """Plain facts only: short strings, numbers, booleans, short lists of
    strings. Anything else is dropped, never coerced into something new."""
    if not isinstance(raw, dict):
        return {}
    out: dict = {}
    for key, value in list(raw.items())[:20]:
        if not isinstance(key, str) or not key or len(key) > 40 or value in (None, "", [], {}):
            continue
        if isinstance(value, bool) or isinstance(value, (int, float)):
            out[key] = value
        elif isinstance(value, str):
            out[key] = value.strip()[:300]
        elif isinstance(value, list):
            words = [str(v).strip()[:120] for v in value if isinstance(v, (str, int, float)) and str(v).strip()]
            if words:
                out[key] = words[:20]
    return out


def _plain(value):
    return value.isoformat() if isinstance(value, datetime) else value


def version_hash(event: Event) -> str:
    facts = {name: _plain(getattr(event, name)) for name in MUTABLE_FIELDS}
    return hashlib.sha256(json.dumps(facts, sort_keys=True, default=str).encode()).hexdigest()


def refresh_existing(existing: Event, fresh: Event, now) -> bool:
    """Apply a source's newer facts to a stored event. Returns True if changed.

    A field the source now leaves empty never erases what was stored: one
    incomplete response must not wipe a known deadline or prize. The stored
    content hash and publication time stay, so bookmarks and links hold.
    """
    changed = False
    for name in MUTABLE_FIELDS:
        new = getattr(fresh, name)
        if new is None or new == "" or new == {}:
            continue
        if _plain(new) != _plain(getattr(existing, name)):
            setattr(existing, name, new)
            changed = True
    if fresh.details and _plain(fresh.details) != _plain(existing.details or {}):
        existing.details = fresh.details
    if existing.closed_at is not None:
        # Listed again: the source reopened it.
        existing.closed_at = None
        changed = True
    existing.last_verified_at = now
    existing.version_hash = version_hash(existing)
    if changed:
        existing.updated_at = now
    return changed


def category_with_doubt(item: RawItem, text: str) -> tuple[str, str]:
    """The item's category and, when a person should check it, why.

    A source's own hint is trusted, except that a news item reading strongly
    like an opportunity (two or more signs of one kind) is queued for a look:
    students would want it filed where they search for opportunities."""
    if not item.category_hint:
        return classify_with_doubt(text)
    if item.category_doubt or item.category_hint != "news":
        return item.category_hint, item.category_doubt
    signs = {k: v for k, v in category_scores(text).items() if k in OPPORTUNITY_CATEGORIES}
    if signs:
        guess, hits = max(signs.items(), key=lambda kv: kv[1])
        if hits >= 2:
            return "news", f"Reads like {CATEGORIES[guess]} ({hits} signs); its source files it as news"
    return "news", ""


def build_event(item: RawItem, source: str, trusted_hosts: tuple[str, ...]) -> Event:
    text = normalise_text(item.searchable())
    raw_text = " ".join([item.title, item.summary, item.extra_text])
    category, doubt = category_with_doubt(item, text)
    domains = classify_domains(text)
    mode = detect_mode(text) or ("online" if item.location.lower() == "online" else "")
    verified, note = verify(item.url.strip(), trusted_hosts)
    if not verified and not trusted_hosts and item.listing_note:
        note = item.listing_note
    is_opportunity = category in OPPORTUNITY_CATEGORIES

    event = Event(
        content_hash=content_hash(item.title, item.url),
        source=source,
        external_id=(item.external_id or "")[:255] or None,
        title=item.title.strip()[:500],
        summary=item.summary.strip(),
        short_summary=short_summary(item.summary or item.title),
        url=item.url.strip()[:2048],
        # Kept only if it is HTTPS on one of the source's own hosts.
        application_url=(
            item.application_url.strip()[:2048]
            if item.application_url.strip().startswith("https://")
            and verify(item.application_url.strip(), trusted_hosts)[0]
            else ""
        ),
        category=category,
        review_reason=doubt[:200],
        details=clean_details(item.details),
        organizer=item.organizer.strip()[:300],
        location=item.location.strip()[:300],
        mode=mode,
        prize=re.sub(r"^\$\s+", "$", item.prize.strip())[:120],
        # From the description only: a title has no sentence end, so it would
        # fuse with the first sentence and be quoted as the "rule".
        eligibility=(
            find_eligibility(" ".join([item.summary, item.extra_text]))
            if is_opportunity
            else ""
        ),
        # The source's own deadline field wins; otherwise only a date the text
        # explicitly calls a deadline counts, and only for opportunities.
        deadline=parse_datetime(item.deadline)
        or (find_deadline(raw_text) if is_opportunity else None),
        starts_at=parse_datetime(item.starts_at),
        published_at=parse_datetime(item.published_at),
        first_seen_at=now_utc(),
        verified=verified,
        verification_note=note[:200],
    )
    event.domain_links = [
        EventDomain(domain=domain, rank=rank) for rank, domain in enumerate(domains)
    ]
    event.version_hash = version_hash(event)
    event.last_verified_at = event.first_seen_at
    return event


SAME_ITEM_WINDOW = timedelta(days=2)
MAX_ALTERNATES = 5


def same_item_elsewhere(db: Session, event: Event, source: str) -> Event | None:
    """The same opportunity already listed by another source: same category,
    the same title words (at least three), and a deadline or start date
    within two days. Strict on purpose: merging two different events would
    hide one, while a missed match only shows a duplicate."""
    if event.category not in OPPORTUNITY_CATEGORIES:
        return None
    key = title_key(event.title)
    if len(key.split()) < 3:
        return None
    for name in ("deadline", "starts_at"):
        when = getattr(event, name)
        if when is None:
            continue
        column = getattr(Event, name)
        candidates = db.scalars(
            select(Event)
            .where(
                Event.category == event.category,
                Event.source != source,
                Event.active.is_(True),
                Event.closed_at.is_(None),
                column.between(when - SAME_ITEM_WINDOW, when + SAME_ITEM_WINDOW),
            )
            .limit(50)
        ).all()
        for candidate in candidates:
            if title_key(candidate.title) == key:
                return candidate
    return None


def add_alternate(event: Event, source: str, url: str) -> bool:
    """Record another source's link for the same item. True if it changed."""
    url = url.strip()[:2048]
    if not url.startswith("https://") or canonical_url(url) == canonical_url(event.url):
        return False
    current = [a for a in (event.alternates or []) if isinstance(a, dict)]
    mine = next((a for a in current if a.get("source") == source), None)
    if mine is not None and mine.get("url") == url:
        return False
    if mine is None and len(current) >= MAX_ALTERNATES:
        return False
    # A new list, so the JSON column registers the change.
    event.alternates = [a for a in current if a.get("source") != source] + [{"source": source, "url": url}]
    return True


def ingest_items(
    source: str,
    items: list[RawItem],
    trusted_hosts: tuple[str, ...] = (),
    session: Session | None = None,
    stats: dict | None = None,
) -> tuple[int, list[int]]:
    """Store new items and refresh known ones.

    Returns (seen, ids of rows actually inserted). If [stats] is given, its
    "updated" key counts stored items whose facts changed.
    """
    new_ids: list[int] = []
    updated = 0

    def _run(db: Session) -> None:
        nonlocal updated
        now = now_utc()
        for item in items:
            if not item.title.strip() or not item.url.strip():
                continue
            event = build_event(item, source, trusted_hosts)
            # The source's own id first: it survives a corrected title or a
            # changed link. Then the content hash (same title and link).
            existing = None
            if event.external_id:
                existing = db.scalar(
                    select(Event)
                    .where(Event.source == source, Event.external_id == event.external_id)
                    .limit(1)
                )
            if existing is None:
                existing = db.scalar(select(Event).where(Event.content_hash == event.content_hash))
            if existing is None:
                twin = same_item_elsewhere(db, event, source)
                if twin is not None:
                    # Listed elsewhere already: keep one item, offer this link too.
                    add_alternate(twin, source, event.url)
                    twin.last_verified_at = now
                    continue
            if existing is not None:
                if existing.source != source:
                    # Another source reported the same item: it only confirms it.
                    existing.last_verified_at = now
                elif refresh_existing(existing, event, now):
                    updated += 1
                continue
            # Savepoint: if another worker inserted the same item a moment
            # ago, only this one row is rolled back, not the whole batch.
            try:
                with db.begin_nested():
                    db.add(event)
                    db.flush()
                new_ids.append(event.id)
            except IntegrityError:
                continue

    if session is not None:
        _run(session)
        session.commit()
    else:
        with session_scope() as db:
            _run(db)

    if new_ids or updated:
        log.info("%s: %d new, %d updated, of %d", source, len(new_ids), updated, len(items))
    if stats is not None:
        stats["updated"] = updated
    return len(items), new_ids


def close_missing(source: str, run_started_at) -> int:
    """Close this source's open items that a complete listing no longer shows.

    Items confirmed during this run carry a last_verified_at after the run
    started; anything older is no longer listed (a filled job, a closed call).
    """
    from sqlalchemy import update

    with session_scope() as db:
        result = db.execute(
            update(Event)
            .where(
                Event.source == source,
                Event.closed_at.is_(None),
                Event.category.in_(OPPORTUNITY_CATEGORIES),
                (Event.last_verified_at.is_(None)) | (Event.last_verified_at < run_started_at),
            )
            .values(closed_at=now_utc())
        )
        closed = result.rowcount or 0
    if closed:
        log.info("%s: %d no longer listed, marked closed", source, closed)
    return closed


def touch_verified(source: str) -> int:
    """The source said "not modified": its open items are still listed."""
    from sqlalchemy import update

    with session_scope() as db:
        result = db.execute(
            update(Event)
            .where(Event.source == source, Event.closed_at.is_(None))
            .values(last_verified_at=now_utc())
        )
        return result.rowcount or 0


def load_validators() -> dict[str, tuple[str, str]]:
    from ..core.models import SourceCursor

    with session_scope() as db:
        return {c.request_key: (c.etag, c.last_modified) for c in db.scalars(select(SourceCursor))}


def save_validators(validators: dict[str, tuple[str, str]]) -> None:
    from ..core.models import SourceCursor

    with session_scope() as db:
        for key, (etag, modified) in validators.items():
            cursor = db.get(SourceCursor, key[:1024])
            if cursor is None:
                db.add(SourceCursor(request_key=key[:1024], etag=etag, last_modified=modified))
            elif (cursor.etag, cursor.last_modified) != (etag, modified):
                cursor.etag, cursor.last_modified, cursor.updated_at = etag, modified, now_utc()


def record_run(source: str, started_at, found: int, inserted: int, error: str | None = None) -> None:
    with session_scope() as db:
        db.add(
            CollectorRun(
                source=source,
                started_at=started_at,
                finished_at=now_utc(),
                found=found,
                inserted=inserted,
                error=error,
            )
        )


def has_succeeded_before(source: str) -> bool:
    """True once a source has had at least one clean run.

    A source's very first run fills an empty table: every item is "new" to the
    database but not to the world, so it must not trigger notifications.
    """
    with session_scope() as db:
        return bool(
            db.scalar(
                select(
                    exists().where(CollectorRun.source == source, CollectorRun.error.is_(None))
                )
            )
        )
