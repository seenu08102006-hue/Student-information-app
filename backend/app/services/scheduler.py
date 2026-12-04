"""The 24/7 background collector.

Each source keeps its own schedule, so a fast-moving hackathon feed is polled
every ten minutes while an arXiv category is polled hourly. One slow or broken
source never blocks the others: failures are recorded and the loop carries on.
"""
from __future__ import annotations

import asyncio
import logging
import random
import time

from ..collectors import REGISTRY, make_client
from ..core.config import SCHEDULER_TICK_SECONDS
from ..core.db import now_iso
from ..processing.ingest import has_succeeded_before, ingest_items, record_run
from .push import notify_new_events

log = logging.getLogger("studentpulse.scheduler")

# Consecutive failures -> exponential backoff, capped. A source that is down
# should not be retried at full rate for hours.
_MAX_BACKOFF = 6


class Scheduler:
    def __init__(self) -> None:
        self._next_run: dict[str, float] = {}
        self._failures: dict[str, int] = {}
        self._task: asyncio.Task | None = None
        self._stopping = asyncio.Event()
        self.last_cycle_at: str | None = None
        self.total_inserted = 0

    # -- lifecycle ---------------------------------------------------------
    def start(self) -> None:
        if self._task is None or self._task.done():
            self._stopping.clear()
            self._task = asyncio.create_task(self._run(), name="studentpulse-collector")
            log.info("collector started with %d sources", len(REGISTRY))

    async def stop(self) -> None:
        self._stopping.set()
        if self._task:
            self._task.cancel()
            try:
                await self._task
            except (asyncio.CancelledError, Exception):  # noqa: BLE001
                pass
            self._task = None

    # -- work --------------------------------------------------------------
    async def run_source(self, collector, client) -> tuple[int, int]:
        started = now_iso()
        try:
            items = await collector.fetch(client)
        except Exception as exc:  # noqa: BLE001 - one bad source must not stop the rest
            self._failures[collector.name] = min(
                self._failures.get(collector.name, 0) + 1, _MAX_BACKOFF
            )
            log.warning("%s failed: %s: %s", collector.name, type(exc).__name__, exc)
            record_run(collector.name, started, 0, 0, f"{type(exc).__name__}: {exc}")
            return 0, 0

        self._failures.pop(collector.name, None)
        try:
            warmed_up = await asyncio.to_thread(has_succeeded_before, collector.name)
            found, new_ids = await asyncio.to_thread(
                ingest_items, collector.name, items
            )
        except Exception as exc:  # noqa: BLE001
            log.exception("%s ingest failed", collector.name)
            record_run(collector.name, started, len(items), 0, str(exc))
            return len(items), 0

        record_run(collector.name, started, found, len(new_ids))
        self.total_inserted += len(new_ids)

        if new_ids and warmed_up:
            # Off the event loop: sending is blocking network I/O.
            await asyncio.to_thread(notify_new_events, new_ids)
        return found, len(new_ids)

    def _schedule_next(self, collector) -> None:
        backoff = 2 ** self._failures.get(collector.name, 0)
        # A little jitter so every source does not fire on the same second.
        jitter = random.uniform(0, collector.interval_seconds * 0.1)
        self._next_run[collector.name] = (
            time.monotonic() + collector.interval_seconds * backoff + jitter
        )

    async def run_once(self, only: str | None = None) -> dict[str, tuple[int, int]]:
        """Run every due source once. Used by the loop and by /admin/collect."""
        results: dict[str, tuple[int, int]] = {}
        now = time.monotonic()
        due = [
            c
            for c in REGISTRY
            if c.enabled
            and (only is None or c.name == only)
            and (only is not None or self._next_run.get(c.name, 0.0) <= now)
        ]
        if not due:
            return results

        async with make_client() as client:
            # Modest concurrency: enough to keep the cycle short, small enough
            # that a 1 vCPU free tier box stays responsive.
            semaphore = asyncio.Semaphore(4)

            async def guarded(collector):
                async with semaphore:
                    return collector.name, await self.run_source(collector, client)

            for name, outcome in await asyncio.gather(
                *(guarded(c) for c in due), return_exceptions=False
            ):
                results[name] = outcome

        for collector in due:
            self._schedule_next(collector)
        self.last_cycle_at = now_iso()
        return results

    async def _run(self) -> None:
        # Stagger the very first cycle so startup is not a thundering herd.
        for index, collector in enumerate(REGISTRY):
            self._next_run[collector.name] = time.monotonic() + index * 1.5

        while not self._stopping.is_set():
            try:
                await self.run_once()
            except asyncio.CancelledError:
                raise
            except Exception:  # noqa: BLE001
                log.exception("collector cycle failed")
            try:
                await asyncio.wait_for(
                    self._stopping.wait(), timeout=SCHEDULER_TICK_SECONDS
                )
            except asyncio.TimeoutError:
                continue

    # -- introspection -----------------------------------------------------
    def status(self) -> dict:
        now = time.monotonic()
        return {
            "running": bool(self._task and not self._task.done()),
            "sources": len(REGISTRY),
            "last_cycle_at": self.last_cycle_at,
            "total_inserted_since_boot": self.total_inserted,
            "next_due": sorted(
                (
                    {
                        "source": name,
                        "in_seconds": max(0, round(due - now)),
                        "failures": self._failures.get(name, 0),
                    }
                    for name, due in self._next_run.items()
                ),
                key=lambda d: d["in_seconds"],
            )[:10],
        }


scheduler = Scheduler()
