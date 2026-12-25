"""Conference datasets, AICTE notices, Ashby and SmartRecruiters: parsing
from fixtures, no network. Fixture content is SAMPLE DATA."""
import asyncio
import io
import json
import tarfile
from datetime import datetime, timezone

import httpx

from app.collectors.sources import (
    AicteNoticesCollector,
    AshbyCollector,
    CcfDeadlinesCollector,
    ConfsTechCollector,
    SmartRecruitersCollector,
    deadline_in_utc,
    register_job_boards,
)
from app.processing.ingest import build_event

NOW = datetime(2026, 12, 22, tzinfo=timezone.utc)


def _tar(files: dict[str, bytes]) -> bytes:
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for name, data in files.items():
            info = tarfile.TarInfo(name)
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
    return buf.getvalue()


def test_deadlines_convert_from_the_stated_time_zone():
    assert deadline_in_utc("2027-01-04 23:59:59", "AoE").isoformat() == "2027-01-05T11:59:59+00:00"
    assert deadline_in_utc("2027-01-04 23:59:59", "UTC-7").isoformat() == "2027-01-05T06:59:59+00:00"
    assert deadline_in_utc("2027-01-04 23:59:59", "UTC+8").isoformat() == "2027-01-04T15:59:59+00:00"
    assert deadline_in_utc("2027-01-04", "UTC").isoformat() == "2027-01-04T23:59:59+00:00"
    assert deadline_in_utc("TBD", "AoE") is None
    assert deadline_in_utc("2027-01-04 23:59:59", "Mars Time") is None


def test_ccf_keeps_only_editions_with_a_future_deadline():
    sample = """
- title: SAMPLECONF
  description: Sample Conference on Learning
  sub: AI
  confs:
    - year: 2026
      id: sampleconf26
      link: https://sampleconf.example.org/2026
      timeline: [{deadline: '2026-01-10 23:59:59'}]
      timezone: AoE
      date: May 1-3, 2026
      place: Online
    - year: 2027
      id: sampleconf27
      link: https://sampleconf.example.org/2027
      timeline: [{deadline: '2027-01-20 23:59:59'}, {deadline: '2027-03-01 23:59:59'}]
      timezone: AoE
      date: May 1-3, 2027
      place: Chennai, India
    - year: 2028
      id: insecure28
      link: http://sampleconf.example.org/2028
      timeline: [{deadline: '2027-06-01 23:59:59'}]
      timezone: UTC
""".encode()
    archive = _tar({"repo-main/conference/AI/sampleconf.yml": sample, "repo-main/conference/types.yml": b"[]"})
    items = CcfDeadlinesCollector().parse(archive, now=NOW)
    assert [i.external_id for i in items] == ["sampleconf27"]
    item = items[0]
    assert item.deadline == "2027-01-21T11:59:59+00:00" and item.category_hint == "conference"
    event = build_event(item, "ccf_deadlines", ())
    assert event.verified is False and "open ccf-deadlines dataset" in event.verification_note
    assert "ai" in event.domains


def test_confs_tech_keeps_future_online_or_india_conferences():
    conferences = [
        {"name": "Sample Online Data Conf", "url": "https://dataconf.example.org", "startDate": "2027-02-10",
         "endDate": "2027-02-11", "online": True, "cfpEndDate": "2027-01-05"},
        {"name": "Sample Bengaluru DevOps Day", "url": "https://devopsday.example.in", "startDate": "2027-03-01",
         "endDate": "2027-03-01", "city": "Bengaluru", "country": "India", "cfpEndDate": "2026-11-01",
         "cfpUrl": "https://devopsday.example.in/cfp"},
        {"name": "Sample Berlin Meetup", "url": "https://berlin.example.de", "startDate": "2027-03-01",
         "endDate": "2027-03-01", "city": "Berlin", "country": "Germany"},
        {"name": "Sample Past Online", "url": "https://past.example.org", "startDate": "2026-01-01",
         "endDate": "2026-01-02", "online": True},
    ]
    archive = _tar({"conference-data-main/conferences/2027/data.json": json.dumps(conferences).encode(),
                    "conference-data-main/conferences/2027/devops.json": json.dumps(conferences[1:2]).encode(),
                    "conference-data-main/conferences/2019/data.json": json.dumps(conferences).encode()})
    items = ConfsTechCollector().parse(archive, now=NOW)
    assert sorted(i.title for i in items) == ["Sample Bengaluru DevOps Day", "Sample Online Data Conf"]
    online = next(i for i in items if i.title.startswith("Sample Online"))
    assert online.location == "Online" and "Talk proposals close 2027-01-05" in online.summary
    assert online.starts_at.startswith("2027-02-10")
    india = next(i for i in items if i.title.startswith("Sample Bengaluru"))
    assert india.details["topics"] == ["data", "devops"]  # listed twice, kept once
    assert "Talk proposals" not in india.summary and not india.details.get("cfp_url")  # call already closed


def test_aicte_keeps_student_opportunities_and_drops_institutional_notices():
    rss = """<?xml version="1.0"?><rss version="2.0"><channel><title>AICTE</title>
<item><title>Participation of students in the Online Quiz on Sample Topic - reg</title><link>https://aicte.gov.in/node/1</link></item>
<item><title>Sample Scholarship Scheme 2026-27: last date extended</title><link>https://aicte.gov.in/node/2</link></item>
<item><title>Compliance Requirements for the Approval Process - reg</title><link>https://aicte.gov.in/node/3</link></item>
<item><title>Extension of Last Date for Submission of Proposals under Sample Scheme</title><link>https://aicte.gov.in/node/4</link></item>
<item><title>Registration and Student Participation in a Sample Cultural Programme</title><link>https://aicte.gov.in/node/5</link></item>
<item><title>Sample Faculty Development Programme workshop on AI</title><link>https://aicte.gov.in/node/6</link></item>
</channel></rss>"""
    items = AicteNoticesCollector().parse(rss)
    assert [(i.title.split()[0], i.category_hint) for i in items] == [("Participation", "quiz"), ("Sample", "scholarship")]


def _client(payload):
    return httpx.AsyncClient(transport=httpx.MockTransport(lambda request: httpx.Response(200, json=payload)))


def test_ashby_keeps_internships_with_apply_link():
    payload = {"jobs": [
        {"id": "a1", "title": "Software Engineer Intern", "jobUrl": "https://jobs.ashbyhq.com/sample/a1",
         "applyUrl": "https://jobs.ashbyhq.com/sample/a1/application", "location": "Bengaluru",
         "publishedAt": "2026-12-01T00:00:00Z", "employmentType": "Intern"},
        {"id": "a2", "title": "Research Cohort", "jobUrl": "https://jobs.ashbyhq.com/sample/a2",
         "employmentType": "Intern", "isRemote": True},
        {"id": "a3", "title": "Staff Engineer", "jobUrl": "https://jobs.ashbyhq.com/sample/a3", "employmentType": "FullTime"},
    ]}
    collector = AshbyCollector("sample", "Sample Co")

    async def run():
        async with _client(payload) as client:
            return await collector.fetch(client)

    items = asyncio.run(run())
    assert [i.external_id for i in items] == ["sample:a1", "sample:a2"]
    assert items[1].location == "Remote"
    event = build_event(items[0], collector.name, collector.trusted_hosts)
    assert event.application_url == "https://jobs.ashbyhq.com/sample/a1/application" and event.verified


def test_smartrecruiters_pages_and_filters():
    pages = {
        0: {"totalFound": 3, "content": [
            {"id": "1", "name": "Engineering Intern", "location": {"city": "Pune", "country": "in"},
             "releasedDate": "2026-12-01T00:00:00Z", "typeOfEmployment": {"label": "Internship"}},
            {"id": "2", "name": "Internal Auditor", "location": {"city": "Pune", "country": "in"}},
        ]},
        2: {"totalFound": 3, "content": [
            {"id": "3", "name": "Data Science Intern", "location": {"remote": True}},
        ]},
    }

    def handler(request):
        offset = int(request.url.params.get("offset", "0"))
        return httpx.Response(200, json=pages.get(offset, {"totalFound": 3, "content": []}))

    collector = SmartRecruitersCollector("SampleCo", "Sample Co")

    async def run():
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
            return await collector.fetch(client)

    items = asyncio.run(run())
    assert [i.external_id for i in items] == ["SampleCo:1", "SampleCo:3"]
    assert items[0].url == "https://jobs.smartrecruiters.com/SampleCo/1" and items[0].location == "Pune, IN"
    assert items[1].location == "Remote"


def test_job_boards_from_configuration_are_validated():
    from app.collectors import REGISTRY

    before = len(REGISTRY)
    try:
        added = register_job_boards([
            {"type": "ashby", "board": "sample-config-co", "company": "Sample Config Co"},
            {"type": "greenhouse", "board": "../etc/passwd", "company": "Bad"},
            {"type": "scraper", "board": "anything", "company": "Bad"},
        ])
        assert added == 1 and REGISTRY[-1].name == "ashby_sample-config-co"
        assert register_job_boards([{"type": "ashby", "board": "sample-config-co"}]) == 0  # no duplicates
    finally:
        del REGISTRY[before:]


def test_details_refresh_silently_and_are_cleaned():
    from app.collectors.base import RawItem
    from app.processing.ingest import clean_details, refresh_existing, version_hash

    item = RawItem(title="Sample Hackathon", url="https://devpost.example/h", category_hint="hackathon",
                   details={"themes": ["AI"], "registrations": 10})
    stored = build_event(item, "devpost", ("devpost.example",))
    stored.updated_at = before = datetime(2026, 12, 1, tzinfo=timezone.utc)
    stored.version_hash = version_hash(stored)
    hash_before = stored.version_hash
    item.details = {"themes": ["AI"], "registrations": 250}
    fresh = build_event(item, "devpost", ("devpost.example",))
    assert refresh_existing(stored, fresh, NOW) is False  # a count going up is not an update
    assert stored.details["registrations"] == 250
    assert stored.updated_at == before and stored.version_hash == hash_before
    # An empty response never wipes stored details.
    item.details = {}
    assert refresh_existing(stored, build_event(item, "devpost", ("devpost.example",)), NOW) is False
    assert stored.details["registrations"] == 250
    assert clean_details({"ok": "x" * 400, "": 1, "n": None, "obj": {"a": 1}, "flag": False, "list": [1, "", {"x": 1}]}) == {
        "ok": "x" * 300, "flag": False, "list": ["1"]}


def test_uncertain_categories_are_flagged_for_review():
    from app.collectors.base import RawItem
    from app.processing.classifier import classify_with_doubt

    assert classify_with_doubt("sample hackathon with a coding challenge") == (
        "hackathon", "Equally likely: Hackathons or Coding contests")
    assert classify_with_doubt("a hackathon hackathon datathon")[1] == ""
    assert classify_with_doubt("sample announcement")[0] == "news"
    assert "No category words" in classify_with_doubt("sample announcement")[1]

    no_hint = build_event(RawItem(title="Sample hackathon and coding challenge", url="https://x.example/a"), "feed", ())
    assert no_hint.category == "hackathon" and no_hint.review_reason.startswith("Equally likely")
    hinted = build_event(RawItem(title="Sample hackathon and coding challenge", url="https://x.example/b",
                                 category_hint="contest"), "feed", ())
    assert hinted.category == "contest" and hinted.review_reason == ""  # a source's own hint is trusted
    news = build_event(RawItem(title="Apply for the Sample scholarship and fellowship 2027", url="https://x.example/c",
                               category_hint="news"), "feed", ())
    assert news.category == "news" and news.review_reason.startswith("Reads like Scholarships (2 signs)")
    plain_news = build_event(RawItem(title="Sample company ships a scholarship portal", url="https://x.example/d",
                                     category_hint="news"), "feed", ())
    assert plain_news.review_reason == ""  # one sign is not enough


def test_aicte_ignores_the_site_filing_label_and_page_furniture():
    rss = """<?xml version="1.0"?><rss version="2.0"><channel><title>AICTE</title>
<item><title>AICTE Connect Magazine November 2026</title><link>https://aicte.gov.in/node/8</link>
<description>AICTE Connect Magazine November 2026 aicteadmin Select Bulletin Category competition Show on Home Page No</description></item>
<item><title>Sample Annual Report 2026</title><link>https://aicte.gov.in/node/10</link>
<description>Sample Annual Report aicteadmin Select Bulletin Category competition Show on Home Page No</description></item>
<item><title>Participation of students in the Online Quiz on Sample Topic - reg</title><link>https://aicte.gov.in/node/11</link>
<pubDate>Wed, 09 Dec 2026 12:00:00 +0000</pubDate>
<description>Participation aicteadmin Select Bulletin Category Circulars Show on Home Page No Document Circular_Sample.pdf</description></item>
</channel></rss>"""
    items = AicteNoticesCollector().parse(rss)
    assert [i.category_hint for i in items] == ["quiz"]
    assert items[0].summary == (
        "AICTE notice for students, dated 09 Dec 2026: "
        "Participation of students in the Online Quiz on Sample Topic - reg. "
        "Details are in the notice on aicte.gov.in."
    )
    assert "aicteadmin" not in items[0].summary


def test_aicte_notice_matching_several_kinds_is_flagged():
    rss = """<?xml version="1.0"?><rss version="2.0"><channel><title>AICTE</title>
<item><title>Sample Quiz and Scholarship for students</title><link>https://aicte.gov.in/node/9</link></item>
</channel></rss>"""
    item = AicteNoticesCollector().parse(rss)[0]
    assert item.category_hint == "quiz" and item.category_doubt == "Notice mentions quiz and scholarship; filed as quiz"
    assert build_event(item, "aicte_notices", ("aicte.gov.in",)).review_reason == item.category_doubt


def test_the_same_item_from_another_source_is_one_listing_with_an_alternative_link(tmp_path, monkeypatch):
    from app.collectors.base import RawItem
    from app.core.db import session_scope
    from app.core.models import Event
    from app.processing.ingest import ingest_items
    from sqlalchemy import select

    def item(url, title="Sample Green Energy Hackathon 2027", deadline="2027-02-10T18:00:00Z", category_hint="hackathon"):
        return RawItem(title=title, url=url, category_hint=category_hint, deadline=deadline)

    _, first = ingest_items("devpost", [item("https://devpost.example/green")], ("devpost.example",))
    _, second = ingest_items("hackerearth", [item("https://hackerearth.example/green", title="Hackathon 2027: Sample Green Energy",
                                                  deadline="2027-02-11T18:30:00Z")], ("hackerearth.example",))
    assert len(first) == 1 and second == []  # merged, not inserted
    _, again = ingest_items("hackerearth", [item("https://hackerearth.example/green", title="Hackathon 2027: Sample Green Energy",
                                                 deadline="2027-02-11T18:30:00Z")], ("hackerearth.example",))
    assert again == []
    with session_scope() as db:
        stored = db.get(Event, first[0])
        assert stored.alternates == [{"source": "hackerearth", "url": "https://hackerearth.example/green"}]

    # Different dates, too-short titles and another category stay separate.
    _, far = ingest_items("hackerearth", [item("https://hackerearth.example/green-2", deadline="2027-03-30T18:00:00Z")], ())
    _, short_a = ingest_items("devpost", [item("https://devpost.example/short", title="Green Hackathon")], ())
    _, short_b = ingest_items("mlh", [item("https://mlh.example/short", title="Green Hackathon")], ())
    _, quiz = ingest_items("mlh", [item("https://mlh.example/quiz", title="Sample Green Energy Hackathon 2027",
                                        category_hint="quiz")], ())
    assert len(far) == 1 and len(short_a) == 1 and len(short_b) == 1 and len(quiz) == 1
    with session_scope() as db:
        assert db.scalar(select(Event).where(Event.url == "https://hackerearth.example/green")) is None
