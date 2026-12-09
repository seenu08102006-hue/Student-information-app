"""Turn raw collector output into classified, verified, de-duplicated events.

For each item: normalise -> classify -> extract facts -> verify the source ->
fingerprint -> store if new. Runs inside the processing queue's worker
(services/pipeline.py), one batch per source run.
"""
from __future__ import annotations

import logging
import re

from sqlalchemy import exists, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..collectors.base import RawItem
from ..core.db import now_utc, session_scope
from ..core.models import CollectorRun, Event, EventDomain
from .classifier import (
    classify_category,
    classify_domains,
    content_hash,
    detect_mode,
    normalise_text,
)
from .extract import find_deadline, find_eligibility, parse_datetime, short_summary
from .verify import verify

log = logging.getLogger("studentpulse.ingest")

# Only things a student can apply to or join have eligibility rules and
# deadlines. News and papers mention "students" and "deadlines" all the
# time without meaning either, so no facts are pulled out of their text.
OPPORTUNITY_CATEGORIES = {
    "hackathon", "contest", "quiz", "internship", "scholarship", "workshop", "conference",
}


def build_event(item: RawItem, source: str, trusted_hosts: tuple[str, ...]) -> Event:
    text = normalise_text(item.searchable())
    raw_text = " ".join([item.title, item.summary, item.extra_text])
    category = item.category_hint or classify_category(text)
    domains = classify_domains(text)
    mode = detect_mode(text) or ("online" if item.location.lower() == "online" else "")
    verified, note = verify(item.url.strip(), trusted_hosts)
    is_opportunity = category in OPPORTUNITY_CATEGORIES

    event = Event(
        content_hash=content_hash(item.title, item.url),
        source=source,
        external_id=(item.external_id or "")[:255] or None,
        title=item.title.strip()[:500],
        summary=item.summary.strip(),
        short_summary=short_summary(item.summary or item.title),
        url=item.url.strip()[:2048],
        category=category,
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
    return event


def ingest_items(
    source: str,
    items: list[RawItem],
    trusted_hosts: tuple[str, ...] = (),
    session: Session | None = None,
) -> tuple[int, list[int]]:
    """Store the new items. Returns (seen, ids of rows actually inserted)."""
    new_ids: list[int] = []

    def _run(db: Session) -> None:
        for item in items:
            if not item.title.strip() or not item.url.strip():
                continue
            event = build_event(item, source, trusted_hosts)
            # Cheap check first: most items in a feed were seen last time.
            if db.scalar(select(exists().where(Event.content_hash == event.content_hash))):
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

    if new_ids:
        log.info("%s: %d new of %d", source, len(new_ids), len(items))
    return len(items), new_ids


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
