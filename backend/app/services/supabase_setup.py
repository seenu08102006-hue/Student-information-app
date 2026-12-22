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
        _sync_registry(conn)
        _sync_candidates(conn)
        conn.execute(
            text(
                "insert into public.sp_settings (key, value) values "
                "('feed_max_age_days', to_jsonb(cast(:days as integer))) "
                "on conflict (key) do update set value = excluded.value"
            ),
            {"days": config.FEED_MAX_AGE_DAYS},
        )
    log.info("supabase schema applied (%d labels)", len(labels))


def _sync_registry(conn) -> None:
    """Write every coded collector into public.sp_sources.

    Code owns what a source is (name, endpoint, categories, trusted hosts);
    the administrator owns whether it runs (enabled, permission_status), so
    those two columns are never overwritten here.
    """
    rows = [c.registry_entry() for c in REGISTRY]
    if not rows:
        return
    conn.execute(
        text(
            """
            insert into public.sp_sources
                (id, name, website_url, source_type, categories, endpoint_url, trusted_hosts,
                 collection_tier, min_interval_seconds, attribution, complete_listing)
            values (:id, :name, :website_url, :source_type, :categories, :endpoint_url,
                    :trusted_hosts, :collection_tier, :min_interval_seconds, :attribution,
                    :complete_listing)
            on conflict (id) do update set
                name = excluded.name, website_url = excluded.website_url,
                source_type = excluded.source_type, categories = excluded.categories,
                endpoint_url = excluded.endpoint_url, trusted_hosts = excluded.trusted_hosts,
                collection_tier = excluded.collection_tier,
                min_interval_seconds = excluded.min_interval_seconds,
                attribution = excluded.attribution,
                complete_listing = excluded.complete_listing, updated_at = now()
            """
        ),
        rows,
    )


def _sync_candidates(conn) -> None:
    """Record not-yet-connected sources (catalog.py) once, disabled.

    "do nothing" on conflict: after the first write, an administrator's
    changes to a candidate are never undone by a schema re-apply.
    """
    from ..collectors.catalog import CANDIDATES

    coded = {c.name for c in REGISTRY}
    rows = [
        {**row, "enabled": False}
        for row in CANDIDATES
        if row["id"] not in coded
    ]
    if not rows:
        return
    conn.execute(
        text(
            """
            insert into public.sp_sources
                (id, name, website_url, source_type, categories, permission_status,
                 permission_note, enabled)
            values (:id, :name, :website_url, :source_type, :categories, :permission_status,
                    :permission_note, :enabled)
            on conflict (id) do nothing
            """
        ),
        rows,
    )


def _has_registry() -> bool:
    if engine.dialect.name != "postgresql":
        return False
    with engine.connect() as conn:
        return bool(conn.scalar(text("select to_regclass('public.sp_sources') is not null")))


def _switched_off() -> set[str]:
    """Sources not to fetch this pass.

    Disabled by an administrator, permission not granted, or circuit open: 5+
    failures in a row are retried at most every 6 hours instead of every run.
    """
    if not _has_registry():
        return set()
    with engine.connect() as conn:
        return set(
            conn.scalars(
                text(
                    "select id from public.sp_sources "
                    "where not enabled or permission_status <> 'permitted' "
                    "or (consecutive_failures >= 5 "
                    "    and last_attempt_at > now() - interval '6 hours' "
                    "    and coalesce(retry_requested_at, '-infinity') <= last_attempt_at)"
                )
            )
        )


def _refresh_health() -> None:
    if not _has_registry():
        return
    with engine.begin() as conn:
        conn.execute(text("select public.sp_sources_refresh_health()"))


async def _collect_all() -> tuple[dict[str, tuple[int, int]], set[str]]:
    # Imported here: the scheduler pulls in the processing pipeline, which the
    # setup-only path does not need.
    from .pipeline import pipeline
    from .scheduler import Scheduler

    off = _switched_off()
    for collector in REGISTRY:
        if collector.name in off:
            collector.enabled = False
            log.info("%s: switched off in the source registry, skipped", collector.name)
    from ..collectors.base import VALIDATORS
    from ..processing.ingest import load_validators, save_validators

    VALIDATORS.update(load_validators())
    runner = Scheduler()
    pipeline.start()
    try:
        results = await runner.run_once()
    finally:
        await pipeline.stop()
    save_validators(dict(VALIDATORS))
    return results, runner.unchanged


def collect_once(apply: bool = True) -> int:
    """One full collection pass. Returns a process exit code.

    apply=False only collects: no schema changes, so it is safe to run often
    and against a database whose schema is deployed separately.
    """
    if apply:
        apply_schema()
    else:
        _require_postgres()
    results, unchanged = asyncio.run(_collect_all())
    _refresh_health()
    from .notify import dispatch_outbox

    dispatch_outbox()
    found = sum(f for f, _ in results.values())
    inserted = sum(i for _, i in results.values())
    # "Not modified" is a healthy answer, not an empty one.
    failed = [name for name, (f, _) in results.items() if f == 0 and name not in unchanged]
    for name, (f, i) in sorted(results.items()):
        note = "  (not modified)" if name in unchanged else ""
        print(f"  {name:<28} found {f:>4}  new {i:>4}{note}")
    print(
        f"{len(results)} sources: {found} found, {inserted} new, "
        f"{len(unchanged)} not modified, {len(failed)} returned nothing"
    )
    # Some sources are legitimately empty at times; only a total wipe-out is
    # a failure worth a red run in GitHub Actions.
    return 1 if results and len(failed) == len(results) else 0
