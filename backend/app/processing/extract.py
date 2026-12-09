"""Pull structured facts out of announcement text: dates, deadlines,
eligibility, and a short summary.

Rule based on purpose: it runs in microseconds on a free-tier server and never
invents anything. If a fact is not stated in the source text, the field stays
empty rather than being guessed.
"""
from __future__ import annotations

import re
from datetime import datetime, timezone

_MONTHS = {
    m: i
    for i, names in enumerate(
        [
            ("jan", "january"), ("feb", "february"), ("mar", "march"), ("apr", "april"),
            ("may",), ("jun", "june"), ("jul", "july"), ("aug", "august"),
            ("sep", "sept", "september"), ("oct", "october"), ("nov", "november"),
            ("dec", "december"),
        ],
        start=1,
    )
    for m in names
}
_MONTH_RE = r"(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"

# "Dec 15, 2026" / "December 15 2026"
_MDY = re.compile(rf"\b({_MONTH_RE})\.?\s+(\d{{1,2}})(?:st|nd|rd|th)?,?\s+(\d{{4}})\b", re.I)
# "15 Dec 2026" / "15th December, 2026"
_DMY = re.compile(rf"\b(\d{{1,2}})(?:st|nd|rd|th)?\s+({_MONTH_RE})\.?,?\s+(\d{{4}})\b", re.I)
# "2026-12-15"
_ISO = re.compile(r"\b(\d{4})-(\d{2})-(\d{2})\b")
# "15/12/2026" or "15-12-2026" (day first, as written in India)
_NUMERIC = re.compile(r"\b(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})\b")

_DEADLINE_CUE = re.compile(
    r"(deadline|last date|apply by|register by|registrations? (?:close|closes|ends?)|"
    r"submissions? (?:due|close|closes)|closing date|apply before|ends on)",
    re.I,
)

_ELIGIBILITY_CUE = re.compile(
    r"(eligib|open to|who can (?:apply|participate)|undergraduate|postgraduate|"
    r"final[- ]year|b\.?\s?tech|b\.?e\b|m\.?\s?tech|mba|ph\.?d|high school|"
    r"school students|college students|university students|women in|aged? \d|"
    r"years? old|indian (?:students|citizens|nationals)|any student|all students)",
    re.I,
)

_SENTENCE_SPLIT = re.compile(r"(?<=[.!?])\s+(?=[A-Z0-9\"'(])")


def _make(year: int, month: int, day: int) -> datetime | None:
    try:
        # A date with no time: treat as the end of that day, so "deadline
        # 15 Dec" does not expire at midnight on the 15th.
        return datetime(year, month, day, 23, 59, 59, tzinfo=timezone.utc)
    except ValueError:
        return None


def _month(name: str) -> int:
    key = name.lower().rstrip(".")
    return _MONTHS.get(key) or _MONTHS[key[:3]]


def _dates_in(text: str) -> list[tuple[int, datetime]]:
    """Every recognisable date in text, with its position."""
    found: list[tuple[int, datetime]] = []
    for m in _MDY.finditer(text):
        d = _make(int(m.group(3)), _month(m.group(1)), int(m.group(2)))
        if d:
            found.append((m.start(), d))
    for m in _DMY.finditer(text):
        d = _make(int(m.group(3)), _month(m.group(2)), int(m.group(1)))
        if d:
            found.append((m.start(), d))
    for m in _ISO.finditer(text):
        d = _make(int(m.group(1)), int(m.group(2)), int(m.group(3)))
        if d:
            found.append((m.start(), d))
    for m in _NUMERIC.finditer(text):
        d = _make(int(m.group(3)), int(m.group(2)), int(m.group(1)))
        if d:
            found.append((m.start(), d))
    return sorted(found, key=lambda pair: pair[0])


def parse_datetime(value: str | None) -> datetime | None:
    """Tolerant parser for the date strings sources hand us."""
    if not value:
        return None
    text = value.strip()
    if not text:
        return None
    iso = text.replace("Z", "+00:00").replace(" UTC", "+00:00")
    for candidate in (iso, iso.replace(" ", "T", 1)):
        try:
            dt = datetime.fromisoformat(candidate)
            return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
        except ValueError:
            pass
    dates = _dates_in(text)
    return dates[0][1] if dates else None


def date_range_end(text: str) -> datetime | None:
    """Last date in a range like "Nov 17, 2026 - Jan 12, 2027" or
    "Nov 17 - Dec 20, 2026" (the year then belongs to both ends)."""
    if not text:
        return None
    dates = _dates_in(text)
    if dates:
        return dates[-1][1]
    return None


def find_deadline(text: str, now: datetime | None = None) -> datetime | None:
    """A date that the text explicitly calls a deadline.

    Only dates within ~80 characters after a cue like "last date" or
    "register by" count; any other date in the text (event day, publication
    date) is ignored. Past dates are ignored too.
    """
    if not text:
        return None
    now = now or datetime.now(timezone.utc)
    for cue in _DEADLINE_CUE.finditer(text):
        window = text[cue.end(): cue.end() + 80]
        dates = _dates_in(window)
        if dates and dates[0][1] >= now:
            return dates[0][1]
    return None


def find_eligibility(text: str) -> str:
    """The first sentence that says who may take part, verbatim, trimmed."""
    if not text:
        return ""
    for sentence in _SENTENCE_SPLIT.split(text):
        if _ELIGIBILITY_CUE.search(sentence):
            clean = re.sub(r"\s+", " ", sentence).strip()
            return clean if len(clean) <= 200 else clean[:199].rstrip() + "…"
    return ""


def short_summary(text: str, limit: int = 240) -> str:
    """First one or two sentences, cut at a sentence boundary when possible."""
    clean = re.sub(r"\s+", " ", text or "").strip()
    if len(clean) <= limit:
        return clean
    out = ""
    for sentence in _SENTENCE_SPLIT.split(clean):
        if len(out) + len(sentence) + 1 > limit:
            break
        out = f"{out} {sentence}".strip()
    if not out:  # one very long sentence
        out = clean[: limit - 1].rsplit(" ", 1)[0] + "…"
    return out
