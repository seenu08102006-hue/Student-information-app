"""Concrete collectors.

Every source here is a documented public endpoint that needs no API key and no
scraping of a login-protected page. Anything whose terms require a signed
agreement is left out on purpose; add those only once you have permission.
"""
from __future__ import annotations

import html
import json
import logging
import re
from pathlib import Path

import feedparser
import httpx

from urllib.parse import urlparse

from ..core.config import BASE_DIR
from ..processing.extract import date_range_end
from ..processing.verify import registrable_domain
from .base import (
    REGISTRY,
    Collector,
    RawItem,
    epoch_to_iso,
    polite_get,
    register,
    struct_time_to_iso,
)

log = logging.getLogger("studentpulse.collect")

_TAGS = re.compile(r"<[^>]+>")


def strip_html(value: str | None) -> str:
    if not value:
        return ""
    return html.unescape(_TAGS.sub(" ", value)).replace("\xa0", " ").strip()


def squeeze(value: str, limit: int = 600) -> str:
    value = re.sub(r"\s+", " ", value).strip()
    return value[: limit - 1] + "…" if len(value) > limit else value


# --------------------------------------------------------------------------
# Devpost - public hackathon listing API used by their own front end.
# --------------------------------------------------------------------------
@register
class DevpostCollector(Collector):
    name = "devpost"
    trusted_hosts = ("devpost.com",)
    categories = ("hackathon",)
    website_url = "https://devpost.com/hackathons"
    label = "Devpost hackathons"
    interval_seconds = 600
    URL = "https://devpost.com/api/hackathons"

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        items: list[RawItem] = []
        for page in (1, 2):
            response = await polite_get(
                client, self.URL, params={"page": page, "status[]": "open"}
            )
            payload = response.json()
            for entry in payload.get("hackathons", []):
                url = entry.get("url") or ""
                title = strip_html(entry.get("title"))
                if not url or not title:
                    continue
                if url.startswith("//"):
                    url = "https:" + url
                themes = [
                    strip_html(t.get("name"))
                    for t in entry.get("themes", [])
                    if isinstance(t, dict)
                ]
                location = ""
                displayed = entry.get("displayed_location")
                if isinstance(displayed, dict):
                    location = strip_html(displayed.get("location"))
                dates = strip_html(entry.get("submission_period_dates"))
                # Devpost wraps the symbol and the number in separate spans,
                # which strip to "$ 25,000". Close the gap.
                prize = re.sub(r"^\$\s+", "$", strip_html(entry.get("prize_amount")))
                if prize in {"$0", "0"}:
                    prize = ""
                elif prize and not prize.startswith("$"):
                    prize = f"${prize}"
                summary_bits = [b for b in (dates, ", ".join(themes)) if b]
                items.append(
                    RawItem(
                        title=title,
                        url=url,
                        summary=squeeze(" — ".join(summary_bits)),
                        organizer=strip_html(entry.get("organization_name")),
                        location=location,
                        prize=prize,
                        external_id=str(entry.get("id") or ""),
                        category_hint="hackathon",
                        # "Nov 17, 2026 - Jan 12, 2027": entries close on the last date.
                        deadline=(end.isoformat() if (end := date_range_end(dates)) else None),
                        extra_text=" ".join(themes + [dates]),
                        details={
                            "themes": themes,
                            "registrations": entry.get("registrations_count"),
                            "invite_only": bool(entry.get("invite_only")),
                            "submission_period": dates,
                        },
                    )
                )
        return items


# --------------------------------------------------------------------------
# Codeforces - officially documented, key-free API.
# --------------------------------------------------------------------------
@register
class CodeforcesCollector(Collector):
    name = "codeforces"
    trusted_hosts = ("codeforces.com",)
    categories = ("contest",)
    website_url = "https://codeforces.com/contests"
    label = "Codeforces contests"
    interval_seconds = 900
    URL = "https://codeforces.com/api/contest.list"

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        response = await polite_get(client, self.URL, conditional=True, params={"gym": "false"})
        payload = response.json()
        if payload.get("status") != "OK":
            raise RuntimeError(f"codeforces returned {payload.get('comment')}")
        items: list[RawItem] = []
        for entry in payload.get("result", []):
            # "BEFORE" means the contest has not started: still joinable.
            if entry.get("phase") != "BEFORE":
                continue
            contest_id = entry.get("id")
            name = strip_html(entry.get("name"))
            if not contest_id or not name:
                continue
            duration = entry.get("durationSeconds") or 0
            hours = duration // 3600
            minutes = (duration % 3600) // 60
            length = f"{hours}h {minutes:02d}m" if duration else ""
            summary = " — ".join(
                b for b in (strip_html(entry.get("type")), length) if b
            )
            items.append(
                RawItem(
                    title=name,
                    url=f"https://codeforces.com/contest/{contest_id}",
                    summary=squeeze(f"Competitive programming contest. {summary}"),
                    organizer="Codeforces",
                    location="Online",
                    starts_at=epoch_to_iso(entry.get("startTimeSeconds")),
                    external_id=str(contest_id),
                    category_hint="contest",
                    extra_text="competitive programming algorithms data structures",
                    details={
                        "duration_minutes": duration // 60 if duration else None,
                        "format": strip_html(entry.get("type")),
                        "division": (m.group(0) if (m := re.search(r"Div\. ?\d(?: \+ ?Div\. ?\d)?", name)) else ""),
                    },
                )
            )
        return items


# --------------------------------------------------------------------------
# HackerEarth - public events endpoint (no key, serves their own widget).
# --------------------------------------------------------------------------
@register
class HackerEarthCollector(Collector):
    name = "hackerearth"
    trusted_hosts = ("hackerearth.com",)
    categories = ("hackathon", "contest")
    website_url = "https://www.hackerearth.com/challenges/"
    label = "HackerEarth challenges"
    interval_seconds = 900
    URL = "https://www.hackerearth.com/chrome-extension/events/"

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        response = await polite_get(client, self.URL, conditional=True)
        payload = response.json()
        entries = payload.get("response") if isinstance(payload, dict) else payload
        if not isinstance(entries, list):
            return []
        items: list[RawItem] = []
        for entry in entries:
            if not isinstance(entry, dict):
                continue
            title = strip_html(entry.get("title"))
            url = entry.get("url") or ""
            if not title or not url:
                continue
            challenge_type = strip_html(entry.get("challenge_type") or entry.get("type"))
            hint = "hackathon" if "hack" in challenge_type.lower() else "contest"
            items.append(
                RawItem(
                    title=title,
                    url=url,
                    summary=squeeze(
                        strip_html(entry.get("description")) or f"{challenge_type} on HackerEarth."
                    ),
                    organizer=strip_html(entry.get("company_name")) or "HackerEarth",
                    location="Online",
                    starts_at=strip_html(entry.get("start_utc_tz")) or None,
                    deadline=strip_html(entry.get("end_utc_tz")) or None,
                    external_id=str(entry.get("id") or url),
                    category_hint=hint,
                    extra_text=challenge_type + " programming coding challenge",
                    details={"challenge_type": challenge_type},
                )
            )
        return items


# --------------------------------------------------------------------------
# arXiv - the official API, explicitly provided for programmatic access.
# --------------------------------------------------------------------------
class ArxivCollector(Collector):
    interval_seconds = 3600
    URL = "https://export.arxiv.org/api/query"
    trusted_hosts = ("arxiv.org",)
    categories = ("research",)
    website_url = "https://arxiv.org"
    attribution = "Thank you to arXiv for use of its open access interoperability."

    def __init__(self, category: str, domain_text: str) -> None:
        self.category = category
        self.domain_text = domain_text
        self.name = f"arxiv_{category.replace('.', '_').lower()}"
        self.label = f"arXiv {category}"

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        response = await polite_get(
            client,
            self.URL,
            conditional=True,
            params={
                "search_query": f"cat:{self.category}",
                "sortBy": "submittedDate",
                "sortOrder": "descending",
                "max_results": 25,
            },
        )
        parsed = feedparser.parse(response.text)
        items: list[RawItem] = []
        for entry in parsed.entries:
            title = strip_html(getattr(entry, "title", ""))
            link = getattr(entry, "link", "")
            if not title or not link:
                continue
            # arXiv serves every page over HTTPS; its feed still says http.
            if link.startswith("http://"):
                link = "https://" + link[len("http://"):]
            authors = ", ".join(
                strip_html(a.get("name", "")) for a in getattr(entry, "authors", [])[:4]
            )
            pdf = next(
                (link.get("href", "") for link in getattr(entry, "links", [])
                 if link.get("type") == "application/pdf" or link.get("title") == "pdf"),
                "",
            )
            if pdf.startswith("http://"):
                pdf = "https://" + pdf[len("http://"):]
            items.append(
                RawItem(
                    title=title,
                    url=link,
                    summary=squeeze(strip_html(getattr(entry, "summary", "")), 700),
                    organizer=authors or "arXiv",
                    published_at=struct_time_to_iso(
                        getattr(entry, "published_parsed", None)
                    ),
                    external_id=getattr(entry, "id", link),
                    category_hint="research",
                    extra_text=f"{self.domain_text} research paper preprint arxiv",
                    details={
                        "authors": [strip_html(x.get("name", "")) for x in getattr(entry, "authors", [])[:20]],
                        "primary_category": self.category,
                        "pdf_url": pdf if pdf.startswith("https://arxiv.org/") else "",
                        "doi": getattr(entry, "arxiv_doi", "") or "",
                        "journal": strip_html(getattr(entry, "arxiv_journal_ref", "") or ""),
                    },
                )
            )
        return items


for _cat, _text in [
    ("cs.AI", "artificial intelligence machine learning"),
    ("cs.LG", "machine learning deep learning"),
    ("cs.CV", "computer vision"),
    ("cs.CL", "natural language processing nlp"),
    ("cs.CR", "cybersecurity cryptography"),
    ("cs.RO", "robotics"),
    ("eess.SP", "signal processing electronics communication"),
    ("q-bio.GN", "genomics biotechnology bioinformatics"),
]:
    register(ArxivCollector(_cat, _text))


# --------------------------------------------------------------------------
# Generic RSS - everything else the operator wants to watch.
# --------------------------------------------------------------------------
class RssCollector(Collector):
    def __init__(
        self,
        name: str,
        label: str,
        url: str,
        category_hint: str | None = None,
        domain_text: str = "",
        interval_seconds: int = 1800,
        extra_trusted_hosts: tuple[str, ...] = (),
    ) -> None:
        self.name = name
        # The feed's own site, plus any aliases the source also publishes on
        # (a blog served from blog.example.com but fed from example.blog).
        self.trusted_hosts = (
            registrable_domain(urlparse(url).hostname or ""),
            *extra_trusted_hosts,
        )
        self.label = label
        self.url = url
        self.category_hint = category_hint
        self.domain_text = domain_text
        self.interval_seconds = interval_seconds
        self.source_type = "rss"
        self.categories = (category_hint,) if category_hint else ("news",)
        self.website_url = f"https://{urlparse(url).hostname}" if url.startswith("https://") else ""

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        response = await polite_get(client, self.url, conditional=True)
        return self.parse(response.text)

    def parse(self, text: str) -> list[RawItem]:
        """Feed XML to items. Also used for content a WebSub hub pushes."""
        parsed = feedparser.parse(text)
        items: list[RawItem] = []
        for entry in parsed.entries[:40]:
            title = strip_html(getattr(entry, "title", ""))
            link = getattr(entry, "link", "")
            if not title or not link:
                continue
            items.append(
                RawItem(
                    title=title,
                    url=link,
                    summary=squeeze(
                        strip_html(
                            getattr(entry, "summary", "")
                            or getattr(entry, "description", "")
                        )
                    ),
                    organizer=strip_html(parsed.feed.get("title", self.label)),
                    published_at=struct_time_to_iso(
                        getattr(entry, "published_parsed", None)
                        or getattr(entry, "updated_parsed", None)
                    ),
                    external_id=getattr(entry, "id", link),
                    category_hint=self.category_hint,
                    extra_text=self.domain_text,
                )
            )
        return items


# --------------------------------------------------------------------------
# Employer job boards - public, employer-published job board APIs (Greenhouse
# Job Board API, Lever Postings API). Only internships are kept; every item
# links to the employer's own posting, where students apply.
# --------------------------------------------------------------------------
_INTERN = re.compile(r"\bintern(s|ship|ships)?\b|\btrainee\b|\bapprentice(ship)?\b|\bco-?op\b", re.I)


def is_internship(*texts: str) -> bool:
    return any(_INTERN.search(t or "") for t in texts)


class GreenhouseCollector(Collector):
    source_type = "api"
    complete_listing = True
    categories = ("internship",)
    collection_tier = 3
    interval_seconds = 3600

    def __init__(self, board: str, company: str, domain: str = "") -> None:
        self.board = board
        self.company = company
        self.name = f"greenhouse_{board}"
        self.label = f"{company} internships (Greenhouse)"
        self.URL = f"https://boards-api.greenhouse.io/v1/boards/{board}/jobs"
        self.website_url = f"https://job-boards.greenhouse.io/{board}"
        # Postings live on Greenhouse's hosted boards or the employer's site.
        self.trusted_hosts = ("greenhouse.io", domain) if domain else ("greenhouse.io",)

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        response = await polite_get(client, self.URL, conditional=True)
        items: list[RawItem] = []
        for job in response.json().get("jobs", []):
            title = strip_html(job.get("title"))
            url = job.get("absolute_url") or ""
            if not title or not url.startswith("https://") or not is_internship(title):
                continue
            location = strip_html((job.get("location") or {}).get("name", ""))
            items.append(
                RawItem(
                    title=title,
                    url=url,
                    summary=f"{self.company} internship. Location: {location or 'not specified'}.",
                    organizer=self.company,
                    location=location,
                    # first_published is the employer's own publication time;
                    # updated_at is not, so it is never shown as one.
                    published_at=job.get("first_published"),
                    external_id=f"{self.board}:{job.get('id')}",
                    category_hint="internship",
                    extra_text=f"internship {title} {location}",
                )
            )
        return items


class LeverCollector(Collector):
    source_type = "api"
    complete_listing = True
    categories = ("internship",)
    collection_tier = 3
    interval_seconds = 3600

    def __init__(self, company_id: str, company: str) -> None:
        self.company_id = company_id
        self.company = company
        self.name = f"lever_{company_id}"
        self.label = f"{company} internships (Lever)"
        self.URL = f"https://api.lever.co/v0/postings/{company_id}"
        self.website_url = f"https://jobs.lever.co/{company_id}"
        self.trusted_hosts = ("lever.co",)

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        response = await polite_get(client, self.URL, conditional=True, params={"mode": "json"})
        items: list[RawItem] = []
        for job in response.json():
            title = strip_html(job.get("text"))
            url = job.get("hostedUrl") or ""
            categories = job.get("categories") or {}
            commitment = categories.get("commitment") or ""
            if not title or not url.startswith("https://") or not is_internship(title, commitment):
                continue
            location = strip_html(categories.get("location") or "")
            items.append(
                RawItem(
                    title=title,
                    url=url,
                    summary=squeeze(strip_html(job.get("descriptionPlain") or ""), 600),
                    organizer=self.company,
                    location=location,
                    published_at=epoch_to_iso((job.get("createdAt") or 0) / 1000),
                    external_id=f"{self.company_id}:{job.get('id')}",
                    application_url=job.get("applyUrl") or "",
                    details={
                        "team": strip_html(categories.get("team") or ""),
                        "department": strip_html(categories.get("department") or ""),
                        "commitment": strip_html(commitment),
                        "work_mode": strip_html(job.get("workplaceType") or ""),
                    },
                    category_hint="internship",
                    extra_text=f"internship {title} {categories.get('team') or ''} {location}",
                )
            )
        return items


# Boards checked live on 2026-12-22 to exist and to list internship roles.
GREENHOUSE_BOARDS = [
    ("rubrik", "Rubrik", "rubrik.com"), ("stripe", "Stripe", "stripe.com"),
    ("databricks", "Databricks", "databricks.com"), ("cloudflare", "Cloudflare", ""),
    ("figma", "Figma", ""), ("coinbase", "Coinbase", "coinbase.com"),
    ("robinhood", "Robinhood", ""), ("airbnb", "Airbnb", "airbnb.com"),
    ("mongodb", "MongoDB", "mongodb.com"), ("datadog", "Datadog", "datadoghq.com"),
    ("scaleai", "Scale AI", ""),
]
LEVER_COMPANIES = [("paytm", "Paytm"), ("zeta", "Zeta"), ("palantir", "Palantir")]

for _board, _company, _domain in GREENHOUSE_BOARDS:
    register(GreenhouseCollector(_board, _company, _domain))
for _company_id, _company in LEVER_COMPANIES:
    register(LeverCollector(_company_id, _company))


class AshbyCollector(Collector):
    """Ashby Job Postings API (public, employer-published). Internships only."""

    source_type = "api"
    categories = ("internship",)
    collection_tier = 3
    interval_seconds = 3600
    complete_listing = True

    def __init__(self, org: str, company: str) -> None:
        self.org = org
        self.company = company
        self.name = f"ashby_{org}"
        self.label = f"{company} internships (Ashby)"
        self.URL = f"https://api.ashbyhq.com/posting-api/job-board/{org}"
        self.website_url = f"https://jobs.ashbyhq.com/{org}"
        self.trusted_hosts = ("ashbyhq.com",)

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        response = await polite_get(client, self.URL, conditional=True, params={"includeCompensation": "true"})
        items: list[RawItem] = []
        for job in response.json().get("jobs", []):
            title = strip_html(job.get("title"))
            url = job.get("jobUrl") or ""
            kind = job.get("employmentType") or ""
            if not title or not url.startswith("https://") or not is_internship(title, kind if kind == "Intern" else ""):
                continue
            location = strip_html(job.get("location") or "")
            items.append(
                RawItem(
                    title=title,
                    url=url,
                    summary=squeeze(strip_html(job.get("descriptionPlain") or ""), 600),
                    organizer=self.company,
                    location=("Remote" if job.get("isRemote") and not location else location),
                    published_at=job.get("publishedAt"),
                    external_id=f"{self.org}:{job.get('id')}",
                    category_hint="internship",
                    application_url=job.get("applyUrl") or "",
                    details={
                        "department": strip_html(job.get("department") or ""),
                        "team": strip_html(job.get("team") or ""),
                        "work_mode": "remote" if job.get("isRemote") else "",
                        # Only when the employer publishes it.
                        "stipend": strip_html(((job.get("compensation") or {}).get("compensationTierSummary")) or ""),
                    },
                    extra_text=f"internship {title} {job.get('department') or ''} {job.get('team') or ''} {location}"
                    + (" remote online" if job.get("isRemote") else ""),
                )
            )
        return items


class SmartRecruitersCollector(Collector):
    """SmartRecruiters Posting API (public, employer-published). Internships only."""

    source_type = "api"
    categories = ("internship",)
    collection_tier = 3
    interval_seconds = 3600
    complete_listing = True

    def __init__(self, company_id: str, company: str) -> None:
        self.company_id = company_id
        self.company = company
        self.name = f"smartrecruiters_{company_id.lower()}"
        self.label = f"{company} internships (SmartRecruiters)"
        self.URL = f"https://api.smartrecruiters.com/v1/companies/{company_id}/postings"
        self.website_url = f"https://jobs.smartrecruiters.com/{company_id}"
        self.trusted_hosts = ("smartrecruiters.com",)

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        items: list[RawItem] = []
        offset = 0
        # Paged; "intern" narrows the listing, the title check confirms it.
        while offset < 500:
            response = await polite_get(client, self.URL, params={"q": "intern", "limit": 100, "offset": offset})
            page = response.json()
            postings = page.get("content", [])
            for job in postings:
                title = strip_html(job.get("name"))
                kind = ((job.get("typeOfEmployment") or {}).get("label") or "")
                if not title or not is_internship(title, kind):
                    continue
                where = job.get("location") or {}
                location = ", ".join(x for x in (where.get("city"), (where.get("country") or "").upper()) if x)
                items.append(
                    RawItem(
                        title=title,
                        url=f"https://jobs.smartrecruiters.com/{self.company_id}/{job.get('id')}",
                        summary=f"{self.company} internship. Location: {location or 'not specified'}.",
                        organizer=self.company,
                        location=("Remote" if where.get("remote") else location),
                        published_at=job.get("releasedDate"),
                        external_id=f"{self.company_id}:{job.get('id')}",
                        category_hint="internship",
                        details={"employment_type": kind, "work_mode": "remote" if where.get("remote") else ""},
                        extra_text=f"internship {title} {location}" + (" remote online" if where.get("remote") else ""),
                    )
                )
            offset += len(postings)
            if not postings or offset >= int(page.get("totalFound") or 0):
                break
        return items


ASHBY_BOARDS = [("notion", "Notion"), ("ramp", "Ramp"), ("perplexity", "Perplexity"), ("replit", "Replit")]
for _org, _company in ASHBY_BOARDS:
    register(AshbyCollector(_org, _company))


# --------------------------------------------------------------------------
# Open conference datasets (MIT licensed). They list other organizers'
# conferences, so items are never "verified": the link goes to the
# conference's own site and the listing says where it came from.
# --------------------------------------------------------------------------
_TZ_FIXED = re.compile(r"^UTC\s*([+-])?\s*(\d{1,2})?$")


def deadline_in_utc(value, zone: str | None):
    """'2027-01-10 23:59:59' in 'AoE' / 'UTC-7' / 'PT' -> aware UTC datetime."""
    from datetime import datetime, timedelta, timezone as tz

    text = str(value or "").strip()
    try:
        local = datetime.strptime(text[:19], "%Y-%m-%d %H:%M:%S")
    except ValueError:
        try:
            local = datetime.strptime(text[:10], "%Y-%m-%d").replace(hour=23, minute=59, second=59)
        except ValueError:
            return None
    zone = (zone or "UTC").strip()
    if zone.upper() == "AOE":
        return (local + timedelta(hours=12)).replace(tzinfo=tz.utc)
    if zone.upper() in ("PT", "PST", "PDT"):
        try:
            from zoneinfo import ZoneInfo

            return local.replace(tzinfo=ZoneInfo("America/Los_Angeles")).astimezone(tz.utc)
        except Exception:  # noqa: BLE001 - no tz database: standard time
            return (local + timedelta(hours=8)).replace(tzinfo=tz.utc)
    match = _TZ_FIXED.match(zone.upper())
    if not match:
        return None
    sign, hours = match.group(1) or "+", int(match.group(2) or 0)
    offset = timedelta(hours=hours if sign == "+" else -hours)
    return (local - offset).replace(tzinfo=tz.utc)


def _tar_members(archive: bytes, wanted, max_size: int = 2_000_000):
    """(path, bytes) for small regular files the predicate wants. Nothing is
    written to disk, so paths in the archive cannot escape anywhere."""
    import io
    import tarfile

    with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
        for member in tar:
            if member.isfile() and member.size <= max_size and wanted(member.name):
                handle = tar.extractfile(member)
                if handle is not None:
                    yield member.name, handle.read()


class CcfDeadlinesCollector(Collector):
    name = "ccf_deadlines"
    label = "Conference calls for papers (ccf-deadlines)"
    URL = "https://codeload.github.com/ccfddl/ccf-deadlines/tar.gz/refs/heads/main"
    website_url = "https://github.com/ccfddl/ccf-deadlines"
    categories = ("conference",)
    collection_tier = 4
    interval_seconds = 86400
    attribution = "Conference data from ccf-deadlines (github.com/ccfddl/ccf-deadlines), MIT License."
    trusted_hosts = ()
    FIELDS = {
        "AI": "artificial intelligence machine learning", "CG": "computer graphics multimedia design",
        "CT": "theory of computing algorithms computer science", "DB": "databases data mining data science",
        "DS": "computer architecture parallel distributed systems cloud", "HI": "human computer interaction design",
        "MX": "interdisciplinary research", "NW": "computer networks", "SC": "security cryptography cybersecurity",
        "SE": "software engineering programming languages",
    }
    NOTE = "Listed by the open ccf-deadlines dataset; the link goes to the conference's own site"
    FIELD_LABELS = {
        "AI": "Artificial intelligence", "CG": "Graphics and multimedia", "CT": "Theory of computing",
        "DB": "Databases and data mining", "DS": "Architecture and distributed systems",
        "HI": "Human-computer interaction", "MX": "Interdisciplinary", "NW": "Computer networks",
        "SC": "Security", "SE": "Software engineering",
    }

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        response = await polite_get(client, self.URL, conditional=True)
        return self.parse(response.content)

    def parse(self, archive: bytes, now=None) -> list[RawItem]:
        import yaml
        from datetime import datetime, timezone as tz

        now = now or datetime.now(tz.utc)
        items: list[RawItem] = []
        for _, raw in _tar_members(
            archive, lambda n: "/conference/" in n and n.endswith(".yml") and not n.endswith("types.yml"), 200_000
        ):
            try:
                series = yaml.safe_load(raw) or []
            except yaml.YAMLError:
                continue
            for conf in series if isinstance(series, list) else []:
                if not isinstance(conf, dict):
                    continue
                for edition in conf.get("confs") or []:
                    link = str(edition.get("link") or "")
                    if not link.startswith("https://"):
                        continue
                    zone = str(edition.get("timezone") or "UTC")
                    deadlines = [deadline_in_utc(t.get("deadline"), zone) for t in edition.get("timeline") or [] if isinstance(t, dict)]
                    future = sorted(d for d in deadlines if d and d > now)
                    if not future:
                        continue
                    title = f"{conf.get('title')} {edition.get('year')}: call for papers"
                    place = str(edition.get("place") or "")
                    date = str(edition.get("date") or "")
                    items.append(
                        RawItem(
                            title=title,
                            url=link,
                            summary=squeeze(
                                f"{conf.get('description') or conf.get('title')}. Paper submission deadline "
                                f"{future[0]:%d %b %Y %H:%M} UTC (stated in {zone}). Conference: {date}"
                                f"{', ' + place if place else ''}."
                            ),
                            organizer=str(conf.get("description") or conf.get("title") or ""),
                            location=place,
                            deadline=future[0].isoformat(),
                            external_id=str(edition.get("id") or title),
                            category_hint="conference",
                            extra_text=f"{self.FIELDS.get(str(conf.get('sub')), '')} conference call for papers research",
                            listing_note=self.NOTE,
                            details={
                                "field": self.FIELD_LABELS.get(str(conf.get("sub")), ""),
                                "ranking": ", ".join(
                                    f"{k.upper()} {v}" for k, v in (conf.get("rank") or {}).items()
                                    if v and str(v).upper() not in ("N", "NONE")
                                ),
                                "conference_dates": date,
                                "abstract_deadline": next(
                                    (a.isoformat() for t in edition.get("timeline") or [] if isinstance(t, dict)
                                     and (a := deadline_in_utc(t.get("abstract_deadline"), zone)) and a > now), ""),
                            },
                        )
                    )
        return items


class ConfsTechCollector(Collector):
    name = "confs_tech"
    label = "Developer conferences (confs.tech)"
    URL = "https://codeload.github.com/tech-conferences/conference-data/tar.gz/refs/heads/main"
    website_url = "https://confs.tech"
    categories = ("conference",)
    collection_tier = 4
    interval_seconds = 86400
    attribution = "Conference data from confs.tech (github.com/tech-conferences/conference-data), MIT License."
    trusted_hosts = ()
    NOTE = "Listed by the open confs.tech dataset; the link goes to the conference's own site"
    TOPICS = {
        "javascript": "web development javascript", "typescript": "web development", "php": "web development",
        "css": "web development design", "graphql": "web development apis", "python": "python software",
        "golang": "software programming", "java": "software java", "kotlin": "android mobile kotlin",
        "android": "android mobile app development", "ios": "ios mobile app development",
        "dotnet": "software development", "rust": "software programming", "data": "data science machine learning",
        "devops": "devops cloud computing", "sre": "devops cloud", "networking": "computer networks cloud",
        "security": "cybersecurity security", "ux": "ux design ui", "accessibility": "ux design accessibility",
        "product": "product management", "leadership": "management leadership",
        "iot": "internet of things electronics embedded", "opensource": "open source software",
        "testing": "software testing", "api": "software apis", "general": "software technology",
    }

    async def fetch(self, client: httpx.AsyncClient) -> list[RawItem]:
        response = await polite_get(client, self.URL, conditional=True)
        return self.parse(response.content)

    def parse(self, archive: bytes, now=None) -> list[RawItem]:
        from datetime import date, datetime, timezone as tz

        now = now or datetime.now(tz.utc)
        years = {str(now.year), str(now.year + 1)}
        pattern = re.compile(r"/conferences/(\d{4})/([a-z0-9-]+)\.json$")
        items: list[RawItem] = []
        # One conference is often listed under several topics: keep one item
        # and gather its topics, so a refresh does not flip between them.
        seen: dict[str, RawItem] = {}
        for path, raw in _tar_members(archive, lambda n: bool(pattern.search(n)), 2_000_000):
            year, topic = pattern.search(path).groups()
            if year not in years:
                continue
            try:
                conferences = json.loads(raw)
            except ValueError:
                continue
            for conf in conferences if isinstance(conferences, list) else []:
                url = str(conf.get("url") or "")
                try:
                    end = date.fromisoformat(str(conf.get("endDate") or conf.get("startDate")))
                    start = date.fromisoformat(str(conf.get("startDate")))
                except ValueError:
                    continue
                online = bool(conf.get("online"))
                country = str(conf.get("country") or "")
                # Students in India can attend these: online, or held in India.
                if not url.startswith("https://") or end < now.date() or not (online or country.lower() == "india"):
                    continue
                key = f"{year}:{conf.get('name')}"
                if key in seen:
                    earlier = seen[key]
                    if topic not in earlier.details["topics"]:
                        earlier.details["topics"].append(topic)
                        earlier.extra_text += f" {self.TOPICS.get(topic, '')}"
                    continue
                city = str(conf.get("city") or "")
                where = "Online" if online and not city else ", ".join(x for x in (city, country) if x)
                # A call for talks is only worth showing while it is open.
                cfp = str(conf.get("cfpEndDate") or "")
                if cfp[:10] < now.date().isoformat():
                    cfp = ""
                items.append(
                    RawItem(
                        title=str(conf.get("name") or "").strip(),
                        url=url,
                        summary=squeeze(
                            f"{conf.get('name')}: {start:%d %b %Y}"
                            f"{'' if end == start else f' to {end:%d %b %Y}'}, {where}."
                            + (f" Talk proposals close {cfp}." if cfp else "")
                        ),
                        organizer=str(conf.get("name") or ""),
                        location=where,
                        starts_at=f"{start.isoformat()}T00:00:00+00:00",
                        external_id=f"{year}:{conf.get('name')}",
                        category_hint="conference",
                        extra_text=f"{self.TOPICS.get(topic, '')} conference" + (" online" if online else ""),
                        listing_note=self.NOTE,
                        details={
                            "topics": [topic],
                            "online": online,
                            "dates": f"{start.isoformat()} to {end.isoformat()}",
                            "cfp_url": str(conf.get("cfpUrl") or "") if cfp and str(conf.get("cfpUrl") or "").startswith("https://") else "",
                            "cfp_closes": cfp,
                        },
                    )
                )
                seen[key] = items[-1]
        return items


register(CcfDeadlinesCollector())
register(ConfsTechCollector())


# --------------------------------------------------------------------------
# AICTE notices: the official RSS feed, keeping only notices that are plainly
# student opportunities. Institutional notices (approvals, norms, scheme
# proposals) are dropped, not filed as news.
# --------------------------------------------------------------------------
_AICTE_KINDS = [
    ("quiz", re.compile(r"\bquiz|olympiad", re.I)),
    ("scholarship", re.compile(r"scholarship|fellowship", re.I)),
    ("internship", re.compile(r"internship", re.I)),
    ("hackathon", re.compile(r"hackathon|ideathon|innovation challenge", re.I)),
    ("contest", re.compile(r"\bcompetition|\bcontest", re.I)),
    ("workshop", re.compile(r"\bworkshop|bootcamp|webinar", re.I)),
]
_AICTE_SKIP = re.compile(
    r"faculty development|\bFDP\b|approval|norms|compliance|proposals under|institutions? running"
    r"|magazine|newsletter|bulletin",
    re.I,
)


class AicteNoticesCollector(RssCollector):
    def __init__(self) -> None:
        super().__init__(
            name="aicte_notices",
            label="AICTE notices for students",
            url="https://aicte.gov.in/rss.xml",
            category_hint=None,
            domain_text="engineering technical education students india",
            interval_seconds=3600,
        )
        self.categories = tuple(kind for kind, _ in _AICTE_KINDS)

    def parse(self, text: str) -> list[RawItem]:
        from datetime import datetime

        kept: list[RawItem] = []
        for item in super().parse(text):
            if _AICTE_SKIP.search(item.title):
                continue
            # The feed's description is the site's page furniture (author,
            # "Select Bulletin Category ...", "Show on Home Page No"): its
            # filing label is not reliable (the monthly magazine is filed as
            # "competition"), so only the notice's own title decides the kind,
            # and the summary states just what is certain.
            kinds = [k for k, rule in _AICTE_KINDS if rule.search(item.title)]
            if kinds:
                when = ""
                if item.published_at:
                    try:
                        when = f", dated {datetime.fromisoformat(item.published_at):%d %b %Y}"
                    except ValueError:
                        when = ""
                item.summary = f"AICTE notice for students{when}: {item.title.strip()}. Details are in the notice on aicte.gov.in."
                item.category_hint = kinds[0]
                if len(kinds) > 1:
                    item.category_doubt = f"Notice mentions {' and '.join(kinds)}; filed as {kinds[0]}"
                kept.append(item)
        return kept


register(AicteNoticesCollector())


DEFAULT_FEEDS = [
    {
        "name": "mit_news_tech",
        "label": "MIT News",
        "url": "https://news.mit.edu/rss/feed",
        "category_hint": "news",
        "domain_text": "technology research engineering",
    },
    {
        "name": "nasa_breaking",
        "label": "NASA news",
        "url": "https://www.nasa.gov/news-release/feed/",
        "category_hint": "news",
        "domain_text": "space aerospace satellite research astronomy",
    },
    {
        "name": "sciencedaily_computers",
        "label": "ScienceDaily - computing",
        "url": "https://www.sciencedaily.com/rss/computers_math.xml",
        "category_hint": "news",
        "domain_text": "computer science mathematics research",
    },
    {
        "name": "github_blog",
        "label": "GitHub blog",
        "url": "https://github.blog/feed/",
        "trusted_hosts": ["github.com"],
        "category_hint": "news",
        "domain_text": "software open source developer programming",
    },
    # Official publisher feeds, checked live on 2026-12-22.
    {
        "name": "aws_whats_new",
        "label": "AWS What's New",
        "url": "https://aws.amazon.com/about-aws/whats-new/recent/feed/",
        "category_hint": "news",
        "domain_text": "cloud computing aws devops",
    },
    {
        "name": "google_developers_blog",
        "label": "Google Developers Blog",
        "url": "https://developers.googleblog.com/feeds/posts/default",
        "trusted_hosts": ["google.com"],
        "category_hint": "news",
        "domain_text": "software developer web mobile cloud ai",
    },
    {
        "name": "android_developers_blog",
        "label": "Android Developers Blog",
        "url": "https://android-developers.googleblog.com/feeds/posts/default",
        "trusted_hosts": ["android.com"],
        "category_hint": "news",
        "domain_text": "android mobile development kotlin",
    },
    {
        "name": "nvidia_developer_blog",
        "label": "NVIDIA Developer Blog",
        "url": "https://developer.nvidia.com/blog/feed",
        "category_hint": "news",
        "domain_text": "gpu deep learning artificial intelligence robotics",
    },
    {
        "name": "openai_news",
        "label": "OpenAI News",
        "url": "https://openai.com/news/rss.xml",
        "category_hint": "news",
        "domain_text": "artificial intelligence generative ai machine learning",
    },
    {
        "name": "microsoft_devblogs",
        "label": "Microsoft Developer Blogs",
        "url": "https://devblogs.microsoft.com/feed/",
        "category_hint": "news",
        "domain_text": "software developer cloud dotnet ai",
    },
]

_FEEDS_FILE = Path(BASE_DIR) / "sources.json"

_BOARD_ID = re.compile(r"^[A-Za-z0-9_-]{2,64}$")


def register_job_boards(entries: list[dict]) -> int:
    """Employer job boards from sources.json, added to the coded ones:
    {"type": "greenhouse" | "lever" | "ashby" | "smartrecruiters",
     "board": "<board id>", "company": "<display name>", "domain": "<careers domain>"}.
    Only these four public, employer-published APIs are accepted."""
    known = {c.name for c in REGISTRY}
    added = 0
    for entry in entries:
        kind = entry.get("type")
        board = str(entry.get("board") or "")
        company = str(entry.get("company") or board)
        if not _BOARD_ID.match(board):
            log.warning("skipping job board with an invalid id: %r", board)
            continue
        if kind == "greenhouse":
            collector = GreenhouseCollector(board, company, str(entry.get("domain") or ""))
        elif kind == "lever":
            collector = LeverCollector(board, company)
        elif kind == "ashby":
            collector = AshbyCollector(board, company)
        elif kind == "smartrecruiters":
            collector = SmartRecruitersCollector(board, company)
        else:
            log.warning("skipping unknown source type %r", kind)
            continue
        if collector.name not in known:
            register(collector)
            known.add(collector.name)
            added += 1
    return added


def load_configured_feeds() -> None:
    """Register RSS feeds from sources.json, falling back to the defaults.

    Editing that file is how you add a college notice board or a society feed
    without touching any code.
    """
    feeds = DEFAULT_FEEDS
    boards: list[dict] = []
    if _FEEDS_FILE.exists():
        try:
            data = json.loads(_FEEDS_FILE.read_text(encoding="utf-8"))
            if isinstance(data, list) and data:
                configured = [d for d in data if isinstance(d, dict) and d.get("type", "rss") == "rss"]
                boards = [d for d in data if isinstance(d, dict) and d.get("type", "rss") != "rss"]
                if configured:
                    feeds = configured
        except (json.JSONDecodeError, OSError) as exc:
            log.warning("sources.json unreadable (%s); using defaults", exc)
    register_job_boards(boards)
    for feed in feeds:
        try:
            register(
                RssCollector(
                    name=feed["name"],
                    label=feed.get("label", feed["name"]),
                    url=feed["url"],
                    category_hint=feed.get("category_hint"),
                    domain_text=feed.get("domain_text", ""),
                    interval_seconds=int(feed.get("interval_seconds", 1800)),
                    extra_trusted_hosts=tuple(feed.get("trusted_hosts", ())),
                )
            )
        except KeyError as exc:
            log.warning("skipping malformed feed entry %s: missing %s", feed, exc)


load_configured_feeds()
