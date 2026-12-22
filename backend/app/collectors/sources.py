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


def load_configured_feeds() -> None:
    """Register RSS feeds from sources.json, falling back to the defaults.

    Editing that file is how you add a college notice board or a society feed
    without touching any code.
    """
    feeds = DEFAULT_FEEDS
    if _FEEDS_FILE.exists():
        try:
            data = json.loads(_FEEDS_FILE.read_text(encoding="utf-8"))
            if isinstance(data, list) and data:
                feeds = data
        except (json.JSONDecodeError, OSError) as exc:
            log.warning("sources.json unreadable (%s); using defaults", exc)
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
