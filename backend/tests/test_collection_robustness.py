"""Conditional requests, Retry-After and "not modified" handling."""
import asyncio
from datetime import datetime, timedelta, timezone

import httpx
import pytest
from sqlalchemy import select

from app.collectors import base
from app.collectors.base import NotModified, RateLimited, RawItem, parse_retry_after, polite_get
from app.core.db import session_scope
from app.core.models import CollectorRun, Event
from app.processing.ingest import ingest_items, load_validators, save_validators


@pytest.fixture(autouse=True)
def no_pacing(monkeypatch):
    async def instant(url):
        return None

    monkeypatch.setattr(base._throttle, "wait", instant)
    base.VALIDATORS.clear()
    yield
    base.VALIDATORS.clear()


def test_retry_after_seconds_dates_and_caps():
    now = datetime(2026, 12, 23, 10, 0, tzinfo=timezone.utc)
    assert parse_retry_after("120") == 120
    assert parse_retry_after("999999") == 6 * 3600
    assert parse_retry_after("Wed, 23 Dec 2026 10:05:00 GMT", now) == 300
    assert parse_retry_after("not a date") is None
    assert parse_retry_after(None) is None


def test_conditional_get_sends_validators_and_raises_not_modified():
    seen = []

    def handler(request):
        seen.append(dict(request.headers))
        if request.headers.get("if-none-match") == '"v1"':
            return httpx.Response(304)
        return httpx.Response(200, text="<rss/>", headers={"ETag": '"v1"', "Last-Modified": "Wed, 23 Dec 2026 09:00:00 GMT"})

    async def run():
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
            first = await polite_get(client, "https://feeds.example.com/rss", conditional=True)
            assert first.status_code == 200
            with pytest.raises(NotModified):
                await polite_get(client, "https://feeds.example.com/rss", conditional=True)
            # Without conditional=True nothing is sent or stored.
            await polite_get(client, "https://feeds.example.com/other")

    asyncio.run(run())
    assert "if-none-match" not in seen[0] and seen[1]["if-none-match"] == '"v1"'
    assert "if-none-match" not in seen[2]
    assert list(base.VALIDATORS) == ["https://feeds.example.com/rss"]


def test_rate_limit_carries_retry_after():
    def handler(request):
        return httpx.Response(429, headers={"Retry-After": "90"})

    async def run():
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
            await polite_get(client, "https://api.example.com/x")

    with pytest.raises(RateLimited) as info:
        asyncio.run(run())
    assert info.value.retry_after == 90


def test_validators_survive_between_runs(db):
    save_validators({"https://a.example/rss": ('"e1"', "Wed, 23 Dec 2026 09:00:00 GMT")})
    save_validators({"https://a.example/rss": ('"e2"', "")})
    assert load_validators() == {"https://a.example/rss": ('"e2"', "")}


def test_not_modified_is_healthy_and_keeps_items_listed(db):
    from app.services.scheduler import Scheduler

    ingest_items("sample_board", [RawItem(title="Sample Intern", url="https://example.com/j/1",
                                          category_hint="internship")], ("example.com",))
    with session_scope() as s:
        s.execute(Event.__table__.update().values(last_verified_at=datetime.now(timezone.utc) - timedelta(days=5)))

    class Unchanged(base.Collector):
        name = "sample_board"
        async def fetch(self, client):
            raise NotModified("https://example.com/board")

    class Limited(base.Collector):
        name = "sample_limited"
        interval_seconds = 60
        async def fetch(self, client):
            raise RateLimited("https://example.com/api", 900)

    runner = Scheduler()

    async def run():
        async with httpx.AsyncClient() as client:
            assert await runner.run_source(Unchanged(), client) == (0, 0)
            assert await runner.run_source(Limited(), client) == (0, 0)

    asyncio.run(run())
    assert "sample_board" in runner.unchanged
    with session_scope() as s:
        event = s.scalars(select(Event)).one()
        assert event.last_verified_at > datetime.now(timezone.utc) - timedelta(minutes=1)
        runs = {r.source: r.error for r in s.scalars(select(CollectorRun))}
    assert runs["sample_board"] is None
    assert runs["sample_limited"].startswith("RateLimited")
    # The next attempt waits for the source's Retry-After, not the shorter interval.
    import time
    runner._schedule_next(Limited())
    assert runner._next_run["sample_limited"] - time.monotonic() >= 899


def test_the_worker_runs_sources_and_stops_cleanly(db, monkeypatch):
    from app.collectors import REGISTRY
    from app.services import inbound

    calls = []

    class Sample(base.Collector):
        name = "sample_worker_source"
        interval_seconds = 3600

        async def fetch(self, client):
            calls.append(self.name)
            return [RawItem(title="Sample worker item", url="https://example.com/w/1", category_hint="news")]

    saved = list(REGISTRY)
    REGISTRY.clear()
    REGISTRY.append(Sample())
    try:
        async def run():
            stop = asyncio.Event()
            task = asyncio.create_task(inbound.run_worker(stop, inbound_every=0.05))
            for _ in range(100):
                await asyncio.sleep(0.05)
                if calls:
                    break
            await asyncio.sleep(0.3)
            stop.set()
            await asyncio.wait_for(task, timeout=10)

        asyncio.run(run())
    finally:
        REGISTRY.clear()
        REGISTRY.extend(saved)
    assert calls == ["sample_worker_source"]
    with session_scope() as s:
        assert s.scalars(select(Event).where(Event.source == "sample_worker_source")).one()
