"""End-to-end check against a running StudentPulse server.

Run the server first, then from the backend folder:
    .venv/Scripts/python.exe tests/test_api.py
Exits non-zero if anything fails, so it works as a smoke test in CI.
"""
from __future__ import annotations

import sys
import time
import uuid

import httpx

BASE = "http://127.0.0.1:8000"
ADMIN = "local-dev-admin-token"

passed = 0
failed = 0


def check(label: str, condition: bool, detail: str = "") -> None:
    global passed, failed
    if condition:
        passed += 1
        print(f"  PASS  {label}" + (f"  ({detail})" if detail else ""))
    else:
        failed += 1
        print(f"  FAIL  {label}  {detail}")


def wait_for_server(timeout: float = 60.0) -> None:
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            if httpx.get(f"{BASE}/healthz", timeout=3).status_code == 200:
                return
        except httpx.HTTPError:
            time.sleep(1.0)
    print("server never became ready")
    sys.exit(1)


def main() -> int:
    wait_for_server()
    client = httpx.Client(base_url=BASE, timeout=30)

    print("\n[1] taxonomy")
    tax = client.get("/api/meta/taxonomy").json()
    check("domains exposed", len(tax["domains"]) >= 15, f"{len(tax['domains'])} domains")
    check("categories exposed", len(tax["categories"]) >= 8, f"{len(tax['categories'])} categories")

    print("\n[2] registration")
    email = f"test-{uuid.uuid4().hex[:10]}@example.com"
    password = "correct-horse-battery"
    r = client.post(
        "/api/auth/register",
        json={
            "email": email,
            "password": password,
            "name": "Test Student",
            "institution": "Test Institute",
            "graduation_year": 2028,
            "domains": ["ai", "cse"],
            "categories": ["hackathon", "contest", "research"],
        },
    )
    check("register returns 201", r.status_code == 201, f"got {r.status_code} {r.text[:120]}")
    token = r.json()["token"]
    auth = {"Authorization": f"Bearer {token}"}
    check("token issued", bool(token))
    check("domains stored", r.json()["user"]["domains"] == ["ai", "cse"])

    r = client.post("/api/auth/register", json={"email": email, "password": password})
    check("duplicate email rejected", r.status_code == 409, f"got {r.status_code}")

    r = client.post("/api/auth/register", json={"email": "x@y.com", "password": "short"})
    check("weak password rejected", r.status_code == 422, f"got {r.status_code}")

    r = client.post("/api/auth/register", json={"email": "not-an-email", "password": password})
    check("bad email rejected", r.status_code == 422, f"got {r.status_code}")

    print("\n[3] login")
    r = client.post("/api/auth/login", json={"email": email, "password": password})
    check("login succeeds", r.status_code == 200, f"got {r.status_code}")
    r = client.post("/api/auth/login", json={"email": email, "password": "wrong-password"})
    check("wrong password rejected", r.status_code == 401, f"got {r.status_code}")
    r = client.post("/api/auth/login", json={"email": "nobody@example.com", "password": password})
    check(
        "unknown user gives same error as wrong password",
        r.status_code == 401 and "Incorrect email or password" in r.text,
    )

    print("\n[4] auth required")
    check("feed needs a token", client.get("/api/feed").status_code == 401)
    check(
        "garbage token rejected",
        client.get("/api/feed", headers={"Authorization": "Bearer nonsense"}).status_code == 401,
    )

    print("\n[5] personalised feed")
    r = client.get("/api/feed", headers=auth, params={"page_size": 10})
    check("feed returns 200", r.status_code == 200, f"got {r.status_code} {r.text[:120]}")
    feed = r.json()
    check("feed has items", feed["total"] > 0, f"{feed['total']} matching")
    items = feed["items"]
    if items:
        top = items[0]
        print(f"        top: [{top['category_label']}] {top['title'][:58]}")
        print(f"             domains={top['domain_labels']} score={top['score']}")
        check(
            "ranked by score descending",
            all(items[i]["score"] >= items[i + 1]["score"] for i in range(len(items) - 1)),
        )
        check(
            "top item matches a chosen domain or category",
            bool(set(top["domains"]) & {"ai", "cse"}) or top["category"] in
            {"hackathon", "contest", "research"},
        )

        all_events = client.get("/api/status").json()["events"]
        check(
            "'matched' is a real subset, not every event",
            feed["total"] < all_events,
            f"{feed['total']} matched of {all_events}",
        )
        check(
            "every matched item fits a domain or category",
            all(set(i["domains"]) & {"ai", "cse"} or i["category"] in
                {"hackathon", "contest", "research"} for i in items),
        )
        check("events carry a readable source name",
              all(i["source_label"] and i["source_label"] != i["source"] or
                  i["source"] == i["source_label"].lower() for i in items))

    prizes = [i["prize"] for i in client.get(
        "/api/events", params={"category": "hackathon", "page_size": 50}).json()["items"]
        if i["prize"]]
    check("prizes have no '$ ' gap", prizes and not any(p.startswith("$ ") for p in prizes),
          f"e.g. {prizes[:2]}")

    print("\n[6] category filter")
    r = client.get("/api/feed", headers=auth, params={"category": "hackathon"})
    hacks = r.json()
    check("hackathon filter works", all(i["category"] == "hackathon" for i in hacks["items"]),
          f"{hacks['total']} hackathons")

    print("\n[7] personalisation actually changes the feed")
    ai_titles = {i["title"] for i in client.get("/api/feed", headers=auth,
                                                params={"page_size": 20}).json()["items"]}
    client.patch("/api/me", headers=auth, json={"domains": ["medical", "commerce"]})
    med_titles = {i["title"] for i in client.get("/api/feed", headers=auth,
                                                 params={"page_size": 20}).json()["items"]}
    check("different interests give a different feed", ai_titles != med_titles,
          f"{len(ai_titles & med_titles)} overlap of {len(ai_titles)}")
    client.patch("/api/me", headers=auth, json={"domains": ["ai", "cse"]})

    print("\n[8] bookmarks")
    r = client.get("/api/feed", headers=auth, params={"page_size": 5})
    event_id = r.json()["items"][0]["id"]
    check("bookmark added", client.post(f"/api/events/{event_id}/bookmark",
                                        headers=auth).status_code == 200)
    saved = client.get("/api/bookmarks", headers=auth).json()
    check("bookmark listed", saved["total"] == 1 and saved["items"][0]["id"] == event_id)
    check("bookmark flag set", saved["items"][0]["bookmarked"] is True)
    client.post(f"/api/events/{event_id}/bookmark", headers=auth)
    check("double bookmark is idempotent",
          client.get("/api/bookmarks", headers=auth).json()["total"] == 1)
    check("bookmark removed", client.delete(f"/api/events/{event_id}/bookmark",
                                            headers=auth).status_code == 200)
    check("bookmark list empty",
          client.get("/api/bookmarks", headers=auth).json()["total"] == 0)
    check("bookmark on missing event 404s",
          client.post("/api/events/99999999/bookmark", headers=auth).status_code == 404)

    print("\n[9] search and browse")
    r = client.get("/api/events", params={"q": "learning", "page_size": 5})
    check("search works without a token", r.status_code == 200, f"{r.json()['total']} hits")
    r = client.get("/api/events", params={"domain": "ai", "page_size": 5})
    check("domain filter works",
          all("ai" in i["domains"] for i in r.json()["items"]), f"{r.json()['total']} AI items")
    r = client.get("/api/events", params={"q": "'; DROP TABLE events;--"})
    check("sql injection attempt is harmless", r.status_code == 200 and r.json()["total"] == 0)
    check("events survived", client.get("/api/status").json()["events"] > 0)

    print("\n[10] mark as read")
    check("seen recorded",
          client.post(f"/api/events/{event_id}/seen", headers=auth).status_code == 200)

    print("\n[11] device registration")
    check("device token stored",
          client.post("/api/me/device", headers=auth,
                      json={"token": f"fcm-{uuid.uuid4().hex}", "platform": "android"}
                      ).status_code == 200)

    print("\n[11b] background notification check")
    check("needs a token", client.get("/api/notifications/new").status_code == 401)
    first = client.get("/api/notifications/new", headers=auth).json()
    check("first check starts from now: no backlog flood",
          first["count"] == 0 and first["items"] == [] and first["cursor"] > 0,
          f"cursor={first['cursor']}")
    again = client.get("/api/notifications/new", headers=auth,
                       params={"after_id": first["cursor"]}).json()
    check("nothing new right after", again["count"] == 0 and again["cursor"] == first["cursor"])
    # Pretend the phone has never been told about anything. (Not "cursor - 60":
    # ids have gaps, because a duplicate that INSERT OR IGNORE skips still
    # uses up an id, so the last 60 numbers may hold no events at all.)
    back = client.get("/api/notifications/new", headers=auth,
                      params={"after_id": 0, "limit": 3}).json()
    check("older items come back as new", back["count"] > 0, f"{back['count']} matched")
    check("limit respected", len(back["items"]) <= 3)
    check("only matching items",
          all(set(i["domains"]) & {"ai", "cse"} or i["category"] in
              {"hackathon", "contest", "research"} for i in back["items"]))
    check("best match first",
          all(back["items"][i]["score"] >= back["items"][i + 1]["score"]
              for i in range(len(back["items"]) - 1)))
    check("push status reported", "enabled" in client.get("/api/status").json()["push"])

    print("\n[12] admin endpoints")
    check("admin needs the token",
          client.post("/api/admin/collect").status_code == 403)
    r = client.post("/api/admin/collect", headers={"X-Admin-Token": ADMIN},
                    params={"source": "codeforces"})
    check("admin collect runs", r.status_code == 200, str(r.json())[:90])
    check("unknown source 404s",
          client.post("/api/admin/collect", headers={"X-Admin-Token": ADMIN},
                      params={"source": "nope"}).status_code == 404)

    print("\n[13] status")
    status = client.get("/api/status").json()
    check("collector is running", status["collector"]["running"] is True)
    check("sources registered", status["registered_sources"] >= 15,
          f"{status['registered_sources']} sources")
    print(f"        {status['events']} events  |  by category: {status['events_by_category']}")

    print("\n[13b] compression")
    with client.stream("GET", "/api/feed", headers={**auth, "Accept-Encoding": "gzip"},
                       params={"page_size": 20}) as r:
        wire = sum(len(chunk) for chunk in r.iter_raw())
        encoding = r.headers.get("content-encoding")
    plain = len(client.get("/api/feed", headers={**auth, "Accept-Encoding": "identity"},
                           params={"page_size": 20}).content)
    check("feed is gzipped when the client asks", encoding == "gzip", f"{encoding}")
    check("compressed feed is under half the size", wire < plain / 2,
          f"{plain} B -> {wire} B")
    check("uncompressed still works for clients that don't ask",
          client.get("/api/feed", headers={**auth, "Accept-Encoding": "identity"})
          .headers.get("content-encoding") is None)
    tiny = client.get("/healthz", headers={"Accept-Encoding": "gzip"})
    check("tiny replies are not compressed", tiny.headers.get("content-encoding") is None)

    print("\n[14] account deletion")
    check("delete succeeds", client.delete("/api/me", headers=auth).status_code == 200)
    check("token dead after delete", client.get("/api/me", headers=auth).status_code == 401)
    check("cannot log back in",
          client.post("/api/auth/login",
                      json={"email": email, "password": password}).status_code == 401)

    print(f"\n{'=' * 52}\n  {passed} passed, {failed} failed\n{'=' * 52}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
