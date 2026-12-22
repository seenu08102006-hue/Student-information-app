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
from ..core.db import now_utc
from ..collectors.base import NotModified, RateLimited
from ..processing.ingest import record_run, touch_verified
from .pipeline import Batch, pipeline
from .push import send_deadline_reminders

# Deadline reminders are checked this often (premium feature).
_REMINDER_EVERY_SECONDS = 30 * 60

log = logging.getLogger("studentpulse.scheduler")

# Consecutive failures -> exponential backoff, capped. A source that is down
# should not be retried at full rate for hours.
_MAX_BACKOFF = 6


class Scheduler:
    def __init__(self) -> None:
        self._next_run: dict[str, float] = {}
        self._failures: dict[str, int] = {}
        # Seconds a source asked us to wait (Retry-After), applied once.
        self._retry_after: dict[str, float] = {}
        # Sources that answered "not modified" in the latest pass.
        self.unchanged: set[str] = set()
        self._task: asyncio.Task | None = None
        self._stopping = asyncio.Event()
        self.last_cycle_at: str | None = None
        self.total_inserted = 0
        self._next_reminder_check = 0.0
        self.reminders_sent = 0

    # -- lifecycle ---------------------------------------------------------
    def start(self) -> None:
        pipeline.start()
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
        await pipeline.stop()

    # -- work --------------------------------------------------------------
    async def run_source(self, collector, client) -> tuple[int, int]:
        started = now_utc()
        try:
            items = await collector.fetch(client)
        except NotModified:
            self._failures.pop(collector.name, None)
            self.unchanged.add(collector.name)
            await asyncio.to_thread(touch_verified, collector.name)
            await asyncio.to_thread(record_run, collector.name, started, 0, 0, None)
            return 0, 0
        except RateLimited as exc:
            self._failures[collector.name] = min(
                self._failures.get(collector.name, 0) + 1, _MAX_BACKOFF
            )
            if exc.retry_after:
                self._retry_after[collector.name] = exc.retry_after
            log.warning("%s rate limited, retry after %s s", collector.name, exc.retry_after)
            await asyncio.to_thread(
                record_run, collector.name, started, 0, 0, f"RateLimited: retry after {exc.retry_after}s"
            )
            return 0, 0
        except Exception as exc:  # noqa: BLE001 - one bad source must not stop the rest
            self._failures[collector.name] = min(
                self._failures.get(collector.name, 0) + 1, _MAX_BACKOFF
            )
            log.warning("%s failed: %s: %s", collector.name, type(exc).__name__, exc)
            await asyncio.to_thread(
                record_run, collector.name, started, 0, 0, f"{type(exc).__name__}: {exc}"
            )
            return 0, 0

        self._failures.pop(collector.name, None)
        # Hand off to the processing queue: classify, verify, store, notify.
        try:
            found, inserted = await pipeline.submit(
                Batch(collector.name, items, collector.trusted_hosts, started,
                      complete_listing=collector.complete_listing)
            )
        except Exception as exc:  # noqa: BLE001
            log.exception("%s processing failed", collector.name)
            await asyncio.to_thread(
                record_run, collector.name, started, len(items), 0, str(exc)
            )
            return len(items), 0

        self.total_inserted += inserted
        return found, inserted

    def _schedule_next(self, collector) -> None:
        backoff = 2 ** self._failures.get(collector.name, 0)
        # A little jitter so every source does not fire on the same second.
        jitter = random.uniform(0, collector.interval_seconds * 0.1)
        wait = max(
            collector.interval_seconds * backoff,
            self._retry_after.pop(collector.name, 0.0),
        )
        self._next_run[collector.name] = time.monotonic() + wait + jitter

    async def run_once(self, only: str | None = None) -> dict[str, tuple[int, int]]:
        """Run every due source once. Used by the loop and by /admin/collect."""
        results: dict[str, tuple[int, int]] = {}
        self.unchanged = set()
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
        self.last_cycle_at = now_utc().isoformat(timespec="seconds")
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
            await self._maybe_send_reminders()
            try:
                await asyncio.wait_for(
                    self._stopping.wait(), timeout=SCHEDULER_TICK_SECONDS
                )
            except asyncio.TimeoutError:
                continue

    async def _maybe_send_reminders(self) -> None:
        if time.monotonic() < self._next_reminder_check:
            return
        self._next_reminder_check = time.monotonic() + _REMINDER_EVERY_SECONDS
        try:
            self.reminders_sent += await asyncio.to_thread(send_deadline_reminders)
        except Exception:  # noqa: BLE001
            log.exception("deadline reminders failed")

    # -- introspection -----------------------------------------------------
    def status(self) -> dict:
        now = time.monotonic()
        return {
            "running": bool(self._task and not self._task.done()),
            "sources": len(REGISTRY),
            "last_cycle_at": self.last_cycle_at,
            "total_inserted_since_boot": self.total_inserted,
            "queue_pending": pipeline.pending,
            "batches_processed": pipeline.processed,
            "reminders_sent_since_boot": self.reminders_sent,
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
