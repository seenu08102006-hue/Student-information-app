"""Turn raw collector output into classified, de-duplicated event rows."""
from __future__ import annotations

import json
import logging
import re

from .classifier import (
    classify_category,
    classify_domains,
    content_hash,
    detect_mode,
    normalise_text,
)
from ..collectors.base import RawItem
from ..core.db import now_iso, transaction

log = logging.getLogger("studentpulse.ingest")

INSERT_SQL = """
INSERT OR IGNORE INTO events (
    content_hash, source, external_id, title, summary, url, category, domains,
    organizer, location, mode, prize, deadline, starts_at, published_at,
    first_seen_at, active
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1)
"""


def ingest_items(source: str, items: list[RawItem]) -> tuple[int, list[int]]:
    """Insert new items. Returns (seen, ids of the rows actually inserted)."""
    new_ids: list[int] = []
    timestamp = now_iso()

    with transaction() as conn:
        for item in items:
            if not item.title.strip() or not item.url.strip():
                continue

            text = normalise_text(item.searchable())
            category = item.category_hint or classify_category(text)
            domains = classify_domains(text)
            mode = detect_mode(text) or ("online" if item.location.lower() == "online" else "")
            digest = content_hash(item.title, item.url)
            prize = re.sub(r"^\$\s+", "$", item.prize.strip())

            cursor = conn.execute(
                INSERT_SQL,
                (
                    digest,
                    source,
                    item.external_id,
                    item.title.strip(),
                    item.summary.strip(),
                    item.url.strip(),
                    category,
                    json.dumps(domains),
                    item.organizer.strip(),
                    item.location.strip(),
                    mode,
                    prize,
                    item.deadline,
                    item.starts_at,
                    item.published_at,
                    timestamp,
                ),
            )
            if cursor.rowcount:
                new_ids.append(cursor.lastrowid)

    if new_ids:
        log.info("%s: %d new of %d", source, len(new_ids), len(items))
    return len(items), new_ids


def has_succeeded_before(source: str) -> bool:
    """True once a source has had at least one clean run.

    A source's very first run fills an empty table: every item is "new" to the
    database but not to the world, so it must not trigger notifications.
    """
    from ..core.db import get_connection

    row = get_connection().execute(
        "SELECT 1 FROM collector_runs WHERE source = ? AND error IS NULL LIMIT 1",
        (source,),
    ).fetchone()
    return row is not None


def record_run(
    source: str,
    started_at: str,
    found: int,
    inserted: int,
    error: str | None = None,
) -> None:
    with transaction() as conn:
        conn.execute(
            """INSERT INTO collector_runs (source, started_at, finished_at, found, inserted, error)
               VALUES (?, ?, ?, ?, ?, ?)""",
            (source, started_at, now_iso(), found, inserted, error),
        )
