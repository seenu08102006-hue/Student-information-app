"""Event processing queue between collection and storage.

Collectors only fetch. Each fetched batch goes onto a bounded queue, and a
small pool of workers does the slow part: classify, verify, store, notify.

- A slow database write never stalls fetching from other sources.
- The queue is bounded, so if processing falls behind, fetching waits
  (backpressure) instead of piling up memory.
- In-process asyncio queue: no Redis, nothing to pay for or run. When the
  system grows to several servers, replace this class with Redis Streams;
  the scheduler only calls submit() and would not change.
"""
from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass, field
from datetime import datetime

from ..collectors.base import RawItem
from ..processing.ingest import close_missing, has_succeeded_before, ingest_items, record_run
from .notify import plan_new, plan_watches
from .push import notify_new_events

log = logging.getLogger("studentpulse.pipeline")


@dataclass
class Batch:
    source: str
    items: list[RawItem]
    trusted_hosts: tuple[str, ...]
    started_at: datetime
    done: asyncio.Future = field(repr=False, default=None)  # (found, inserted)
    complete_listing: bool = False


def process_batch(batch: Batch) -> tuple[int, int]:
    """Blocking work for one batch. Runs in a worker thread."""
    warmed_up = has_succeeded_before(batch.source)
    found, new_ids = ingest_items(batch.source, batch.items, batch.trusted_hosts)
    record_run(batch.source, batch.started_at, found, len(new_ids))
    # Only a successful fetch that returned items may close missing ones:
    # an empty or failed response must never close a whole category.
    if batch.complete_listing and found > 0:
        close_missing(batch.source, batch.started_at)
    # Never notify about a source's first fill of an empty table, except to
    # students who asked to hear when an empty category gets items.
    if new_ids:
        plan_watches(new_ids)
    if new_ids and warmed_up:
        notify_new_events(new_ids)
        plan_new(new_ids)
    return found, len(new_ids)


class Pipeline:
    def __init__(self, workers: int = 2, max_pending: int = 32) -> None:
        self._workers_wanted = workers
        self._queue: asyncio.Queue[Batch] | None = None
        self._max_pending = max_pending
        self._tasks: list[asyncio.Task] = []
        self.processed = 0

    def start(self) -> None:
        if self._tasks:
            return
        self._queue = asyncio.Queue(maxsize=self._max_pending)
        self._tasks = [
            asyncio.create_task(self._worker(i), name=f"pipeline-worker-{i}")
            for i in range(self._workers_wanted)
        ]

    async def stop(self) -> None:
        for task in self._tasks:
            task.cancel()
        for task in self._tasks:
            try:
                await task
            except (asyncio.CancelledError, Exception):  # noqa: BLE001
                pass
        self._tasks = []

    @property
    def pending(self) -> int:
        return self._queue.qsize() if self._queue else 0

    async def submit(self, batch: Batch) -> tuple[int, int]:
        """Queue a batch and wait for its result."""
        if not self._tasks:
            self.start()
        batch.done = asyncio.get_running_loop().create_future()
        await self._queue.put(batch)  # waits here when the queue is full
        return await batch.done

    async def _worker(self, index: int) -> None:
        while True:
            batch = await self._queue.get()
            try:
                result = await asyncio.to_thread(process_batch, batch)
                if not batch.done.done():
                    batch.done.set_result(result)
                self.processed += 1
            except Exception as exc:  # noqa: BLE001 - one bad batch must not kill the worker
                log.exception("batch from %s failed", batch.source)
                if not batch.done.done():
                    batch.done.set_exception(exc)
            finally:
                self._queue.task_done()


pipeline = Pipeline()
