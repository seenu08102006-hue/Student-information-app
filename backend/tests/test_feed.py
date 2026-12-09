"""Feed, search, calendar, bookmarks and the notification check."""
from __future__ import annotations

from datetime import timedelta

from app.collectors.base import RawItem
from app.core.db import now_utc
from app.core.models import Event, User

from .conftest import make_owner, register, seed_events


def test_feed_is_personalised_and_ranked(client):
    seed_events()
    _, headers = register(client, domains=("ai",), categories=("hackathon",))
    feed = client.get("/api/feed", headers=headers).json()
    titles = [i["title"] for i in feed["items"]]
    assert titles[0] == "Global AI Hackathon"
    assert "Rural Health Scholarship" not in titles  # matches neither domain nor category
    scores = [i["score"] for i in feed["items"]]
    assert scores == sorted(scores, reverse=True)


def test_different_interests_give_different_feeds(client):
    seed_events()
    _, ai = register(client, "ai@example.com", domains=("ai",), categories=())
    _, med = register(client, "med@example.com", domains=("medical",), categories=())
    ai_titles = {i["title"] for i in client.get("/api/feed", headers=ai).json()["items"]}
    med_titles = {i["title"] for i in client.get("/api/feed", headers=med).json()["items"]}
    assert ai_titles != med_titles and "Rural Health Scholarship" in med_titles


def test_student_with_no_interests_still_sees_a_feed(client):
    seed_events()
    _, headers = register(client, "new@example.com", domains=(), categories=())
    assert client.get("/api/feed", headers=headers).json()["total"] == 4


def test_feed_filters_by_category_and_pages(client):
    seed_events()
    _, headers = register(client)
    hacks = client.get("/api/feed", headers=headers, params={"category": "hackathon"}).json()
    assert [i["category"] for i in hacks["items"]] == ["hackathon"]
    page1 = client.get("/api/feed", headers=headers, params={"page_size": 1}).json()
    page2 = client.get("/api/feed", headers=headers, params={"page_size": 1, "page": 2}).json()
    assert page1["has_more"] and page1["items"][0]["id"] != page2["items"][0]["id"]


def test_events_carry_summary_eligibility_deadline_and_verification(client):
    seed_events()
    _, headers = register(client)
    items = {i["title"]: i for i in client.get("/api/feed", headers=headers).json()["items"]}
    hack = items["Global AI Hackathon"]
    assert hack["short_summary"].startswith("Build machine learning apps")
    assert hack["eligibility"] == "Open to all undergraduate students."
    assert hack["deadline"].startswith("2099-12-31")
    assert hack["verified"] is True and "devpost.com" in hack["verification_note"]
    assert hack["prize"] == "$5,000"  # stray space from the source is cleaned
    paper = items["Quantum paper on transformers"]
    assert paper["verified"] is False and "outside the source" in paper["verification_note"]
    assert paper["eligibility"] == "" and paper["deadline"] is None  # never guessed


def test_search_browse_and_injection_attempt(client):
    seed_events()
    r = client.get("/api/events", params={"q": "scholarship"})
    assert r.status_code == 200 and r.json()["total"] == 1  # public, no login needed
    assert client.get("/api/events", params={"domain": "ai"}).json()["total"] >= 1
    attack = client.get("/api/events", params={"q": "'; DROP TABLE events;--"})
    assert attack.status_code == 200 and attack.json()["total"] == 0
    assert client.get("/api/events").json()["total"] == 4  # table survived


def test_bookmarks_round_trip_and_are_idempotent(client):
    ids = seed_events()
    _, headers = register(client)
    assert client.post(f"/api/events/{ids[0]}/bookmark", headers=headers).status_code == 200
    client.post(f"/api/events/{ids[0]}/bookmark", headers=headers)  # twice: still one
    saved = client.get("/api/bookmarks", headers=headers).json()
    assert saved["total"] == 1 and saved["items"][0]["bookmarked"] is True
    assert client.get(f"/api/events/{ids[0]}", headers=headers).json()["bookmarked"] is True
    client.delete(f"/api/events/{ids[0]}/bookmark", headers=headers)
    assert client.get("/api/bookmarks", headers=headers).json()["total"] == 0
    assert client.post("/api/events/99999/bookmark", headers=headers).status_code == 404


def test_mark_seen_is_harmless_for_missing_events(client):
    ids = seed_events()
    _, headers = register(client)
    assert client.post(f"/api/events/{ids[0]}/seen", headers=headers).status_code == 200
    assert client.post("/api/events/99999/seen", headers=headers).status_code == 200


def test_calendar_lists_only_real_dates_soonest_first(client, db):
    ids = seed_events()
    soon = db.get(Event, ids[2]); soon.deadline = now_utc() + timedelta(days=3)
    later = db.get(Event, ids[0]); later.deadline = now_utc() + timedelta(days=20)
    db.get(Event, ids[1]).deadline = now_utc() - timedelta(days=1)  # already closed
    db.commit()
    items = client.get("/api/calendar", params={"days": 60}).json()["items"]
    assert [i["id"] for i in items] == [ids[2], ids[0]]
    assert client.get("/api/calendar", params={"days": 5}).json()["total"] == 1


# --- notifications -----------------------------------------------------------------

def test_first_notification_check_starts_from_now(client):
    seed_events()
    _, headers = register(client)
    first = client.get("/api/notifications/new", headers=headers).json()
    assert first["count"] == 0 and first["items"] == [] and first["cursor"] > 0
    again = client.get("/api/notifications/new", headers=headers, params={"after_id": first["cursor"]}).json()
    assert again["count"] == 0 and again["cursor"] == first["cursor"]


def test_notification_check_returns_only_new_matching_items_best_first(client):
    seed_events()
    _, headers = register(client, domains=("ai",), categories=("hackathon",))
    cursor = client.get("/api/notifications/new", headers=headers).json()["cursor"]
    seed_events([
        RawItem(title="Fresh AI Hackathon", url="https://devpost.com/fresh", summary="machine learning",
                category_hint="hackathon"),
        RawItem(title="Unrelated Law Moot Court", url="https://devpost.com/law", summary="moot court legal",
                category_hint="workshop"),
    ])
    got = client.get("/api/notifications/new", headers=headers, params={"after_id": cursor}).json()
    assert got["count"] == 1 and got["items"][0]["title"] == "Fresh AI Hackathon"
    assert client.get("/api/notifications/new", headers=headers,
                      params={"after_id": cursor, "limit": 1}).json()["items"].__len__() == 1


def test_hidden_events_never_reach_students(client):
    ids = seed_events()
    _, headers = register(client, domains=("ai",), categories=("hackathon",))
    owner = make_owner(client)
    client.post(f"/api/admin/events/{ids[0]}", headers=owner, json={"active": False})
    assert ids[0] not in [i["id"] for i in client.get("/api/feed", headers=headers).json()["items"]]
    assert client.get("/api/notifications/new", headers=headers, params={"after_id": 0}).json()["count"] == 0 \
        or ids[0] not in [i["id"] for i in client.get("/api/notifications/new", headers=headers,
                                                         params={"after_id": 0}).json()["items"]]


def test_premium_students_get_deadline_reminders_once(client, db):
    ids = seed_events()
    user, headers = register(client)
    row = db.get(User, user["id"]); row.premium_until = now_utc() + timedelta(days=30)
    db.get(Event, ids[0]).deadline = now_utc() + timedelta(hours=20)
    db.commit()
    client.post(f"/api/events/{ids[0]}/bookmark", headers=headers)
    first = client.get("/api/notifications/new", headers=headers, params={"after_id": 10_000}).json()
    assert first["reminder"]["title"] == "Deadline in 19 hours" or first["reminder"]["title"].startswith("Deadline in")
    assert first["reminder"]["payload"] == f"event:{ids[0]}"
    second = client.get("/api/notifications/new", headers=headers, params={"after_id": 10_000}).json()
    assert second["reminder"] is None  # sent once only


def test_free_students_get_no_deadline_reminders(client, db):
    ids = seed_events()
    _, headers = register(client)
    db.get(Event, ids[0]).deadline = now_utc() + timedelta(hours=20); db.commit()
    client.post(f"/api/events/{ids[0]}/bookmark", headers=headers)
    assert client.get("/api/notifications/new", headers=headers, params={"after_id": 10_000}).json()["reminder"] is None
