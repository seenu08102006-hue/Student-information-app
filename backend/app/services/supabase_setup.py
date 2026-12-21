"""Supabase mode: no server of our own.

GitHub Actions runs `python -m app.cli collect-once` on a timer. Each run:

1. brings the collector's tables up to date (Alembic),
2. applies ../supabase/schema.sql (the app's tables, functions and the
   lock-down of everything else) and refreshes the display labels,
3. runs every collector once and stores what it finds.

The app talks to Supabase directly with the public anon key; see
supabase/schema.sql for what it is allowed to do.
"""
from __future__ import annotations

import asyncio
import logging

from sqlalchemy import text

from ..collectors import REGISTRY
from ..core import config
from ..core.db import engine, migrate
from ..processing.taxonomy import CATEGORIES, DOMAINS

log = logging.getLogger("studentpulse.supabase")

SCHEMA_FILE = config.BASE_DIR.parent / "supabase" / "schema.sql"


class SetupError(RuntimeError):
    pass


def _require_postgres() -> None:
    if not config.DATABASE_URL.startswith("postgresql"):
        raise SetupError(
            "Supabase mode needs DATABASE_URL to point at the Supabase database "
            "(Project Settings -> Database -> Connection string -> Session pooler)."
        )


def apply_schema() -> None:
    """Alembic, then the app schema, then labels. Safe to run every time."""
    _require_postgres()
    if not SCHEMA_FILE.exists():
        raise SetupError(f"Missing {SCHEMA_FILE}")
    migrate()
    sql = SCHEMA_FILE.read_text(encoding="utf-8")
    labels = (
        [("domain", key, label, i) for i, (key, label) in enumerate(DOMAINS.items())]
        + [("category", key, label, i) for i, (key, label) in enumerate(CATEGORIES.items())]
        + [("source", c.name, c.label, i) for i, c in enumerate(REGISTRY)]
    )
    with engine.begin() as conn:
        # Straight to the driver with no parameters: the file contains literal
        # % signs (LIKE patterns, RAISE formats) that must not be read as
        # placeholders.
        with conn.connection.dbapi_connection.cursor() as cursor:
            cursor.execute(sql)
            for migration in sorted(SCHEMA_FILE.parent.joinpath("migrations").glob("*.sql")):
                cursor.execute(migration.read_text(encoding="utf-8"))
        conn.execute(text("delete from public.sp_labels"))
        conn.execute(
            text(
                "insert into public.sp_labels (kind, key, label, position) "
                "values (:kind, :key, :label, :position)"
            ),
            [{"kind": k, "key": key, "label": label, "position": pos} for k, key, label, pos in labels],
        )
        conn.execute(
            text(
                "insert into public.sp_settings (key, value) values "
                "('free_domain_limit', to_jsonb(cast(:limit as integer))), "
                "('feed_max_age_days', to_jsonb(cast(:days as integer))) "
                "on conflict (key) do update set value = excluded.value"
            ),
            {"limit": config.FREE_DOMAIN_LIMIT, "days": config.FEED_MAX_AGE_DAYS},
        )
    log.info("supabase schema applied (%d labels)", len(labels))


async def _collect_all() -> dict[str, tuple[int, int]]:
    # Imported here: the scheduler pulls in the processing pipeline, which the
    # setup-only path does not need.
    from .pipeline import pipeline
    from .scheduler import Scheduler

    runner = Scheduler()
    pipeline.start()
    try:
        return await runner.run_once()
    finally:
        await pipeline.stop()


def collect_once() -> int:
    """One full collection pass. Returns a process exit code."""
    apply_schema()
    results = asyncio.run(_collect_all())
    found = sum(f for f, _ in results.values())
    inserted = sum(i for _, i in results.values())
    failed = [name for name, (f, _) in results.items() if f == 0]
    for name, (f, i) in sorted(results.items()):
        print(f"  {name:<28} found {f:>4}  new {i:>4}")
    print(f"{len(results)} sources: {found} found, {inserted} new, {len(failed)} returned nothing")
    # Some sources are legitimately empty at times; only a total wipe-out is
    # a failure worth a red run in GitHub Actions.
    return 1 if results and len(failed) == len(results) else 0
