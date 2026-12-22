"""Pushed content (WebSub) and the always-on collection worker.

The websub Edge Function only verifies and queues what a hub pushes
(public.sp_inbound). This module turns queued feed XML into items through
the same parser and pipeline as a normal fetch, subscribes sources to hubs,
and runs the long-lived worker that polls sources on their own intervals.
"""
from __future__ import annotations

import asyncio
import logging
import secrets
import time

import httpx
from sqlalchemy import text

from ..collectors import REGISTRY
from ..collectors.base import VALIDATORS, make_client
from ..core.db import engine, now_utc

log = logging.getLogger("studentpulse.inbound")


def _has(table: str) -> bool:
    if engine.dialect.name != "postgresql":
        return False
    with engine.connect() as conn:
        return bool(conn.scalar(text("select to_regclass(:t) is not null"), {"t": f"public.{table}"}))


def process_inbound(limit: int = 20) -> int:
    """Store queued pushed content. Returns how many deliveries were handled."""
    from .pipeline import Batch, process_batch

    if not _has("sp_inbound"):
        return 0
    with engine.begin() as conn:
        rows = conn.execute(
            text(
                """
                update public.sp_inbound set processed_at = now()
                where id in (
                    select id from public.sp_inbound where processed_at is null
                    order by id limit :n for update skip locked)
                returning id, source_id, body, received_at
                """
            ),
            {"n": limit},
        ).all()
    collectors = {c.name: c for c in REGISTRY}
    for row_id, source, body, received_at in rows:
        collector = collectors.get(source)
        error = None
        try:
            if collector is None or not hasattr(collector, "parse"):
                raise ValueError("source cannot read pushed content")
            items = collector.parse(body)
            process_batch(Batch(source, items, collector.trusted_hosts, received_at))
        except Exception as exc:  # noqa: BLE001 - one bad delivery must not stop the rest
            error = f"{type(exc).__name__}: {exc}"[:500]
            log.warning("inbound %s from %s failed: %s", row_id, source, error)
        if error:
            with engine.begin() as conn:
                conn.execute(text("update public.sp_inbound set error = :e where id = :id"), {"e": error, "id": row_id})
    return len(rows)


def websub_subscribe(source_id: str, hub_url: str, functions_base: str) -> str:
    """Ask a hub to push a source's feed to our websub Edge Function.

    The hub confirms by calling the function back; only then does the
    subscription become active. Returns the callback URL used.
    """
    collector = next((c for c in REGISTRY if c.name == source_id), None)
    topic = getattr(collector, "url", "")
    if collector is None or not topic.startswith("https://"):
        raise ValueError(f"{source_id} is not a feed source")
    if not hub_url.startswith("https://") or not functions_base.startswith("https://"):
        raise ValueError("hub and callback must be HTTPS")
    secret = secrets.token_hex(32)
    callback = f"{functions_base.rstrip('/')}/functions/v1/websub?source={source_id}"
    with engine.begin() as conn:
        conn.execute(
            text(
                """
                insert into public.sp_websub_subscriptions (source_id, hub_url, topic_url, secret)
                values (:s, :h, :t, :k)
                on conflict (source_id) do update set hub_url = excluded.hub_url,
                    topic_url = excluded.topic_url, secret = excluded.secret,
                    requested_at = now(), verified_at = null, active = false
                """
            ),
            {"s": source_id, "h": hub_url, "t": topic, "k": secret},
        )
    response = httpx.post(
        hub_url,
        data={
            "hub.mode": "subscribe",
            "hub.topic": topic,
            "hub.callback": callback,
            "hub.secret": secret,
            "hub.lease_seconds": "864000",
        },
        timeout=20,
    )
    if response.status_code not in (202, 204):
        raise RuntimeError(f"hub answered {response.status_code}")
    return callback


async def run_worker(stop: asyncio.Event | None = None, inbound_every: float = 5.0) -> None:
    """Long-lived collection: each source on its own allowed interval, pushed
    content every few seconds, health and validators saved regularly. The
    schema is not touched here; deploy it separately (supabase-setup)."""
    from ..processing.ingest import load_validators, save_validators
    from .notify import dispatch_outbox
    from .scheduler import Scheduler
    from .supabase_setup import _refresh_health, _switched_off

    stop = stop or asyncio.Event()
    VALIDATORS.update(await asyncio.to_thread(load_validators))
    scheduler = Scheduler()

    def apply_registry() -> None:
        off = _switched_off()
        for collector in REGISTRY:
            collector.enabled = collector.name not in off

    await asyncio.to_thread(apply_registry)
    scheduler.start()
    log.info("worker started: %d sources", len(REGISTRY))
    last_slow = time.monotonic()
    try:
        while not stop.is_set():
            try:
                await asyncio.to_thread(process_inbound)
                await asyncio.to_thread(dispatch_outbox)
                if time.monotonic() - last_slow > 300:
                    last_slow = time.monotonic()
                    await asyncio.to_thread(_refresh_health)
                    await asyncio.to_thread(save_validators, dict(VALIDATORS))
                    await asyncio.to_thread(apply_registry)
            except Exception:  # noqa: BLE001 - keep the worker alive
                log.exception("worker cycle failed")
            try:
                await asyncio.wait_for(stop.wait(), timeout=inbound_every)
            except asyncio.TimeoutError:
                pass
    finally:
        await scheduler.stop()
        await asyncio.to_thread(save_validators, dict(VALIDATORS))
        log.info("worker stopped at %s", now_utc().isoformat(timespec="seconds"))


__all__ = ["process_inbound", "run_worker", "websub_subscribe", "make_client"]
