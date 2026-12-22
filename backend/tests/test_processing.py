"""Extraction, verification, classification, de-duplication and the queue."""
from __future__ import annotations

import asyncio
from datetime import datetime, timezone

import pytest
from sqlalchemy import select

from app.collectors.base import RawItem
from app.core.db import session_scope
from app.core.models import CollectorRun, Event
from app.processing.classifier import classify_category, classify_domains, content_hash, normalise_text
from app.processing.extract import (
    date_range_end, find_deadline, find_eligibility, parse_datetime, short_summary,
)
from app.processing.ingest import close_missing, has_succeeded_before, ingest_items, record_run
from app.processing.verify import host_matches, registrable_domain, verify
from app.services.pipeline import Batch, Pipeline

NOW = datetime(2026, 12, 5, tzinfo=timezone.utc)


# --- extraction ----------------------------------------------------------------------

def test_date_ranges_use_the_last_date():
    assert date_range_end("Nov 17, 2026 - Jan 12, 2027").date().isoformat() == "2027-01-12"
    assert date_range_end("Nov 17 - Dec 20, 2026").date().isoformat() == "2026-12-20"
    assert date_range_end("no dates here") is None


@pytest.mark.parametrize("text,expected", [
    ("2026-12-10T05:30:00Z", "2026-12-10"),
    ("2026-12-10 05:30:00 UTC", "2026-12-10"),
    ("Sept 3, 2027", "2027-09-03"),
    ("garbage", None),
    (None, None),
])
def test_parse_datetime(text, expected):
    got = parse_datetime(text)
    assert (got.date().isoformat() if got else None) == expected


def test_deadline_needs_an_explicit_cue_and_must_be_in_the_future():
    assert find_deadline("Event on 20 Jan 2027. Last date to register: 15th December, 2026.", NOW).date().isoformat() == "2026-12-15"
    assert find_deadline("Apply by 31/12/2026 online", NOW).date().isoformat() == "2026-12-31"  # day first
    assert find_deadline("Event happens on Dec 20, 2026", NOW) is None  # a date, but not a deadline
    assert find_deadline("Deadline: 1 Jan 2020", NOW) is None  # in the past


def test_eligibility_is_quoted_not_invented():
    assert find_eligibility("Build apps. Open to all undergraduate students in India. Prizes.") \
        == "Open to all undergraduate students in India."
    assert find_eligibility("A paper about transformers.") == ""


def test_short_summary_cuts_at_a_sentence():
    assert short_summary("First sentence here. Second sentence follows. " + "x " * 200, 60) == "First sentence here."
    assert len(short_summary("word " * 400, 100)) <= 100


# --- verification ----------------------------------------------------------------------

def test_registrable_domain_handles_indian_suffixes():
    assert registrable_domain("news.mit.edu") == "mit.edu"
    assert registrable_domain("www.iitm.ac.in") == "iitm.ac.in"
    assert registrable_domain("devpost.com") == "devpost.com"


def test_verification_rules():
    ok, note = verify("https://devpost.com/software/x", ("devpost.com",))
    assert ok and "devpost.com" in note
    assert verify("https://sub.devpost.com/x", ("devpost.com",))[0]
    assert not verify("https://devpost.com.evil.example/x", ("devpost.com",))[0]  # lookalike host
    assert not verify("https://notdevpost.com/x", ("devpost.com",))[0]
    assert "not secure" in verify("http://devpost.com/x", ("devpost.com",))[1]
    assert not verify("https://other.org/x", ())[0]
    assert not verify("not a url", ("devpost.com",))[0]
    assert host_matches("a.b.devpost.com", "devpost.com") and not host_matches("evildevpost.com", "devpost.com")


# --- classification -----------------------------------------------------------------------

def test_classification_and_false_positive_guards():
    text = normalise_text("We propose a transformer architecture for natural language processing. This paper presents benchmarks.")
    assert classify_category(text) == "research"
    domains = classify_domains(text)
    assert "ai" in domains and "civil" not in domains  # "architecture" must not mean civil engineering
    assert classify_domains(normalise_text("explore the latent space")) == ["general"]  # not aerospace


def test_content_hash_ignores_tracking_and_word_order():
    assert content_hash("A Hack", "https://x.com/a?utm_source=z") == content_hash("a  hack", "https://X.com/a/")


# --- ingest -------------------------------------------------------------------------------

def test_ingest_inserts_once_and_stores_domains(db):
    item = RawItem(title="Machine learning hackathon", url="https://devpost.com/ml", summary="deep learning")
    found, ids = ingest_items("devpost", [item, item], ("devpost.com",))
    assert found == 2 and len(ids) == 1
    _, again = ingest_items("devpost", [item], ("devpost.com",))
    assert again == []
    event = db.get(Event, ids[0])
    assert "ai" in event.domains and event.verified


def test_same_event_from_two_sources_is_one_row(db):
    a = RawItem(title="Global Hackathon", url="https://devpost.com/g?utm_source=x")
    b = RawItem(title="Hackathon Global", url="https://devpost.com/g/")
    assert len(ingest_items("devpost", [a], ("devpost.com",))[1]) == 1
    assert ingest_items("other_feed", [b], ("devpost.com",))[1] == []


def test_items_without_title_or_link_are_skipped():
    _, ids = ingest_items("x", [RawItem(title="", url="https://a.com"), RawItem(title="T", url=" ")], ())
    assert ids == []


def test_a_sources_first_clean_run_is_not_announced():
    assert has_succeeded_before("newsource") is False
    record_run("newsource", datetime.now(timezone.utc), 5, 5)
    assert has_succeeded_before("newsource") is True
    record_run("broken", datetime.now(timezone.utc), 0, 0, "TimeoutError")
    assert has_succeeded_before("broken") is False


# --- queue ----------------------------------------------------------------------------------

def test_pipeline_processes_batches_and_records_runs(db):
    async def go():
        pipe = Pipeline(workers=2, max_pending=4)
        pipe.start()
        items = [RawItem(title=f"Hackathon {i}", url=f"https://devpost.com/{i}") for i in range(3)]
        result = await pipe.submit(Batch("devpost", items, ("devpost.com",), datetime.now(timezone.utc)))
        again = await pipe.submit(Batch("devpost", items, ("devpost.com",), datetime.now(timezone.utc)))
        await pipe.stop()
        return result, again, pipe.processed

    result, again, processed = asyncio.run(go())
    assert result == (3, 3) and again == (3, 0) and processed == 2
    runs = db.scalars(select(CollectorRun).where(CollectorRun.source == "devpost")).all()
    assert len(runs) == 2 and all(r.error is None for r in runs)


def test_a_failing_batch_does_not_kill_the_queue():
    async def go():
        pipe = Pipeline(workers=1, max_pending=4)
        pipe.start()
        bad = Batch("devpost", [object()], (), datetime.now(timezone.utc))  # not a RawItem
        with pytest.raises(Exception):
            await pipe.submit(bad)
        good = await pipe.submit(Batch("devpost", [RawItem(title="Fine", url="https://devpost.com/fine")],
                                       ("devpost.com",), datetime.now(timezone.utc)))
        await pipe.stop()
        return good

    assert asyncio.run(go()) == (1, 1)


# --- regressions found by running against live sources ----------------------------------------

def test_news_and_papers_get_no_eligibility_or_text_deadlines(db):
    news = RawItem(title="MIT student leaders: Q&A", url="https://devpost.com/n",
                   summary="The senior was open to all students. Deadline: 15 Dec 2099.",
                   category_hint="news")
    ingest_items("devpost", [news], ("devpost.com",))
    event = db.scalar(select(Event).where(Event.title.like("MIT student%")))
    assert event.eligibility == "" and event.deadline is None


def test_opportunities_still_get_both(db):
    hack = RawItem(title="Student hackathon", url="https://devpost.com/h",
                   summary="Open to all undergraduate students. Last date to register: 15 Dec 2099.",
                   category_hint="hackathon")
    ingest_items("devpost", [hack], ("devpost.com",))
    event = db.scalar(select(Event).where(Event.title == "Student hackathon"))
    assert event.eligibility.startswith("Open to all undergraduate")
    assert event.deadline is not None and event.deadline.year == 2099


def test_a_sources_own_deadline_is_kept_for_any_category(db):
    item = RawItem(title="Odd one", url="https://devpost.com/o", category_hint="news",
                   deadline="2099-01-01T00:00:00Z")
    ingest_items("devpost", [item], ("devpost.com",))
    assert db.scalar(select(Event).where(Event.title == "Odd one")).deadline.year == 2099


def test_rss_feeds_can_trust_an_alias_host():
    from app.collectors.sources import RssCollector

    plain = RssCollector("a", "A", "https://github.blog/feed/")
    assert plain.trusted_hosts == ("github.blog",)
    aliased = RssCollector("a", "A", "https://github.blog/feed/", extra_trusted_hosts=("github.com",))
    assert verify("https://blog.github.com/post", aliased.trusted_hosts)[0]
    assert not verify("https://blog.github.com/post", plain.trusted_hosts)[0]


def test_eligibility_never_includes_the_title(db):
    hack = RawItem(title="Undergraduate Hackathon 2027", url="https://devpost.com/u",
                   summary="Build things together. Open to final year B.Tech students only.",
                   category_hint="hackathon")
    ingest_items("devpost", [hack], ("devpost.com",))
    event = db.scalar(select(Event).where(Event.title.like("Undergraduate%")))
    assert event.eligibility == "Open to final year B.Tech students only."


def test_a_changed_deadline_updates_the_same_row_not_a_new_one(db):
    first = RawItem(title="Sample Build Week", url="https://devpost.com/sample-build",
                    deadline="2027-01-10T00:00:00+00:00", prize="$1,000", external_id="dp-1")
    _, ids = ingest_items("devpost", [first], ("devpost.com",))
    later = RawItem(title="Sample Build Week (extended)", url="https://devpost.com/sample-build",
                    deadline="2027-01-20T00:00:00+00:00", prize="", external_id="dp-1")
    stats: dict = {}
    _, again = ingest_items("devpost", [later], ("devpost.com",), stats=stats)
    assert again == [] and stats["updated"] == 1
    with session_scope() as s:
        rows = s.scalars(select(Event)).all()
        assert len(rows) == 1 and rows[0].id == ids[0]
        event = rows[0]
        assert event.deadline.day == 20 and event.title.endswith("(extended)")
        assert event.prize == "$1,000"  # an empty field never erases a known one
        assert event.updated_at is not None and event.last_verified_at is not None


def test_an_unchanged_item_is_only_marked_as_seen_again(db):
    item = RawItem(title="Sample Weekly Round", url="https://codeforces.com/contest/1", external_id="cf-1")
    ingest_items("codeforces", [item], ("codeforces.com",))
    stats: dict = {}
    ingest_items("codeforces", [item], ("codeforces.com",), stats=stats)
    assert stats["updated"] == 0
    with session_scope() as s:
        event = s.scalars(select(Event)).one()
        assert event.updated_at is None and event.last_verified_at is not None
        assert event.version_hash


def test_another_source_cannot_rewrite_an_item(db):
    a = RawItem(title="Global Sample Jam", url="https://devpost.com/jam", prize="$500")
    ingest_items("devpost", [a], ("devpost.com",))
    b = RawItem(title="Global Sample Jam", url="https://devpost.com/jam", prize="$9,999")
    stats: dict = {}
    ingest_items("other_feed", [b], ("devpost.com",), stats=stats)
    with session_scope() as s:
        assert s.scalars(select(Event)).one().prize == "$500"
    assert stats["updated"] == 0



def test_a_posting_missing_from_a_complete_listing_is_closed_and_can_reopen(db):
    from datetime import timedelta

    from app.core.db import now_utc

    a = RawItem(title="Data Intern", url="https://example.com/jobs/a", external_id="b:1", category_hint="internship")
    b = RawItem(title="Design Intern", url="https://example.com/jobs/b", external_id="b:2", category_hint="internship")
    ingest_items("greenhouse_sample", [a, b], ("example.com",))
    run_started = now_utc() + timedelta(seconds=1)
    # The next run lists only "a"; "b" was filled.
    with session_scope() as s:
        s.execute(Event.__table__.update().values(last_verified_at=run_started - timedelta(hours=1)))
    import time; time.sleep(1.1)
    ingest_items("greenhouse_sample", [a], ("example.com",))
    assert close_missing("greenhouse_sample", run_started) == 1
    with session_scope() as s:
        state = {e.title: e.closed_at for e in s.scalars(select(Event))}
    assert state["Data Intern"] is None and state["Design Intern"] is not None
    # Listed again later: reopened, same row.
    ingest_items("greenhouse_sample", [b], ("example.com",))
    with session_scope() as s:
        assert s.scalars(select(Event).where(Event.title == "Design Intern")).one().closed_at is None


def test_news_and_papers_are_never_closed_by_listing(db):
    from datetime import timedelta

    from app.core.db import now_utc

    item = RawItem(title="Sample article", url="https://example.com/n/1", category_hint="news")
    ingest_items("sample_feed", [item], ("example.com",))
    assert close_missing("sample_feed", now_utc() + timedelta(hours=1)) == 0
