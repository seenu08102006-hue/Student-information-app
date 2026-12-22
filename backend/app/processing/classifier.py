"""Classification, de-duplication and relevance scoring."""
from __future__ import annotations

import hashlib
import re
from datetime import datetime, timezone
from urllib.parse import urlparse, urlunparse

from .taxonomy import CATEGORIES, CATEGORY_KEYWORDS, DOMAIN_KEYWORDS

_WORD_SPLIT = re.compile(r"[^a-z0-9+#./]+")
_TRACKING_PARAMS_PREFIX = ("utm_", "fbclid", "gclid", "mc_", "ref", "source")


def normalise_text(*parts: str) -> str:
    joined = " ".join(p for p in parts if p)
    joined = re.sub(r"<[^>]+>", " ", joined)          # strip any HTML
    joined = joined.replace("&amp;", "&").replace("&nbsp;", " ")
    joined = re.sub(r"\s+", " ", joined)
    return f" {joined.lower().strip()} "


def _contains(haystack: str, needle: str) -> bool:
    """Substring match against space-padded text.

    normalise_text() wraps the text in spaces, so a keyword written with a
    leading or trailing space only matches on a word boundary.
    """
    return needle in haystack


def category_scores(text: str) -> dict[str, int]:
    """Keyword hits per category, in taxonomy order; categories with none left out."""
    scores: dict[str, int] = {}
    for category, keywords in CATEGORY_KEYWORDS.items():
        hits = sum(1 for kw in keywords if _contains(text, kw))
        if hits:
            scores[category] = hits
    return scores


def classify_with_doubt(text: str, fallback: str = "news") -> tuple[str, str]:
    """The best category, and why a person should check it ("" when clear):
    no category words at all, or two categories equally likely."""
    scores = category_scores(text)
    if not scores:
        return fallback, f"No category words found; filed as {CATEGORIES.get(fallback, fallback)}"
    ranked = sorted(scores.items(), key=lambda kv: -kv[1])  # stable: taxonomy order on ties
    best, hits = ranked[0]
    if len(ranked) > 1 and ranked[1][1] == hits:
        return best, f"Equally likely: {CATEGORIES.get(best, best)} or {CATEGORIES.get(ranked[1][0], ranked[1][0])}"
    return best, ""


def classify_category(text: str, fallback: str = "news") -> str:
    """Pick the single best category for an item."""
    return classify_with_doubt(text, fallback)[0]


def classify_domains(text: str, limit: int = 4) -> list[str]:
    """Return the domains an item belongs to, best first.

    An item with no recognisable domain is tagged "general" so that it still
    reaches students who opted into everything, rather than disappearing.
    """
    scores: dict[str, int] = {}
    for domain, keywords in DOMAIN_KEYWORDS.items():
        hits = sum(1 for kw in keywords if _contains(text, kw))
        if hits:
            scores[domain] = hits
    if not scores:
        return ["general"]
    ranked = sorted(scores.items(), key=lambda kv: (-kv[1], kv[0]))
    return [domain for domain, _ in ranked[:limit]]


def detect_mode(text: str) -> str:
    if "hybrid" in text:
        return "hybrid"
    if any(k in text for k in ("online", "virtual", "remote", "worldwide")):
        return "online"
    if any(k in text for k in ("on-site", "onsite", "in person", "in-person", "offline")):
        return "offline"
    return ""


def canonical_url(url: str) -> str:
    """Strip tracking noise so the same link does not look like two events."""
    try:
        parsed = urlparse(url)
    except ValueError:
        return url
    query = "&".join(
        part
        for part in parsed.query.split("&")
        if part and not part.lower().startswith(_TRACKING_PARAMS_PREFIX)
    )
    path = parsed.path.rstrip("/") or "/"
    return urlunparse((parsed.scheme.lower(), parsed.netloc.lower(), path, "", query, ""))


def title_key(title: str) -> str:
    """A title's distinct words, sorted: word order and punctuation ignored."""
    words = _WORD_SPLIT.sub(" ", title.lower()).split()
    return " ".join(sorted(set(words)))


def content_hash(title: str, url: str) -> str:
    """Stable identity for an announcement.

    Keyed on the canonical URL plus a normalised title, so the same hackathon
    picked up from two different feeds collapses into one row.
    """
    basis = f"{canonical_url(url)}|{title_key(title)}"
    return hashlib.sha256(basis.encode("utf-8")).hexdigest()


def is_match(
    event_domains: list[str],
    event_category: str,
    user_domains: list[str],
    user_categories: list[str],
) -> bool:
    """Does this event fit this student at all?

    One rule shared by the feed's "matched to you" count and by notifications,
    so a student is never pinged about something their feed would hide.
    Freshness ranks items but never makes one a match.
    """
    if set(event_domains) & set(user_domains):
        return True
    return event_category in user_categories


def relevance_score(
    event_domains: list[str],
    event_category: str,
    user_domains: list[str],
    user_categories: list[str],
    published_at: str | None,
) -> float:
    """Score an event for one student. Higher is more relevant.

    Three parts: domain overlap, category preference, and freshness. Freshness
    decays over two weeks so a genuinely matching but older item still ranks
    above a fresh irrelevant one.
    """
    score = 0.0

    overlap = len(set(event_domains) & set(user_domains))
    if overlap:
        # The first match matters most; extra matches add less.
        score += 10.0 + 3.0 * (overlap - 1)
        # A domain the classifier ranked first is a stronger signal.
        if event_domains and event_domains[0] in user_domains:
            score += 4.0
    elif "general" in event_domains:
        score += 2.0

    if event_category in user_categories:
        score += 6.0
    elif user_categories:
        score -= 1.0

    if published_at:
        try:
            published = datetime.fromisoformat(published_at)
            if published.tzinfo is None:
                published = published.replace(tzinfo=timezone.utc)
            age_days = (datetime.now(timezone.utc) - published).total_seconds() / 86400
            score += max(0.0, 8.0 - (age_days / 14.0) * 8.0)
        except ValueError:
            pass

    return round(score, 3)
