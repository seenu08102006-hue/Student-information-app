"""Collector framework: polite HTTP, a shared item shape, and a registry."""
from __future__ import annotations

import asyncio
import logging
import time
from dataclasses import dataclass, field
from datetime import datetime, timezone
from urllib.parse import urlparse

import httpx

from ..core.config import HTTP_TIMEOUT, PER_HOST_DELAY, USER_AGENT

log = logging.getLogger("studentpulse.collect")


@dataclass
class RawItem:
    """One announcement as the source reported it, before classification."""

    title: str
    url: str
    summary: str = ""
    organizer: str = ""
    location: str = ""
    prize: str = ""
    deadline: str | None = None
    starts_at: str | None = None
    published_at: str | None = None
    external_id: str | None = None
    category_hint: str | None = None
    extra_text: str = field(default="", repr=False)
    # The official application page, only when the source states it.
    application_url: str = ""
    # For open datasets that list other organizers' events: what the listing
    # is, shown instead of a generic "not verified" reason.
    listing_note: str = ""
    # Category-specific facts the source states (see Event.details).
    details: dict = field(default_factory=dict)
    # Set by a collector whose own rule could not settle the category
    # (several rules matched): the item goes to the admin category check.
    category_doubt: str = ""

    def searchable(self) -> str:
        return " ".join(
            [self.title, self.summary, self.extra_text, self.organizer, self.location]
        )


class HostThrottle:
    """Keeps at least PER_HOST_DELAY seconds between hits on one host.

    Being a good citizen is not optional: a free tier server that hammers a
    site gets blocked, and the whole feed goes dark.
    """

    def __init__(self, delay: float = PER_HOST_DELAY) -> None:
        self._delay = delay
        self._last: dict[str, float] = {}
        self._locks: dict[str, asyncio.Lock] = {}

    async def wait(self, url: str) -> None:
        host = urlparse(url).netloc.lower()
        lock = self._locks.setdefault(host, asyncio.Lock())
        async with lock:
            elapsed = time.monotonic() - self._last.get(host, 0.0)
            if elapsed < self._delay:
                await asyncio.sleep(self._delay - elapsed)
            self._last[host] = time.monotonic()


_throttle = HostThrottle()


def make_client() -> httpx.AsyncClient:
    return httpx.AsyncClient(
        timeout=HTTP_TIMEOUT,
        follow_redirects=True,
        headers={
            "User-Agent": USER_AGENT,
            "Accept": "application/json, application/atom+xml, application/rss+xml, text/xml;q=0.9, */*;q=0.8",
            "Accept-Language": "en",
        },
    )


class NotModified(Exception):
    """The source answered 304: nothing changed since the last fetch."""


class RateLimited(Exception):
    """The source asked us to slow down (429/503), maybe with Retry-After."""

    def __init__(self, url: str, retry_after: float | None) -> None:
        super().__init__(f"{url} asked to retry after {retry_after}s")
        self.retry_after = retry_after


# Conditional-request validators per URL: (ETag, Last-Modified). Loaded from
# and saved to the database by the Supabase collection pass.
VALIDATORS: dict[str, tuple[str, str]] = {}
_MAX_RETRY_AFTER = 6 * 3600


def request_key(url: str, params=None) -> str:
    return str(httpx.URL(url, params=params))


def parse_retry_after(value: str | None, now: datetime | None = None) -> float | None:
    """Retry-After is seconds or an HTTP date. Capped at six hours."""
    if not value:
        return None
    value = value.strip()
    if value.isdigit():
        return float(min(int(value), _MAX_RETRY_AFTER))
    try:
        from email.utils import parsedate_to_datetime

        when = parsedate_to_datetime(value)
    except (TypeError, ValueError):
        return None
    if when is None:
        return None
    if when.tzinfo is None:
        when = when.replace(tzinfo=timezone.utc)
    seconds = (when - (now or datetime.now(timezone.utc))).total_seconds()
    return float(min(max(seconds, 0), _MAX_RETRY_AFTER))


async def polite_get(
    client: httpx.AsyncClient, url: str, *, conditional: bool = False, **kwargs
) -> httpx.Response:
    """GET with per-host pacing.

    conditional=True sends the stored ETag / Last-Modified and raises
    NotModified on a 304. Use it only for a source fetched in one request.
    """
    await _throttle.wait(url)
    key = request_key(url, kwargs.get("params"))
    headers = dict(kwargs.pop("headers", None) or {})
    if conditional and key in VALIDATORS:
        etag, modified = VALIDATORS[key]
        if etag:
            headers["If-None-Match"] = etag
        if modified:
            headers["If-Modified-Since"] = modified
    response = await client.get(url, headers=headers or None, **kwargs)
    if response.status_code == 304:
        raise NotModified(key)
    if response.status_code in (429, 503):
        raise RateLimited(key, parse_retry_after(response.headers.get("Retry-After")))
    response.raise_for_status()
    if conditional:
        etag = response.headers.get("ETag", "")
        modified = response.headers.get("Last-Modified", "")
        if etag or modified:
            VALIDATORS[key] = (etag[:256], modified[:64])
    return response


def iso(dt: datetime | None) -> str | None:
    if dt is None:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc).isoformat(timespec="seconds")


def epoch_to_iso(seconds: int | float | None) -> str | None:
    if not seconds:
        return None
    try:
        return iso(datetime.fromtimestamp(float(seconds), tz=timezone.utc))
    except (OverflowError, OSError, ValueError):
        return None


def struct_time_to_iso(parsed) -> str | None:
    """feedparser gives a time.struct_time in UTC."""
    if not parsed:
        return None
    try:
        return iso(datetime(*parsed[:6], tzinfo=timezone.utc))
    except (TypeError, ValueError):
        return None


class Collector:
    """Base class. Subclasses implement fetch() and declare an interval."""

    name: str = "collector"
    label: str = "Collector"
    # How often this source is worth checking. Announcement-heavy sources are
    # polled often; research feeds that update daily are not.
    interval_seconds: int = 900
    enabled: bool = True
    # Set when a source's terms require the operator to opt in explicitly.
    requires_review: bool = False
    # The source's own websites. An item is "verified" only when its link is
    # on one of these (see processing/verify.py).
    trusted_hosts: tuple[str, ...] = ()
    # Source registry facts (supabase/migrations/*_source_registry.sql).
    categories: tuple[str, ...] = ()
    source_type: str = "api"
    website_url: str = ""
    collection_tier: int = 3
    attribution: str = ""
    # True when the endpoint lists every open item (an employer's job board):
    # an item missing from a successful, non-empty fetch has closed.
    complete_listing: bool = False

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        raise NotImplementedError

    def registry_entry(self) -> dict:
        """This source as a row of public.sp_sources."""
        endpoint = getattr(self, "URL", "") or getattr(self, "url", "")
        hint = getattr(self, "category_hint", None)
        categories = list(self.categories or ((hint,) if hint else ()))
        website = self.website_url or (
            f"https://{self.trusted_hosts[0]}" if self.trusted_hosts else ""
        )
        return {
            "id": self.name,
            "name": self.label,
            "website_url": website,
            "source_type": self.source_type,
            "categories": categories,
            "endpoint_url": endpoint if endpoint.startswith("https://") else "",
            "trusted_hosts": list(self.trusted_hosts),
            "collection_tier": self.collection_tier,
            "min_interval_seconds": max(15, int(self.interval_seconds)),
            "attribution": self.attribution,
            "complete_listing": self.complete_listing,
        }


REGISTRY: list[Collector] = []


def register(collector):
    """Register a collector.

    Accepts either an instance or a class, so it works as a plain call and as
    a @register class decorator. A class is instantiated first: registering the
    class itself would leave fetch() unbound, and the client argument would
    land in `self`.
    """
    if isinstance(collector, type):
        REGISTRY.append(collector())
    else:
        REGISTRY.append(collector)
    return collector
