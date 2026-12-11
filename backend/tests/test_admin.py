"""The owner portal: who can reach it, what it can do, what it records."""
from __future__ import annotations

from sqlalchemy import select

from app import cli
from app.core.models import AuditLog, Plan, User

from .conftest import PASSWORD, make_owner, register, seed_events


def test_only_owners_can_use_admin_routes(client):
    _, student = register(client)
    for path in ("/api/admin/dashboard", "/api/admin/users", "/api/admin/events",
                 "/api/admin/sources", "/api/admin/plans", "/api/admin/audit"):
        assert client.get(path).status_code == 401  # not signed in
        assert client.get(path, headers=student).status_code == 403  # signed in, but a student


def test_there_is_no_way_to_become_owner_over_the_api(client, db):
    user, headers = register(client)
    r = client.patch("/api/me", headers=headers, json={"role": "owner", "is_active": True})
    assert r.status_code == 200 and r.json()["role"] == "student"
    reg = client.post("/api/auth/register", json={"email": "sneaky@example.com", "password": PASSWORD, "role": "owner"})
    assert reg.json()["user"]["role"] == "student"


def test_admin_page_is_served_with_a_strict_policy(client):
    r = client.get("/admin")
    assert r.status_code == 200 and "StudentPulse Admin" in r.text
    csp = r.headers["content-security-policy"]
    assert "default-src 'none'" in csp and "connect-src 'self'" in csp and "frame-ancestors 'none'" in csp
    assert "innerHTML" not in r.text  # titles from the internet are never parsed as HTML


def test_security_headers_everywhere(client):
    r = client.get("/healthz")
    assert r.headers["x-content-type-options"] == "nosniff" and r.headers["x-frame-options"] == "DENY"
    assert r.headers["referrer-policy"] == "no-referrer"
    https = client.get("/healthz", headers={"X-Forwarded-Proto": "https"})
    assert "max-age" in https.headers["strict-transport-security"]


def test_public_status_leaks_nothing_operational(client):
    status = client.get("/api/status").json()
    assert set(status) == {"ok", "email_verification", "password_reset", "events", "registered_sources", "collector", "push", "payments"}
    assert "users" not in status and "recent_runs" not in status


def test_dashboard_numbers(client):
    seed_events()
    register(client, "a@example.com"); register(client, "b@example.com")
    owner = make_owner(client)
    d = client.get("/api/admin/dashboard", headers=owner).json()
    assert d["students"] == 2 and d["premium_students"] == 0 and d["events_total"] == 4
    assert d["events_unverified"] == 1 and d["conversion_percent"] == 0.0


def test_disabling_a_user_signs_them_out_at_once(client, db):
    user, headers = register(client)
    owner = make_owner(client)
    r = client.post(f"/api/admin/users/{user['id']}", headers=owner, json={"action": "disable"})
    assert r.status_code == 200 and r.json()["is_active"] is False
    assert client.get("/api/me", headers=headers).status_code == 401  # existing token dies
    login = client.post("/api/auth/login", json={"email": "student@example.com", "password": PASSWORD})
    assert login.status_code == 403
    client.post(f"/api/admin/users/{user['id']}", headers=owner, json={"action": "enable"})
    assert client.post("/api/auth/login", json={"email": "student@example.com", "password": PASSWORD}).status_code == 200


def test_owner_can_grant_and_remove_premium(client):
    user, headers = register(client)
    owner = make_owner(client)
    client.post(f"/api/admin/users/{user['id']}", headers=owner, json={"action": "grant_premium", "days": 30})
    assert client.get("/api/me", headers=headers).json()["is_premium"] is True
    client.post(f"/api/admin/users/{user['id']}", headers=owner, json={"action": "revoke_premium"})
    assert client.get("/api/me", headers=headers).json()["is_premium"] is False
    assert client.post(f"/api/admin/users/{user['id']}", headers=owner,
                       json={"action": "grant_premium", "days": 99999}).status_code == 422


def test_owner_cannot_lock_themselves_out_or_touch_other_owners(client, db):
    owner = make_owner(client)
    me = db.scalar(select(User).where(User.email == "owner@example.com"))
    assert client.post(f"/api/admin/users/{me.id}", headers=owner, json={"action": "disable"}).status_code == 400
    assert client.delete(f"/api/admin/users/{me.id}", headers=owner).status_code == 400
    assert client.post("/api/admin/users/9999", headers=owner, json={"action": "disable"}).status_code == 404
    assert client.post(f"/api/admin/users/{me.id}", headers=owner, json={"action": "explode"}).status_code == 422


def test_owner_can_delete_a_student_and_it_is_recorded(client, db):
    user, _ = register(client)
    owner = make_owner(client)
    assert client.delete(f"/api/admin/users/{user['id']}", headers=owner).status_code == 200
    assert db.scalar(select(User).where(User.id == user["id"])) is None
    assert db.scalar(select(AuditLog).where(AuditLog.action == "admin.user.deleted")) is not None


def test_user_list_never_exposes_password_material(client):
    register(client)
    owner = make_owner(client)
    text = client.get("/api/admin/users", headers=owner).text
    assert "password" not in text.lower() and "pbkdf2" not in text


def test_hiding_an_event_is_reversible_and_audited(client, db):
    ids = seed_events()
    owner = make_owner(client)
    assert client.post(f"/api/admin/events/{ids[0]}", headers=owner, json={"active": False}).json()["active"] is False
    assert client.get("/api/events", params={"q": "Global AI"}).json()["total"] == 0
    assert client.get("/api/admin/events", headers=owner, params={"only": "hidden"}).json()["total"] == 1
    client.post(f"/api/admin/events/{ids[0]}", headers=owner, json={"active": True})
    assert client.get("/api/events", params={"q": "Global AI"}).json()["total"] == 1
    actions = [a.action for a in db.scalars(select(AuditLog).order_by(AuditLog.id))]
    assert "admin.event.hidden" in actions and "admin.event.restored" in actions


def test_unverified_filter_finds_off_site_links(client):
    seed_events()
    owner = make_owner(client)
    rows = client.get("/api/admin/events", headers=owner, params={"only": "unverified"}).json()
    assert rows["total"] == 1 and "outside the source" in rows["events"][0]["verification_note"]


def test_plan_prices_can_be_changed_with_validation(client, db):
    owner = make_owner(client)
    assert client.post("/api/admin/plans/monthly", headers=owner, json={"price_rupees": 59}).json()["price_rupees"] == 59
    assert db.get(Plan, "monthly").price_paise == 5900
    assert client.post("/api/admin/plans/monthly", headers=owner, json={"price_rupees": -5}).status_code == 422
    assert client.post("/api/admin/plans/nope", headers=owner, json={"price_rupees": 5}).status_code == 404


def test_source_health_lists_every_source(client):
    owner = make_owner(client)
    sources = client.get("/api/admin/sources", headers=owner).json()["sources"]
    assert len(sources) >= 15 and {"name", "last_run", "recent_failures"} <= set(sources[0])


def test_audit_log_is_readable_filterable_and_has_no_edit_route(client):
    register(client)
    client.post("/api/auth/login", json={"email": "student@example.com", "password": "wrong-wrong-wrong"})
    owner = make_owner(client)
    log = client.get("/api/admin/audit", headers=owner, params={"action": "login.failed"}).json()
    assert log["total"] == 1 and log["entries"][0]["target"] == "student@example.com"
    for method in ("post", "put", "patch", "delete"):
        assert getattr(client, method)("/api/admin/audit", headers=owner).status_code in (404, 405)


def test_owner_login_is_audited(client, db):
    make_owner(client)
    assert db.scalar(select(AuditLog).where(AuditLog.action == "login.owner")) is not None


# --- command line -------------------------------------------------------------------------------

def test_cli_creates_and_lists_owners(monkeypatch, capsys, db):
    monkeypatch.setattr(cli, "_ask_password", lambda: "a-very-long-passphrase")
    assert cli.main(["create-owner", "boss@example.com"]) == 0
    assert cli.main(["list-owners"]) == 0
    assert "boss@example.com" in capsys.readouterr().out
    assert cli.main(["create-owner", "not-an-email"]) == 2


def test_cli_password_reset_signs_everyone_out(client, monkeypatch):
    _, headers = register(client)
    monkeypatch.setattr(cli, "_ask_password", lambda: "a-new-secure-passphrase")
    assert cli.main(["reset-password", "student@example.com"]) == 0
    assert client.get("/api/me", headers=headers).status_code == 401
    assert client.post("/api/auth/login", json={"email": "student@example.com", "password": "a-new-secure-passphrase"}).status_code == 200
    assert cli.main(["reset-password", "ghost@example.com"]) == 1


def test_cli_imports_accounts_from_the_first_version(tmp_path, client):
    """The first version stored data in a SQLite file with a different layout."""
    import sqlite3

    legacy = tmp_path / "studentpulse.db"
    con = sqlite3.connect(legacy)
    con.executescript("""
        CREATE TABLE users (id INTEGER PRIMARY KEY, email TEXT, password_hash TEXT, name TEXT,
            institution TEXT, graduation_year INTEGER, domains TEXT, categories TEXT,
            created_at TEXT, last_seen_at TEXT);
        CREATE TABLE events (id INTEGER PRIMARY KEY, url TEXT, title TEXT);
        CREATE TABLE bookmarks (user_id INTEGER, event_id INTEGER);
    """)
    from app.core.security import hash_password
    con.execute("INSERT INTO users VALUES (1, 'Old.Student@Example.com', ?, 'Old Student', 'College', 2027, "
                "'[\"ai\"]', '[\"hackathon\"]', '2026-12-04T17:08:48+00:00', NULL)", (hash_password(PASSWORD),))
    con.execute("INSERT INTO events VALUES (1, 'https://devpost.com/ai-hack', 'Global AI Hackathon')")
    con.execute("INSERT INTO bookmarks VALUES (1, 1)")
    con.commit(); con.close()
    seed_events()  # the collector has "re-gathered" the saved item

    assert cli.main(["import-legacy", str(legacy)]) == 0
    login = client.post("/api/auth/login", json={"email": "old.student@example.com", "password": PASSWORD})
    assert login.status_code == 200  # same password, no reset needed
    assert login.json()["user"]["domains"] == ["ai"]
    headers = {"Authorization": f"Bearer {login.json()['token']}"}
    assert client.get("/api/bookmarks", headers=headers).json()["total"] == 1

    assert cli.main(["import-legacy", str(legacy)]) == 0  # running again changes nothing
    assert client.post("/api/auth/login", json={"email": "old.student@example.com", "password": PASSWORD}).status_code == 200
    assert cli.main(["import-legacy", str(tmp_path / "missing.db")]) == 1
    junk = tmp_path / "junk.db"; junk.write_text("not a database")
    assert cli.main(["import-legacy", str(junk)]) == 1


def test_setup_connection_failures_get_one_clear_line():
    from app.cli import _connection_hint

    assert "Reset database password" in _connection_hint(
        'FATAL:  password authentication failed for user "postgres"')
    assert "postgres.<project-ref>" in _connection_hint("FATAL: Tenant or user not found")
    assert _connection_hint("some other error") is None

