"""supabase/schema.sql against a real PostgreSQL.

Skipped unless SUPABASE_TEST_PG_URL names a PostgreSQL server where these
tests may create and drop a scratch database, e.g.

    SUPABASE_TEST_PG_URL=postgresql://postgres@127.0.0.1:54329/postgres

A stand-in for Supabase's auth schema (tests/supabase_auth_stub.sql) is
loaded first. Each test signs in as a student exactly the way PostgREST
does: SET ROLE authenticated plus the JWT's `sub` claim.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

PG_URL = os.environ.get("SUPABASE_TEST_PG_URL", "")
pytestmark = pytest.mark.skipif(not PG_URL, reason="set SUPABASE_TEST_PG_URL to run")

if PG_URL:
    import psycopg
    from psycopg import errors

BACKEND = Path(__file__).resolve().parent.parent
STUB = Path(__file__).with_name("supabase_auth_stub.sql")

# Every field the app's Event.fromJson reads.
EVENT_KEYS = {
    "id", "title", "summary", "short_summary", "url", "source", "source_label",
    "category", "category_label", "domains", "domain_labels", "organizer",
    "location", "mode", "prize", "eligibility", "verified", "verification_note",
    "deadline", "starts_at", "published_at", "first_seen_at", "bookmarked", "score",
    "updated_at", "last_verified_at", "closed_at", "status", "application_url", "details", "also_listed",
}
USER_KEYS = {
    "id", "email", "name", "institution", "graduation_year", "domains", "categories",
    "degree", "department", "academic_year", "skills",
    "created_at", "role", "is_premium", "premium_until", "domain_limit",
}


def _with_db(url: str, name: str) -> str:
    base, _, _ = url.rpartition("/")
    return f"{base}/{name}"


def _setup(db_url: str) -> subprocess.CompletedProcess:
    env = dict(os.environ)
    env["DATABASE_URL"] = db_url
    env["STUDENTPULSE_COLLECTOR"] = "0"
    return subprocess.run(
        [sys.executable, "-m", "app.cli", "supabase-setup"],
        cwd=BACKEND, env=env, capture_output=True, text=True, timeout=300,
    )


@pytest.fixture(scope="module")
def db_url():
    name = f"sp_test_{uuid.uuid4().hex[:10]}"
    with psycopg.connect(PG_URL, autocommit=True) as admin:
        # Roles are cluster-wide: tolerate leftovers from an earlier run.
        for role in ("anon", "authenticated", "service_role"):
            admin.execute(
                f"do $$ begin if not exists (select 1 from pg_roles where rolname = '{role}') "
                f"then create role {role} nologin; end if; end $$"
            )
        admin.execute(f'create database "{name}"')
    url = _with_db(PG_URL, name)
    stub = STUB.read_text(encoding="utf-8")
    stub = "\n".join(line for line in stub.splitlines() if not line.startswith("create role"))
    with psycopg.connect(url, autocommit=True) as conn:
        conn.execute(stub)
    result = _setup(url)
    assert result.returncode == 0, result.stdout + result.stderr
    yield url
    with psycopg.connect(PG_URL, autocommit=True) as admin:
        admin.execute(f'drop database "{name}" with (force)')


@pytest.fixture
def conn(db_url):
    with psycopg.connect(db_url, autocommit=True) as c:
        c.execute("delete from auth.users")
        c.execute("delete from public.event_domains")
        c.execute("delete from public.events")
        yield c


def _signup(conn, email: str, **meta) -> str:
    row = conn.execute(
        "insert into auth.users (email, raw_user_meta_data) values (%s, %s) returning id",
        (email, json.dumps(meta)),
    ).fetchone()
    return str(row[0])


def _as(conn, user_id: str | None, sql: str, params=()):
    """Run one statement as the API would for this student (None = anon)."""
    with conn.transaction():
        conn.execute("set local role " + ("authenticated" if user_id else "anon"))
        if user_id:
            conn.execute("select set_config('request.jwt.claim.sub', %s, true)", (user_id,))
        return conn.execute(sql, params).fetchone()[0]


_hash = iter(range(10**9))


def _event(conn, title: str, category: str, domains: list[str], *, days_old: float = 0,
           deadline_in_days: float | None = None, summary: str = "", active: bool = True) -> int:
    now = datetime.now(timezone.utc)
    published = now - timedelta(days=days_old)
    deadline = now + timedelta(days=deadline_in_days) if deadline_in_days is not None else None
    event_id = conn.execute(
        """insert into public.events
           (content_hash, source, title, summary, short_summary, url, category, organizer,
            location, mode, prize, eligibility, deadline, published_at, first_seen_at,
            verified, verification_note, active)
           values (%s, 'devpost', %s, %s, '', 'https://example.com', %s, 'Org', 'Online', 'online',
                   '$ 500', '', %s, %s, %s, true, 'ok', %s)
           returning id""",
        (f"h{next(_hash)}", title, summary, category, deadline, published, published, active),
    ).fetchone()[0]
    for rank, domain in enumerate(domains):
        conn.execute(
            "insert into public.event_domains (event_id, domain, rank) values (%s, %s, %s)",
            (event_id, domain, rank),
        )
    return event_id


# --- security ------------------------------------------------------------------

def test_setup_is_repeatable(db_url):
    again = _setup(db_url)
    assert again.returncode == 0, again.stdout + again.stderr


@pytest.mark.parametrize("table", ["events", "users", "sp_profiles", "sp_saved", "sp_labels", "audit_log", "sp_sources", "collector_runs", "sp_event_reports", "source_cursors", "sp_publishers", "sp_publisher_deliveries", "sp_publisher_requests", "sp_submissions", "sp_websub_subscriptions", "sp_inbound", "sp_devices", "sp_notify_settings", "sp_notification_outbox"])
@pytest.mark.parametrize("role_is_user", [False, True])
def test_no_table_is_reachable_through_the_api(conn, table, role_is_user):
    user = _signup(conn, "a@example.com") if role_is_user else None
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, user, f"select count(*) from public.{table}")


def test_anon_can_read_taxonomy_but_nothing_personal(conn):
    taxonomy = _as(conn, None, "select public.sp_taxonomy()")
    assert taxonomy["free_domain_limit"] is None
    assert {"key": "ai", "label": "Artificial Intelligence"} in taxonomy["domains"]
    assert any(c["key"] == "hackathon" for c in taxonomy["categories"])
    for call in ("public.sp_me()", "public.sp_feed()", "public.sp_delete_me()"):
        with pytest.raises(errors.InsufficientPrivilege):
            _as(conn, None, f"select {call}")


def test_helpers_are_not_callable_from_the_api(conn):
    user = _signup(conn, "a@example.com")
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, user, "select public.sp_profile_for_me()")
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, user, "select public.sp_setting_int('free_domain_limit', 3)")


# --- accounts ----------------------------------------------------------------------

def test_signup_metadata_becomes_a_clean_profile(conn):
    user = _signup(conn, "a@example.com", name="Asha", institution="IIT", graduation_year="2027",
                   domains=["ai", "bogus", "cse", "ai", "ece", "mech"], categories=["hackathon", "nope"],
                   degree=" B.Tech ", department="Computer Science", academic_year="3rd year",
                   skills=["Python", " python ", "", "Flutter", "x" * 60])
    me = _as(conn, user, "select public.sp_me()")
    assert set(me) == USER_KEYS
    assert me["degree"] == "B.Tech" and me["department"] == "Computer Science"
    assert me["academic_year"] == "3rd year"
    assert me["skills"] == ["Python", "Flutter", "x" * 40]  # trimmed, repeats in any case dropped
    assert me["id"] == user and me["email"] == "a@example.com"
    assert me["name"] == "Asha" and me["graduation_year"] == 2027
    assert me["domains"] == ["ai", "cse", "ece"]  # unknown and duplicates dropped
    assert me["categories"] == ["hackathon"]
    assert me["is_premium"] is False and me["domain_limit"] is None


def test_bad_signup_metadata_never_blocks_the_account(conn):
    user = _signup(conn, "b@example.com", graduation_year="not a year", domains="ai", skills="python")
    me = _as(conn, user, "select public.sp_me()")
    assert me["graduation_year"] is None and me["domains"] == []
    assert me["skills"] == [] and me["degree"] == "" and me["academic_year"] == ""


def test_update_profile_allows_all_domains_with_request_cap(conn):
    user = _signup(conn, "a@example.com")
    me = _as(conn, user, "select public.sp_update_profile(%s::jsonb)",
             (json.dumps({"name": " Ravi ", "domains": ["ai", "cse"], "categories": ["contest"]}),))
    assert me["name"] == "Ravi" and me["domains"] == ["ai", "cse"] and me["categories"] == ["contest"]
    result = _as(conn, user, "select public.sp_update_profile(%s::jsonb)",
            (json.dumps({"domains": ["ai", "cse", "ece", "mechanical"]}),))
    assert len(result["domains"]) == 4
    with pytest.raises(errors.InvalidParameterValue, match="Too many domain values"):
        _as(conn, user, "select public.sp_update_profile(%s::jsonb)", (json.dumps({"domains": ["ai"] * 257}),))


def test_update_profile_details_and_skills(conn):
    user = _signup(conn, "a@example.com", degree="BCA", skills=["SQL"])
    me = _as(conn, user, "select public.sp_update_profile(%s::jsonb)",
             (json.dumps({"degree": " B.Sc ", "department": "Physics", "academic_year": "1st year",
                          "skills": [f"skill {i}" for i in range(25)] + ["SKILL 1"]}),))
    assert me["degree"] == "B.Sc" and me["department"] == "Physics" and me["academic_year"] == "1st year"
    assert me["skills"] == [f"skill {i}" for i in range(20)]  # at most 20, repeats dropped
    # Fields that are not sent stay as they were.
    me = _as(conn, user, "select public.sp_update_profile(%s::jsonb)", (json.dumps({"name": "Ravi"}),))
    assert me["degree"] == "B.Sc" and len(me["skills"]) == 20
    # A non-list leaves skills alone; an empty list clears them.
    me = _as(conn, user, "select public.sp_update_profile(%s::jsonb)", (json.dumps({"skills": "Go"}),))
    assert len(me["skills"]) == 20
    me = _as(conn, user, "select public.sp_update_profile(%s::jsonb)", (json.dumps({"skills": []}),))
    assert me["skills"] == []


def test_skills_helper_is_not_callable_from_the_api(conn):
    user = _signup(conn, "a@example.com")
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, user, "select public.sp_clean_skills('[\"a\"]'::jsonb)")


def test_delete_me_removes_everything(conn):
    user = _signup(conn, "a@example.com")
    event = _event(conn, "Hack", "hackathon", ["ai"])
    _as(conn, user, "select public.sp_save(%s)", (event,))
    _as(conn, user, "select public.sp_delete_me()")
    assert conn.execute("select count(*) from auth.users").fetchone()[0] == 0
    assert conn.execute("select count(*) from public.sp_profiles").fetchone()[0] == 0
    assert conn.execute("select count(*) from public.sp_saved").fetchone()[0] == 0


# --- feed -----------------------------------------------------------------------------

def test_feed_ranks_matches_and_matches_the_app_shape(conn):
    user = _signup(conn, "a@example.com", domains=["ai"], categories=["hackathon"])
    best = _event(conn, "AI hackathon", "hackathon", ["ai"], days_old=1)
    older = _event(conn, "Old AI hackathon", "hackathon", ["ai"], days_old=10)
    _event(conn, "Law news", "news", ["law"], days_old=0)  # no match: hidden
    feed = _as(conn, user, "select public.sp_feed(null, 1, 20)")
    assert [e["id"] for e in feed["items"]] == [best, older]
    assert feed["total"] == 2 and feed["has_more"] is False and feed["page"] == 1
    item = feed["items"][0]
    assert set(item) == EVENT_KEYS
    assert item["category_label"] and item["domain_labels"] == ["Artificial Intelligence"]
    assert item["source_label"] != "devpost"  # label comes from the collector registry
    assert item["prize"] == "$500"
    assert item["published_at"].endswith("+00:00") and "T" in item["published_at"]
    assert 27 < item["score"] < 28.1  # 10 + 4 (first domain) + 6 (category) + ~7.4 fresh


def test_feed_falls_back_when_nothing_matches(conn):
    user = _signup(conn, "a@example.com", domains=["law"])
    only = _event(conn, "AI thing", "news", ["ai"])
    feed = _as(conn, user, "select public.sp_feed()")
    assert [e["id"] for e in feed["items"]] == [only]


def test_feed_paging_and_category(conn):
    user = _signup(conn, "a@example.com")
    ids = [_event(conn, f"N{i}", "news", ["ai"], days_old=i) for i in range(5)]
    _event(conn, "C", "contest", ["ai"])
    first = _as(conn, user, "select public.sp_feed('news', 1, 2)")
    second = _as(conn, user, "select public.sp_feed('news', 3, 2)")
    assert [e["id"] for e in first["items"]] == ids[:2] and first["has_more"] is True
    assert [e["id"] for e in second["items"]] == ids[4:] and second["has_more"] is False
    assert first["total"] == 5


def test_inactive_and_stale_events_are_hidden(conn):
    user = _signup(conn, "a@example.com")
    _event(conn, "Gone", "news", ["ai"], active=False)
    _event(conn, "Ancient", "news", ["ai"], days_old=400)
    still_open = _event(conn, "Ancient but open", "news", ["ai"], days_old=400, deadline_in_days=5)
    feed = _as(conn, user, "select public.sp_feed()")
    assert [e["id"] for e in feed["items"]] == [still_open]


def test_search_treats_wildcards_as_text(conn):
    user = _signup(conn, "a@example.com")
    hit = _event(conn, "100% free hackathon", "hackathon", ["ai"])
    _event(conn, "100 free things", "hackathon", ["ai"])
    found = _as(conn, user, "select public.sp_events(%s)", ("100%",))
    assert [e["id"] for e in found["items"]] == [hit]
    by_domain = _as(conn, user, "select public.sp_events(null, null, 'ai')")
    assert by_domain["total"] == 2


def test_calendar_lists_soonest_first(conn):
    user = _signup(conn, "a@example.com")
    later = _event(conn, "Later", "contest", ["ai"], deadline_in_days=20)
    soon = _event(conn, "Soon", "contest", ["ai"], deadline_in_days=2)
    _event(conn, "Past", "contest", ["ai"], deadline_in_days=-1)
    cal = _as(conn, user, "select public.sp_calendar(60, 1, 50)")
    assert [e["id"] for e in cal["items"]] == [soon, later]


# --- saved, seen, notifications --------------------------------------------------------

def test_saved_items_are_private(conn):
    asha = _signup(conn, "a@example.com")
    ravi = _signup(conn, "r@example.com")
    event = _event(conn, "Hack", "hackathon", ["ai"])
    _as(conn, asha, "select public.sp_save(%s)", (event,))
    _as(conn, asha, "select public.sp_save(%s)", (event,))  # twice is fine
    assert _as(conn, asha, "select public.sp_saved_list()")["total"] == 1
    assert _as(conn, asha, "select public.sp_event(%s)", (event,))["bookmarked"] is True
    assert _as(conn, ravi, "select public.sp_saved_list()")["total"] == 0
    assert _as(conn, ravi, "select public.sp_event(%s)", (event,))["bookmarked"] is False
    _as(conn, asha, "select public.sp_unsave(%s)", (event,))
    assert _as(conn, asha, "select public.sp_saved_list()")["items"] == []


def test_missing_event_is_a_clear_error(conn):
    user = _signup(conn, "a@example.com")
    with pytest.raises(errors.RaiseException, match="Event not found"):
        _as(conn, user, "select public.sp_event(987654)")
    with pytest.raises(errors.RaiseException):
        _as(conn, user, "select public.sp_save(987654)")


def test_mark_seen_is_idempotent(conn):
    user = _signup(conn, "a@example.com")
    event = _event(conn, "Hack", "hackathon", ["ai"])
    _as(conn, user, "select public.sp_mark_seen(%s)", (event,))
    _as(conn, user, "select public.sp_mark_seen(%s)", (event,))
    assert conn.execute("select count(*) from public.sp_seen").fetchone()[0] == 1


def test_new_for_me_cursor(conn):
    user = _signup(conn, "a@example.com", domains=["ai"])
    _event(conn, "Before", "news", ["ai"])
    start = _as(conn, user, "select public.sp_new_for_me()")
    assert start["count"] == 0 and start["items"] == [] and start["cursor"] > 0
    match = _event(conn, "New AI", "news", ["ai"])
    _event(conn, "New law", "news", ["law"])
    new = _as(conn, user, "select public.sp_new_for_me(%s, 5)", (start["cursor"],))
    assert new["count"] == 1 and [e["id"] for e in new["items"]] == [match]
    assert new["cursor"] > start["cursor"] and new["reminder"] is None
    again = _as(conn, user, "select public.sp_new_for_me(%s, 5)", (new["cursor"],))
    assert again["count"] == 0


def test_filtered_discovery_composes_mode_date_category_and_domain(conn):
    user = _signup(conn, "discover@example.com")
    match = _event(conn, "Match", "hackathon", ["ai"], days_old=2)
    _event(conn, "Old", "hackathon", ["ai"], days_old=30)
    wrong_mode = _event(conn, "Offline", "hackathon", ["ai"], days_old=2)
    conn.execute("update public.events set mode='offline' where id=%s", (wrong_mode,))
    _event(conn, "Wrong domain", "hackathon", ["law"], days_old=2)
    _event(conn, "News", "news", ["ai"], days_old=2)
    now = datetime.now(timezone.utc)
    result = _as(conn, user, "select public.sp_events_filtered(p_category => 'hackathon', p_domain => 'ai', p_mode => 'online', p_from => %s, p_to => %s)", (now - timedelta(days=7), now))
    assert [e["id"] for e in result["items"]] == [match]
    assert result["total"] == 1
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, None, "select public.sp_events_filtered()")


def test_filtered_saved_is_private_and_paginated(conn):
    user = _signup(conn, "saved-filter@example.com")
    other = _signup(conn, "other-filter@example.com")
    hack = _event(conn, "Hack", "hackathon", ["ai"])
    news = _event(conn, "News", "news", ["ai"])
    for event_id in (hack, news):
        _as(conn, user, "select public.sp_save(%s)", (event_id,))
    _as(conn, other, "select public.sp_save(%s)", (news,))
    result = _as(conn, user, "select public.sp_saved_filtered(p_category => 'hackathon')")
    assert [e["id"] for e in result["items"]] == [hack]
    assert result["total"] == 1
    assert _as(conn, other, "select public.sp_saved_filtered(p_category => 'hackathon')")["items"] == []
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, None, "select public.sp_saved_filtered()")


def _create_goal(conn, uid, days=4, key=None):
    key = key or str(uuid.uuid4())
    goal = {"domain":"python","objective":"Learn Python","duration":days,"daily_minutes":60,
            "start_date":"2026-12-21","reminder":"09:00"}
    plan = {"days":[{"day_number":i+1,"tasks":[{"title":"Practice","type":"project" if i==days-1 else "practice","duration_minutes":60}]} for i in range(days)]}
    return conn.execute("select sp_goal_create(%s,%s,%s::jsonb,%s::jsonb,'template')",
                        (uid,key,json.dumps(goal),json.dumps(plan))).fetchone()[0]


def test_goals_privacy_and_lifecycle(conn):
    a,b = _signup(conn,"goal-a@example.invalid"),_signup(conn,"goal-b@example.invalid")
    g=_create_goal(conn,a,365)
    gid=g["id"]
    assert g["status"]=="draft"
    assert len(g["plan"]["days"])==365
    assert _as(conn,b,"select sp_goals_list()")["items"]==[]
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,b,"select sp_goal_status(%s,'active')",(gid,))
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,a,"select sp_goal_create(%s,%s,'{}','{}','template')",(a,str(uuid.uuid4())))
    _as(conn,a,"select sp_goal_status(%s,'active')",(gid,))
    _as(conn,a,"select sp_goal_task_state(%s,365,0,'completed',null,'late day first')",(gid,))
    assert _as(conn,a,"select sp_goals_list()")["items"][0]["progress"][0]["day"]==365
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,b,"select sp_goal_task_state(%s,1,0,'completed',null,'')",(gid,))
    with pytest.raises(errors.UniqueViolation):
        _create_goal(conn,a)
    _as(conn,a,"select sp_goal_status(%s,'paused')",(gid,))
    with pytest.raises(errors.UniqueViolation):
        _create_goal(conn,a)
    _as(conn,a,"select sp_goal_status(%s,'active')",(gid,))
    with pytest.raises(errors.RaiseException):
        _as(conn,a,"select sp_goal_status(%s,'completed')",(gid,))
    _as(conn,b,"select sp_goal_delete(%s)",(gid,))
    assert len(_as(conn,a,"select sp_goals_list()")["items"])==1
    _as(conn,a,"select sp_goal_delete(%s)",(gid,))
    assert _as(conn,a,"select sp_goals_list()")["items"]==[]
    assert _create_goal(conn,a)["duration"]==4


def test_goals_completion_timer_resources_and_permissions(conn):
    a,b = _signup(conn,"goal-c@example.invalid"),_signup(conn,"goal-d@example.invalid")
    gid=_create_goal(conn,a)["id"]
    _as(conn,a,"select sp_goal_status(%s,'active')",(gid,))
    _as(conn,a,"select sp_goal_task_state(%s,1,0,'not_started',null,'Keep this note')",(gid,))
    assert _as(conn,a,"select sp_goals_list()")["items"][0]["progress"][0]["note"]=="Keep this note"
    _as(conn,a,"select sp_goal_task_state(%s,1,0,'rescheduled','2026-12-26','Keep this note')",(gid,))
    assert not _as(conn,a,"select sp_goal_reminder('2026-12-21','09:00')")["due"]
    assert _as(conn,a,"select sp_goal_reminder('2026-12-26','09:00')")["due"]
    with pytest.raises(errors.RaiseException):
        _as(conn,a,"select sp_goal_task_state(%s,4,0,'skipped',null,'')",(gid,))
    _as(conn,a,"select sp_goal_timer(%s,1,0,'start',0)",(gid,))
    _as(conn,a,"select sp_goal_timer(%s,1,0,'pause',0)",(gid,))
    _as(conn,a,"select sp_goal_timer(%s,1,0,'resume',0)",(gid,))
    _as(conn,a,"select sp_goal_timer(%s,1,0,'stop',0)",(gid,))
    _as(conn,a,"select sp_goal_timer(%s,2,0,'manual',120)",(gid,))
    for day in (4,2,1,3):
        _as(conn,a,"select sp_goal_task_state(%s,%s,0,'completed',null,'')",(gid,day))
    _as(conn,a,"select sp_goal_status(%s,'completed')",(gid,))
    assert _create_goal(conn,a)["status"]=="draft"
    assert len(_as(conn,a,"select sp_goals_list()")["items"])==2
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,b,"select sp_goal_activity(%s)",(gid,))
    assert len(_as(conn,a,"select sp_goal_activity(%s)",(gid,))["sessions"])==2
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,a,"select count(*) from sp_goals")
    conn.execute("delete from auth.users where id=%s",(a,))
    assert conn.execute("select count(*) from sp_goals where user_id=%s",(a,)).fetchone()[0]==0
    assert conn.execute("select count(*) from sp_goal_sessions where goal_id=%s",(gid,)).fetchone()[0]==0


def test_ai_quota_atomic_and_permission_reset(conn):
    a=_signup(conn,"goal-e@example.invalid")
    conn.execute("update sp_profiles set premium_until=now()+interval '1 day' where user_id=%s",(a,))
    conn.execute("update sp_ai_feature_config set enabled=true,pro_limit=1 where feature='goal_planner'")
    def reserve(key):
        return conn.execute("select sp_ai_reserve(%s,%s,'goal_planner','mock','mock-v1',0,0,0)",(a,key)).fetchone()[0]["status"]
    first=str(uuid.uuid4())
    try:
        assert reserve(first)=="reserved"
        assert reserve(first)=="pending"
        assert reserve(str(uuid.uuid4()))=="busy"
        conn.execute("select sp_ai_finish(%s,%s,true,10,20)",(a,first))
        assert reserve(str(uuid.uuid4()))=="quota"
        # Reapply exactly as hourly collection does, then check client grants.
        repo=BACKEND.parent
        conn.execute((repo/"supabase/schema.sql").read_text())
        for migration in sorted((repo/"supabase/migrations").glob("*.sql")):
            conn.execute(migration.read_text())
        assert _as(conn,a,"select sp_goals_list()")["items"]==[]
        with pytest.raises(errors.InsufficientPrivilege):
            _as(conn,a,"select sp_ai_reserve(%s,%s,'goal_planner','mock','mock-v1',0,0,0)",(a,str(uuid.uuid4())))
        with pytest.raises(errors.InsufficientPrivilege):
            _as(conn,None,"select sp_goals_list()")
    finally:
        conn.execute("update sp_ai_feature_config set enabled=false,pro_limit=5 where feature='goal_planner'")


def test_goal_concurrent_creation(conn,db_url):
    from concurrent.futures import ThreadPoolExecutor
    a = _signup(conn,"goal-race@example.invalid")
    def create():
        with psycopg.connect(db_url,autocommit=True) as c:
            try:
                _create_goal(c,a)
                return True
            except errors.UniqueViolation:
                return False
    with ThreadPoolExecutor(max_workers=2) as pool:
        assert sorted(pool.map(lambda _:create(),range(2)))==[False,True]


def test_goal_files_and_schedule_preview(conn):
    a,b = _signup(conn,"goal-file-a@example.invalid"),_signup(conn,"goal-file-b@example.invalid")
    gid=_create_goal(conn,a)["id"]
    _as(conn,a,"select sp_goal_status(%s,'active')",(gid,))
    file_id=_as(conn,a,"select sp_goal_file(%s,'add',null,'syllabus.pdf','application/pdf','JVBERi0xLjQK')",(gid,))["id"]
    assert _as(conn,a,"select sp_goal_file(%s,'list')",(gid,))["items"][0]["id"]==file_id
    assert _as(conn,a,"select sp_goal_file(%s,'download',%s)",(gid,file_id))["content"]=="JVBERi0xLjQK"
    for action in ("list","download","delete"):
        with pytest.raises(errors.InsufficientPrivilege):
            _as(conn,b,"select sp_goal_file(%s,%s,%s)",(gid,action,file_id))
    with pytest.raises(errors.RaiseException):
        _as(conn,a,"select sp_goal_file(%s,'add',null,'fake.pdf','application/pdf','aGVsbG8=')",(gid,))
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,a,"select count(*) from sp_goal_files")
    _as(conn,a,"select sp_goal_task_state(%s,1,0,'completed',null,'private note')",(gid,))
    preview=_as(conn,a,"select sp_goal_schedule(%s,6,90)",(gid,))
    assert preview["added_days"]==2
    _as(conn,a,"select sp_goal_task_state(%s,2,0,'in_progress',null,'new note')",(gid,))
    with pytest.raises(errors.RaiseException):
        _as(conn,a,"select sp_goal_schedule(%s,6,90,%s)",(gid,preview["token"]))
    preview=_as(conn,a,"select sp_goal_schedule(%s,6,90)",(gid,))
    _as(conn,a,"select sp_goal_schedule(%s,6,90,%s)",(gid,preview["token"]))
    goal=_as(conn,a,"select sp_goals_list()")["items"][0]
    assert len(goal["plan"]["days"])==6 and goal["plan"]["days"][0]["tasks"][0]["duration_minutes"]==60
    assert goal["plan"]["days"][5]["total_minutes"]==90
    _as(conn,a,"select sp_goal_task_state(%s,6,0,'in_progress',null,'keep')",(gid,))
    with pytest.raises(errors.RaiseException):
        _as(conn,a,"select sp_goal_schedule(%s,4,90)",(gid,))
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,b,"select sp_goal_schedule(%s,6,90)",(gid,))
    _as(conn,a,"select sp_goal_delete(%s)",(gid,))
    assert conn.execute("select count(*) from sp_goal_files where goal_id=%s",(gid,)).fetchone()[0]==0


def test_goal_assistant_entitlement_history_and_grading(conn):
    a,b=_signup(conn,"assistant-a@example.invalid"),_signup(conn,"assistant-b@example.invalid")
    gid=_create_goal(conn,a)["id"]
    _as(conn,a,"select sp_goal_status(%s,'active')",(gid,))
    conn.execute("update sp_ai_feature_config set enabled=true where feature='quiz'")
    def reserve(key):
        return conn.execute("select sp_ai_reserve(%s,%s,'quiz','mock','mock-v1',0,0,0)",(a,key)).fetchone()[0]["status"]
    key=str(uuid.uuid4())
    try:
        assert reserve(key)=="quota"
        conn.execute("update sp_profiles set premium_until=now()+interval '1 day' where user_id=%s",(a,))
        assert reserve(key)=="reserved"
        quiz={"questions":[{"question":"Q"+str(i),"choices":["A","B","C","D"],"correct":1,"explanation":"B"} for i in range(3)]}
        stored=conn.execute("select sp_goal_ai_store(%s,%s,%s,'quiz','Practice',%s::jsonb)",(a,gid,key,json.dumps(quiz))).fetchone()[0]
        conn.execute("select sp_ai_finish(%s,%s,true,0,0)",(a,key))
        assert _as(conn,a,"select sp_goal_ai_history(%s,'grade',%s,'[1,0,1]')",(gid,stored["id"]))=={"score":2,"total":3}
        for action in ("list","clear","grade"):
            with pytest.raises(errors.InsufficientPrivilege):
                _as(conn,b,"select sp_goal_ai_history(%s,%s,%s,'[1,0,1]')",(gid,action,stored["id"]))
        with pytest.raises(errors.InsufficientPrivilege):
            _as(conn,a,"select count(*) from sp_goal_ai_history")
        assert len(_as(conn,a,"select sp_goal_ai_history(%s,'list')",(gid,))["items"])==1
        _as(conn,a,"select sp_goal_ai_history(%s,'clear')",(gid,))
        assert _as(conn,a,"select sp_goal_ai_history(%s,'list')",(gid,))["items"]==[]
    finally:
        conn.execute("update sp_ai_feature_config set enabled=false where feature='quiz'")

# --- StudentSphere subscription regression ----------------------------------

def _billing_record(conn, user, token, state="active", *, ack=True, plan="monthly",
                    expires=1, linked=None, checked=None, test=False):
    now = datetime.now(timezone.utc)
    return conn.execute(
        """select public.sp_billing_record(%s,%s,'encrypted-fixture',%s,
         'studentsphere_pro',%s,%s,%s,%s,true,%s,%s,%s)""",
        (user,token,linked,plan,state,now,now+timedelta(days=expires),ack,test,checked or now)
    ).fetchone()[0]


def test_billing_private_server_owned_and_legacy_grant(conn):
    a = _signup(conn, "billing-a@example.com")
    b = _signup(conn, "billing-b@example.com")
    status = _as(conn, a, "select public.sp_billing_status()")
    assert not status["payments_enabled"] and not status["is_premium"]
    assert status["account_binding"] != _as(conn,b,"select public.sp_billing_status()")["account_binding"]
    assert not any(f["id"].startswith("ai_") for f in status["features"])
    for query in ("select count(*) from public.sp_billing_purchases",
                  "select public.sp_billing_context(auth.uid())",
                  "select public.sp_billing_metrics()",
                  "select count(*) from public.sp_feature_config"):
        with pytest.raises(errors.InsufficientPrivilege):
            _as(conn, a, query)
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,None,"select public.sp_billing_status()")
    conn.execute("update sp_profiles set premium_until=now()+interval '1 day' where user_id=%s",(a,))
    assert _as(conn,a,"select public.sp_billing_status()")["is_premium"]
    assert _as(conn,a,"select public.sp_me()")["is_premium"]
    assert not _as(conn,b,"select public.sp_me()")["is_premium"]


def test_billing_lifecycle_ownership_and_replacement(conn):
    a = _signup(conn,"play-a@example.com")
    b = _signup(conn,"play-b@example.com")
    for u in (a,b): _as(conn,u,"select public.sp_billing_status()")
    token = uuid.uuid4().hex*2
    successor = uuid.uuid4().hex*2
    def pro():
        return _as(conn,a,"select public.sp_billing_status()")["is_premium"]
    _billing_record(conn,a,token,"pending",ack=False)
    assert not pro()
    _billing_record(conn,a,token,"active",ack=False)
    assert not pro()
    _billing_record(conn,a,token)
    assert pro()
    count=conn.execute("select count(*) from sp_billing_events where token_hash=%s", (token,)).fetchone()[0]
    with pytest.raises(errors.InsufficientPrivilege):
        _billing_record(conn,b,token)
    assert not _as(conn,b,"select public.sp_billing_status()")["is_premium"]
    for state,expected in [("canceled",True),("grace",True),("hold",False),("active",True),("paused",False),("expired",False),("active",True),("revoked",False),("active",True)]:
        _billing_record(conn,a,token,state)
        assert pro() is expected
    assert conn.execute("select count(*) from sp_billing_events where token_hash=%s",(token,)).fetchone()[0]>count
    _billing_record(conn,a,successor,plan="yearly",linked=token)
    assert pro()
    assert _as(conn,a,"select public.sp_billing_status()")["subscription"]["plan"]=="yearly"
    assert _billing_record(conn,a,token)["result"]=="replaced"
    _billing_record(conn,a,successor,"expired",plan="yearly",expires=-1)
    assert not pro()
    assert not _as(conn,a,"select public.sp_me()")["is_premium"]
    # Deleted account cannot be silently transferred.
    _as(conn,a,"select public.sp_delete_me()")
    assert conn.execute("select encrypted_token,user_id from sp_billing_purchases where token_hash=%s",(successor,)).fetchone()==(None,None)
    with pytest.raises(errors.InsufficientPrivilege):
        _billing_record(conn,b,successor)


def test_pro_reports_tracking_and_downgrade(conn):
    a=_signup(conn,"report@example.com")
    b=_signup(conn,"other@example.com")
    event=_event(conn,"Contest","contest",["ai"],deadline_in_days=0.02)
    _as(conn,a,"select public.sp_save(%s)",(event,))
    _as(conn,b,"select public.sp_save(%s)",(event,))
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,a,"select public.sp_learning_report(7)")
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,a,"select public.sp_opportunity_tracking_set(%s,'applied',array[60])",(event,))
    conn.execute("update sp_profiles set premium_until=now()+interval '1 day' where user_id=%s",(a,))
    report=_as(conn,a,"select public.sp_learning_report(30)")
    assert len(report["days"])==30 and report["total_seconds"]==0
    result=_as(conn,a,"select public.sp_opportunity_tracking_set(%s,'applied',array[60,1440])",(event,))
    assert result["status"]=="applied" and result["offsets"]==[60,1440]
    assert _as(conn,b,"select public.sp_opportunity_tracking_get(%s)",(event,))["status"] is None
    assert len(_as(conn,a,"select public.sp_due_deadline_reminders()")["items"])==2
    assert _as(conn,a,"select public.sp_due_deadline_reminders()")["items"]==[]
    conn.execute("update sp_profiles set premium_until=null where user_id=%s",(a,))
    assert _as(conn,a,"select public.sp_opportunity_tracking_get(%s)",(event,))["status"]=="applied"
    assert _as(conn,a,"select public.sp_due_deadline_reminders()")["items"]==[]
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,a,"select public.sp_learning_report(7)")
    assert conn.execute("select count(*) from sp_saved where user_id=%s",(a,)).fetchone()[0]==1


def test_play_test_mode_off_and_stale_verification(conn):
    a=_signup(conn,"test-mode@example.com")
    _as(conn,a,"select public.sp_billing_status()")
    token=uuid.uuid4().hex*2
    with pytest.raises(errors.InsufficientPrivilege):
        _billing_record(conn,a,token,test=True)
    latest=datetime.now(timezone.utc)
    _billing_record(conn,a,token,"hold",checked=latest)
    assert _billing_record(conn,a,token,"active",checked=latest-timedelta(seconds=2))["result"]=="stale"
    assert not _as(conn,a,"select public.sp_billing_status()")["is_premium"]


def test_advanced_filters_server_gate(conn):
    a=_signup(conn,"filter-pro@example.com",domains=["ai"])
    _event(conn,"AI closing soon","contest",["ai"],deadline_in_days=2)
    _event(conn,"Web closing soon","contest",["web"],deadline_in_days=2)
    _event(conn,"AI later","contest",["ai"],deadline_in_days=45)
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,a,"select public.sp_pro_opportunities(7,true,true)")
    conn.execute("update sp_profiles set premium_until=now()+interval '1 day' where user_id=%s",(a,))
    page=_as(conn,a,"select public.sp_pro_opportunities(7,true,true)")
    assert [x["title"] for x in page["items"]]==["AI closing soon"]


def test_notification_preferences_and_calendar_export(conn):
    a=_signup(conn,"notifications-pro@example.com",domains=["ai"])
    b=_signup(conn,"notifications-free@example.com",domains=["ai"])
    event=_event(conn,"Saved contest","contest",["ai"],deadline_in_days=2)
    _as(conn,a,"select public.sp_save(%s)",(event,))
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,a,"select public.sp_calendar_export(%s)",(event,))
    conn.execute("update sp_profiles set premium_until=now()+interval '1 day' where user_id=%s",(a,))
    assert _as(conn,a,"select public.sp_calendar_export(%s)",(event,))["title"]=="Saved contest"
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,b,"select public.sp_calendar_export(%s)",(event,))
    _as(conn,a,"select public.sp_notification_preferences_set(array['hackathon'],true)")
    assert _as(conn,a,"select public.sp_notification_preferences_get()")["categories"]==["hackathon"]
    assert _as(conn,b,"select public.sp_notification_preferences_get()")["categories"]==[]
    assert conn.execute("select public.sp_notification_match(%s,'contest',true)",(a,)).fetchone()[0] is False
    conn.execute("update sp_profiles set premium_until=null where user_id=%s",(a,))
    assert conn.execute("select public.sp_notification_match(%s,'contest',true)",(a,)).fetchone()[0] is True


def test_notification_deduplication_and_retry(conn):
    ident=uuid.uuid4().hex
    assert conn.execute("select public.sp_billing_notification_claim(%s)",(ident,)).fetchone()[0]=="claimed"
    assert conn.execute("select public.sp_billing_notification_claim(%s)",(ident,)).fetchone()[0]=="busy"
    conn.execute("select public.sp_billing_notification_finish(%s,false)",(ident,))
    assert conn.execute("select public.sp_billing_notification_claim(%s)",(ident,)).fetchone()[0]=="claimed"
    conn.execute("select public.sp_billing_notification_finish(%s,true)",(ident,))
    assert conn.execute("select public.sp_billing_notification_claim(%s)",(ident,)).fetchone()[0]=="done"
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,None,"select public.sp_billing_notification_claim(%s)",(ident,))

# Personal AI v2 uses service-only reservations + JWT-bound management.
@pytest.fixture
def ai_students(conn):
    a,b=_signup(conn,"ai-v2-a@example.invalid"),_signup(conn,"ai-v2-b@example.invalid")
    assert not _as(conn,a,"select sp_assistant_manage('settings')")["enabled"]
    conn.execute("""update sp_settings set value=case key when 'assistant_v2_enabled' then 'true'::jsonb
        when 'assistant_v2_development' then 'true'::jsonb else '"mock"'::jsonb end
        where key in ('assistant_v2_enabled','assistant_v2_development','assistant_v2_provider')""")
    conn.execute("insert into sp_assistant_test_users values(%s),(%s)",(a,b))
    conn.execute("update sp_feature_config set enabled=true where feature in ('ai_assistant','ai_quiz_generation','ai_goal_generation','ai_opportunity_matching')")
    def manage(user,action,data=None):
        return _as(conn,user,"select sp_assistant_manage(%s,%s::jsonb)",(action,json.dumps(data or {})))
    settings={"provider":"mock","adult_confirmed":True,"personalization":True,"history":True,"memory":True}
    manage(a,"privacy",settings);manage(b,"privacy",settings)
    try:
        yield a,b,manage,settings
    finally:
        conn.execute("update sp_feature_config set enabled=false where left(feature,3)='ai_'")
        conn.execute("""update sp_settings set value=case when key='assistant_v2_provider' then '"openai"'::jsonb else 'false'::jsonb end
            where key in ('assistant_v2_enabled','assistant_v2_development','assistant_v2_provider')""")

def _ai_reserve(conn,user,thread,key,feature="ai_assistant",fp="a"*64,cost=0,daily=0,monthly=0):
    return conn.execute("select sp_assistant_reserve(%s,%s,%s,%s,%s,'mock','mock-v2',%s,%s,%s)",(user,key,thread,feature,fp,cost,daily,monthly)).fetchone()[0]

def _ai_finish(conn,user,key,question="Explain Python",response=None,quiz=None,roadmap=None,success=True):
    return conn.execute("select sp_assistant_finish(%s,%s,%s,%s,%s::jsonb,%s::jsonb,%s::jsonb,12,20)",
     (user,key,success,question,json.dumps(response or {"text":"A private answer","references":[]}),json.dumps(quiz) if quiz else None,json.dumps(roadmap) if roadmap else None)).fetchone()[0]

def test_personal_ai_owner_quota_and_idempotency(conn,ai_students):
    a,b,manage,_=ai_students
    thread=manage(a,"create")["id"]
    key=str(uuid.uuid4())
    assert _ai_reserve(conn,a,thread,key)["status"]=="reserved"
    assert _ai_reserve(conn,a,thread,key)["status"]=="pending"
    assert _ai_reserve(conn,a,thread,key,fp="b"*64)["status"]=="conflict"
    assert _ai_reserve(conn,b,thread,key)["status"]=="unknown_thread"
    assert manage(a,"settings")["features"]
    assert next(f for f in _as(conn,a,"select sp_billing_status()")["features"] if f["id"]=="ai_assistant")["remaining"]==4
    assert _ai_finish(conn,a,key)["status"]=="success"
    assert _ai_reserve(conn,a,thread,key)["response"]["text"]=="A private answer"
    assert len(manage(a,"messages",{"thread_id":thread})["items"])==2
    assert manage(b,"list")["items"]==[]
    for action in ("messages","delete","rename","save","grade"):
        with pytest.raises(errors.InsufficientPrivilege):
            manage(b,action,{"thread_id":thread})
    for query in ("select count(*) from sp_assistant_messages","select count(*) from sp_assistant_requests","select sp_assistant_context(auth.uid(),gen_random_uuid(),'q','English','beginner')"):
        with pytest.raises(errors.InsufficientPrivilege): _as(conn,a,query)
    with pytest.raises(errors.InsufficientPrivilege): _as(conn,None,"select sp_assistant_manage('list')")
    manage(a,"delete",{"thread_id":thread})
    assert manage(a,"list")["items"]==[]
    assert next(f for f in manage(a,"settings")["features"] if f["id"]=="ai_assistant")["remaining"]==4
    conn.execute("update sp_feature_usage set used=5 where user_id=%s and feature='ai_assistant'",(a,))
    thread=manage(a,"create")["id"]
    assert _ai_reserve(conn,a,thread,str(uuid.uuid4()))["status"]=="quota"
    conn.execute("update sp_profiles set premium_until=now()+interval '1 day' where user_id=%s",(a,))
    assert next(f for f in manage(a,"settings")["features"] if f["id"]=="ai_assistant")["remaining"]==25
    assert _ai_reserve(conn,a,thread,str(uuid.uuid4()))["status"]=="reserved"

def test_personal_ai_consent_and_memory(conn,ai_students):
    a,b,manage,settings=ai_students
    manage(a,"memory_set",{"kind":"language","value":"Telugu"})
    assert manage(a,"settings")["memories"]==[{"kind":"language","value":"Telugu"}]
    assert manage(b,"settings")["memories"]==[]
    thread=manage(a,"create")["id"];key=str(uuid.uuid4())
    assert _ai_reserve(conn,a,thread,key)["status"]=="reserved"
    manage(a,"privacy",{**settings,"provider":None,"memory":False})
    assert _ai_finish(conn,a,key)["status"]=="canceled"
    assert manage(a,"settings")["memories"]==[]
    assert _ai_reserve(conn,a,thread,str(uuid.uuid4()))["status"]=="consent_required"
    manage(a,"privacy",{**settings,"history":False})
    thread=manage(a,"create")["id"];key=str(uuid.uuid4())
    assert _ai_reserve(conn,a,thread,key)["status"]=="reserved"
    assert _ai_finish(conn,a,key)["status"]=="success"
    assert manage(a,"messages",{"thread_id":thread})["items"]==[]
    assert _ai_reserve(conn,a,thread,str(uuid.uuid4()),"ai_quiz_generation")["status"]=="history_required"

def test_personal_ai_context_and_quiz_grade(conn,ai_students):
    a,b,manage,_=ai_students
    gid=_create_goal(conn,a)["id"]
    # Day 1 is valid even for future or out-of-order schedules.
    with pytest.raises(errors.InsufficientPrivilege):
        manage(b,"create",{"goal_id":gid,"day":1})
    thread=manage(a,"create",{"goal_id":gid,"day":1,"task":0})["id"]
    key=str(uuid.uuid4())
    assert _ai_reserve(conn,a,thread,key,"ai_quiz_generation")["status"]=="reserved"
    ctx=conn.execute("select sp_assistant_context(%s,%s,'Python','English','beginner')",(a,key)).fetchone()[0]
    assert ctx["context"]["goal"]["selected_day"]==1
    assert "email" not in ctx["context"] and "days" not in ctx["context"]["goal"]
    questions=[{"question":f"Q{i}","choices":["A","B","C","D"],"correct":1,"explanation":"B"} for i in range(2)]
    public=[{"question":q["question"],"choices":q["choices"]} for q in questions]
    assert _ai_finish(conn,a,key,response={"text":"Quiz","quiz_id":key,"questions":public},quiz=questions)["status"]=="success"
    assert "correct" not in json.dumps(manage(a,"messages",{"thread_id":thread}))
    grade=manage(a,"grade",{"thread_id":thread,"quiz_id":key,"answers":[1,0]})
    assert grade["score"]==1 and grade["total"]==2
    assert manage(a,"grade",{"thread_id":thread,"quiz_id":key,"answers":[1,1]})==grade
    _as(conn,a,"select sp_goal_delete(%s)",(gid,))
    assert manage(a,"list")["items"]==[]
    assert conn.execute("select count(*) from sp_assistant_quizzes where id=%s",(key,)).fetchone()[0]==0

def test_personal_ai_budget_and_account_deletion(conn,ai_students):
    a,b,manage,_=ai_students
    thread=manage(a,"create")["id"]
    assert _ai_reserve(conn,a,thread,str(uuid.uuid4()),cost=10001,daily=10000,monthly=100000)["status"]=="budget"
    key=str(uuid.uuid4())
    assert _ai_reserve(conn,a,thread,key)["status"]=="reserved"
    assert _ai_reserve(conn,a,thread,str(uuid.uuid4()))["status"]=="busy"
    manage(a,"cancel",{"thread_id":thread,"request_key":key})
    assert _ai_finish(conn,a,key)["status"]=="canceled"
    conn.execute("delete from auth.users where id=%s",(a,))
    for table in ("sp_assistant_threads","sp_assistant_requests","sp_assistant_privacy","sp_assistant_memory"):
        assert conn.execute(f"select count(*) from {table} where user_id=%s",(a,)).fetchone()[0]==0

def test_personal_ai_day365_expired_and_roadmap_preview(conn,ai_students):
    a,b,manage,_=ai_students
    g=_create_goal(conn,a,365);gid=g["id"]
    thread=manage(a,"create",{"goal_id":gid,"day":365,"task":0})["id"]
    key=str(uuid.uuid4())
    assert _ai_reserve(conn,a,thread,key,"ai_goal_generation")["status"]=="reserved"
    ctx=conn.execute("select sp_assistant_context(%s,%s,'Python','English','beginner')",(a,key)).fetchone()[0]
    assert ctx["context"]["goal"]["selected_day"]==365
    plan=g["plan"];plan["planned_minutes"]=21900;plan["phases"]=[]
    proposal={"etag":ctx["context"]["draft_etag"],"plan":plan}
    assert _ai_finish(conn,a,key,response={"text":"Preview","roadmap_id":key},roadmap=proposal)["status"]=="success"
    assert len(_as(conn,a,"select sp_assistant_roadmap(%s,false,350)",(key,))["days"])==14
    with pytest.raises(errors.InsufficientPrivilege): _as(conn,b,"select sp_assistant_roadmap(%s)",(key,))
    assert _as(conn,a,"select sp_assistant_roadmap(%s,true)",(key,))["ok"]
    assert _as(conn,a,"select sp_goals_list()")["items"][0]["source"]=="ai"
    _as(conn,a,"select sp_goal_status(%s,'active')",(gid,))
    assert _ai_reserve(conn,a,thread,str(uuid.uuid4()),"ai_goal_generation")["status"]=="draft_required"
    _event(conn,"Expired fixture","hackathon",["python"],deadline_in_days=-2)
    active=_event(conn,"Active fixture","hackathon",["python"],deadline_in_days=2)
    key=str(uuid.uuid4())
    assert _ai_reserve(conn,a,thread,key,"ai_opportunity_matching")["status"]=="disabled" # Free not permitted.
    conn.execute("update sp_profiles set premium_until=now()+interval '1 day' where user_id=%s",(a,))
    assert _ai_reserve(conn,a,thread,key,"ai_opportunity_matching")["status"]=="reserved"
    c=conn.execute("select sp_assistant_context(%s,%s,'fixture','English','beginner')",(a,key)).fetchone()[0]
    assert [x["id"] for x in c["opportunities"]]==[f"event:{active}"]

def test_personal_ai_concurrent_reservation(conn,db_url,ai_students):
    from concurrent.futures import ThreadPoolExecutor
    a,_,manage,_=ai_students
    thread=manage(a,"create")["id"]
    def reserve(k):
        with psycopg.connect(db_url,autocommit=True) as c:
            return _ai_reserve(c,a,thread,k)["status"]
    with ThreadPoolExecutor(max_workers=2) as pool:
        results=list(pool.map(reserve,[str(uuid.uuid4()),str(uuid.uuid4())]))
    assert sorted(results)==["busy","reserved"]

def test_personal_ai_extract_summary_and_binary_grade(conn,ai_students):
    a,_,manage,_=ai_students
    thread=manage(a,"create")["id"]
    for i in range(5):
        key=str(uuid.uuid4())
        assert _ai_reserve(conn,a,thread,key)["status"]=="reserved"
        assert _ai_finish(conn,a,key,question=f"Question {i}")["status"]=="success"
        conn.execute("update sp_assistant_requests set created_at=now()-interval '2 minutes' where user_id=%s and request_key=%s",(a,key))
    summary=conn.execute("select summary from sp_assistant_summaries where thread_id=%s",(thread,)).fetchone()[0]
    assert "Question 0" in summary
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn,a,"select summary from sp_assistant_summaries")
    key=str(uuid.uuid4())
    assert _ai_reserve(conn,a,thread,key,"ai_quiz_generation")["status"]=="reserved"
    c=conn.execute("select sp_assistant_context(%s,%s,'quiz','English','beginner')",(a,key)).fetchone()[0]
    assert c["summary"]==summary and len(c["history"])==8
    binary=[{"question":"True?","choices":["True","False"],"correct":0,"explanation":"Yes"},
            {"question":"False?","choices":["True","False"],"correct":1,"explanation":"No"}]
    answer=_ai_finish(conn,a,key,response={"text":"The correct key is 0","correct":0},quiz=binary)["response"]
    assert "correct" not in json.dumps(answer) and "explanation" not in json.dumps(answer)
    with pytest.raises(errors.RaiseException):
        manage(a,"grade",{"thread_id":thread,"quiz_id":key,"answers":[2,1]})
    result=manage(a,"grade",{"thread_id":thread,"quiz_id":key,"answers":[0,1]})
    assert result["score"]==2
    assert manage(a,"quiz_result",{"thread_id":thread,"quiz_id":key})["result"]==result
    manage(a,"delete",{"thread_id":thread})
    assert conn.execute("select count(*) from sp_assistant_summaries where thread_id=%s",(thread,)).fetchone()[0]==0


def test_isolated_ai_staging_deployment():
    """Exercise the new additive deployment against its own disposable database."""
    from contextlib import contextmanager
    from deploy.ai_staging import Hold, activate, check_permissions, prepare, setting

    with contextmanager(db_url.__wrapped__)() as url:
        with psycopg.connect(url, autocommit=True) as c:
            a = _signup(c, "staging-fixture@example.invalid")
            b = _signup(c, "staging-other@example.invalid")
            c.execute("update auth.users set email_confirmed_at=now() where id=%s", (a,))
            # Confirm migration and activation do not modify an existing goal.
            goal = _create_goal(c, a, 7)["id"]
            before = c.execute("select to_jsonb(g) from sp_goals g where id=%s", (goal,)).fetchone()
            with c.transaction():
                prepare(c, a)
                assert setting(c, "assistant_v2_enabled") == (False,)
                check_permissions(c)
                activate(c, a)
            assert _as(c, a, "select sp_assistant_manage('settings')")["enabled"]
            assert not _as(c, b, "select sp_assistant_manage('settings')")["enabled"]
            assert not _as(c, a, "select sp_billing_status()")["payments_enabled"]
            assert c.execute("select to_jsonb(g) from sp_goals g where id=%s", (goal,)).fetchone() == before
            with pytest.raises(Hold, match="Existing AI pilot"):
                with c.transaction():
                    prepare(c, b)
            c.execute("update sp_settings set value='true' where key='play_test_mode'")
            with pytest.raises(Hold, match="subscription testing"):
                with c.transaction():
                    prepare(c, a)


def test_feed_diagnosis_reports_counts_and_grants_only(conn):
    import importlib.util

    path = BACKEND / "deploy" / "diagnose_feed.py"
    sys.path.insert(0, str(path.parent))
    spec = importlib.util.spec_from_file_location("diagnose_feed", path)
    diagnose = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(diagnose)

    _event(conn, "Sample hackathon for the diagnosis test", "hackathon", ["ai"])
    _event(conn, "Old sample paper", "research", ["ai"], days_old=400)
    with conn.transaction():
        lines = diagnose.report(conn)
    text = "\n".join(lines)
    hackathon = next(line for line in lines if line.startswith("hackathon"))
    research = next(line for line in lines if line.startswith("research"))
    assert hackathon.split()[1:3] == ["1", "1"]
    assert research.split()[1:3] == ["1", "0"]  # older than the feed window
    assert next(line for line in lines if line.startswith("internship")).split()[1:3] == ["0", "0"]
    assert "rpc sp_events_filtered" in text and "student=True anonymous=False" in text
    assert "Sample hackathon" not in text  # counts only, never row contents


def _run(conn, source: str, *, ok: bool, minutes_ago: int, found: int = 5) -> None:
    conn.execute(
        """insert into public.collector_runs (source, started_at, finished_at, found, inserted, error)
           values (%s, now() - make_interval(mins => %s), now() - make_interval(mins => %s), %s, 0, %s)""",
        (source, minutes_ago + 1, minutes_ago, found, None if ok else "boom"),
    )


def test_registry_is_synced_from_the_coded_collectors(conn):
    rows = {r[0]: r[1:] for r in conn.execute(
        "select id, categories, source_type, enabled, permission_status, website_url from public.sp_sources"
    ).fetchall()}
    assert rows["devpost"][0] == ["hackathon"] and rows["devpost"][1] == "api"
    assert rows["codeforces"][0] == ["contest"]
    assert rows["arxiv_cs_ai"][0] == ["research"]
    assert rows["github_blog"][0] == ["news"] and rows["github_blog"][1] == "rss"
    assert rows["greenhouse_stripe"][0] == ["internship"]
    coded = {k: v for k, v in rows.items() if v[3] == "permitted"}
    assert all(v[2] for v in coded.values())  # coded collectors start enabled
    # Candidates are recorded with their reason, disabled, never fetched.
    assert rows["national_scholarship_portal"][2] is False
    assert rows["national_scholarship_portal"][3] == "awaiting_permission"
    assert rows["kaggle"][3] == "awaiting_credentials"
    assert all(r[4] == "" or r[4].startswith("https://") for r in rows.values())


def test_admin_choices_survive_a_schema_reapply(db_url, conn):
    conn.execute("update public.sp_sources set enabled = false where id = 'codeforces'")
    assert _setup(db_url).returncode == 0
    assert conn.execute("select enabled from public.sp_sources where id = 'codeforces'").fetchone()[0] is False
    conn.execute("update public.sp_sources set enabled = true where id = 'codeforces'")


def test_health_comes_from_the_collector_run_log(conn):
    conn.execute("delete from public.collector_runs")
    _run(conn, "codeforces", ok=True, minutes_ago=5)
    _run(conn, "devpost", ok=True, minutes_ago=50)
    for m in (30, 20, 10):
        _run(conn, "devpost", ok=False, minutes_ago=m)
    _run(conn, "hackerearth", ok=True, minutes_ago=40)
    _run(conn, "hackerearth", ok=False, minutes_ago=4)
    conn.execute("select public.sp_sources_refresh_health()")
    health = dict(conn.execute("select id, health from public.sp_sources").fetchall())
    fails = dict(conn.execute("select id, consecutive_failures from public.sp_sources").fetchall())
    assert health["codeforces"] == "healthy" and fails["codeforces"] == 0
    assert health["devpost"] == "failing" and fails["devpost"] == 3
    assert health["hackerearth"] == "degraded" and fails["hackerearth"] == 1
    assert health["github_blog"] == "unknown"
    conn.execute("delete from public.collector_runs")


def test_category_status_is_backend_truth_and_signed_in_only(conn):
    conn.execute("delete from public.collector_runs")
    _run(conn, "codeforces", ok=True, minutes_ago=5)
    conn.execute("select public.sp_sources_refresh_health()")
    _event(conn, "Sample contest for the status test", "contest", ["cse"])
    user = _signup(conn, "status@example.com")
    data = _as(conn, user, "select public.sp_category_status()")
    by = {row["category"]: row for row in data}
    assert set(by) >= {"hackathon", "contest", "quiz", "internship", "research", "news",
                       "workshop", "conference", "scholarship"}
    assert by["contest"]["sources"] >= 1 and by["contest"]["healthy"] == 1
    assert by["contest"]["items"] == 1 and by["contest"]["last_success_at"]
    assert by["internship"]["sources"] >= 1  # employer job boards
    assert by["scholarship"]["sources"] >= 1  # AICTE notices
    # With its sources switched off, a category reports none connected and
    # still counts the candidates awaiting permission.
    conn.execute("update public.sp_sources set enabled = false where 'scholarship' = any(categories) "
                 "and permission_status = 'permitted'")
    by = {row["category"]: row for row in _as(conn, user, "select public.sp_category_status()")}
    assert by["scholarship"]["sources"] == 0 and by["scholarship"]["pending"] >= 1
    assert by["scholarship"]["items"] == 0
    conn.execute("update public.sp_sources set enabled = true where permission_status = 'permitted'")
    # An administrator switching a source off removes it from coverage at once.
    conn.execute("update public.sp_sources set enabled = false where id = 'codeforces'")
    by = {row["category"]: row for row in _as(conn, user, "select public.sp_category_status()")}
    assert by["contest"]["healthy"] == 0
    conn.execute("update public.sp_sources set enabled = true where id = 'codeforces'")
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, None, "select public.sp_category_status()")
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, user, "select public.sp_sources_refresh_health()")
    conn.execute("delete from public.collector_runs")


def test_students_can_report_a_link_privately_and_within_limits(conn):
    event_id = _event(conn, "Sample event for reports", "hackathon", ["ai"])
    a = _signup(conn, "reporter@example.com")
    b = _signup(conn, "other@example.com")
    assert _as(conn, a, "select public.sp_report_event(%s, 'broken_link', 'Page says 404')", (event_id,))["ok"]
    # Reporting again updates the same report instead of piling up.
    _as(conn, a, "select public.sp_report_event(%s, 'broken_link', 'Still 404')", (event_id,))
    _as(conn, b, "select public.sp_report_event(%s, 'incorrect_info')", (event_id,))
    rows = conn.execute("select user_id::text, kind, note from public.sp_event_reports order by id").fetchall()
    assert rows == [(a, "broken_link", "Still 404"), (b, "incorrect_info", "")]
    with pytest.raises(errors.InvalidParameterValue):
        _as(conn, a, "select public.sp_report_event(%s, 'spam')", (event_id,))
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, None, "select public.sp_report_event(%s, 'broken_link')", (event_id,))
    # The student has 1 report; 19 more reach the daily limit of 20.
    many = [_event(conn, f"Sample {i}", "news", ["ai"]) for i in range(20)]
    for event in many[:19]:
        _as(conn, a, "select public.sp_report_event(%s, 'incorrect_info')", (event,))
    with pytest.raises(errors.ProgramLimitExceeded):
        _as(conn, a, "select public.sp_report_event(%s, 'incorrect_info')", (many[19],))


def test_lifecycle_status_and_discovery_visibility(conn):
    def status(event_id):
        return conn.execute(
            "select public.sp_event_status(e) from public.events e where id = %s", (event_id,)
        ).fetchone()[0]

    open_ = _event(conn, "Sample open hackathon", "hackathon", ["ai"], deadline_in_days=20)
    soon = _event(conn, "Sample closing hackathon", "hackathon", ["ai"], deadline_in_days=1)
    past = _event(conn, "Sample past hackathon", "hackathon", ["ai"], deadline_in_days=-1)
    news = _event(conn, "Sample article", "news", ["ai"])
    closed = _event(conn, "Sample filled internship", "internship", ["ai"])
    conn.execute("update public.events set closed_at = now() where id = %s", (closed,))
    cancelled = _event(conn, "Sample cancelled workshop", "workshop", ["ai"], deadline_in_days=10)
    conn.execute("update public.events set lifecycle_override = 'cancelled' where id = %s", (cancelled,))
    old_listed = _event(conn, "Sample long-open internship", "internship", ["ai"], days_old=300)
    conn.execute("update public.events set last_verified_at = now() where id = %s", (old_listed,))
    old_gone = _event(conn, "Sample stale internship", "internship", ["ai"], days_old=300)

    assert status(open_) == "registration_open"
    assert status(soon) == "closing_soon"
    assert status(past) == "registration_closed"
    assert status(news) == "published"
    assert status(closed) == "registration_closed"
    assert status(cancelled) == "cancelled"

    visible = {r[0] for r in conn.execute("select id from public.sp_recent_events()").fetchall()}
    assert {open_, soon, news, old_listed} <= visible
    assert closed not in visible and cancelled not in visible and old_gone not in visible

    user = _signup(conn, "life@example.com")
    shown = _as(conn, user, "select public.sp_event(%s)", (open_,))
    assert shown["status"] == "registration_open" and "closed_at" in shown


def test_new_and_changed_opportunities_are_broadcast_but_routine_checks_are_not(conn):
    conn.execute("delete from realtime.sent")
    event_id = _event(conn, "Sample live hackathon", "hackathon", ["ai"], deadline_in_days=10)
    sent = conn.execute("select payload, event, topic, private from realtime.sent").fetchall()
    assert len(sent) == 1
    payload, event, topic, private = sent[0]
    assert (event, topic, private) == ("opportunities_changed", "opportunities", True)
    assert payload["kind"] == "insert" and payload["ids"] == [event_id]
    assert payload["categories"] == ["hackathon"]
    assert set(payload) == {"kind", "ids", "categories", "at"}  # no student data

    conn.execute("delete from realtime.sent")
    conn.execute("update public.events set last_verified_at = now() where id = %s", (event_id,))
    assert conn.execute("select count(*) from realtime.sent").fetchone()[0] == 0

    conn.execute("update public.events set version_hash = 'changed', deadline = deadline + interval '5 days' where id = %s", (event_id,))
    conn.execute("update public.events set closed_at = now() where id = %s", (event_id,))
    kinds = [r[0]["kind"] for r in conn.execute("select payload from realtime.sent order by id").fetchall()]
    assert kinds == ["update", "update"]


def test_a_broken_realtime_never_fails_ingestion(conn):
    conn.execute("alter function realtime.send(jsonb, text, text, boolean) rename to send_off")
    conn.execute(
        "create function realtime.send(payload jsonb, event text, topic text, private boolean default true) "
        "returns void language plpgsql as $$ begin raise exception 'realtime down'; end $$"
    )
    try:
        event_id = _event(conn, "Sample during outage", "news", ["ai"])
        assert conn.execute("select count(*) from public.events where id = %s", (event_id,)).fetchone()[0] == 1
    finally:
        conn.execute("drop function realtime.send(jsonb, text, text, boolean)")
        conn.execute("alter function realtime.send_off(jsonb, text, text, boolean) rename to send")


def _admin(conn, email="admin@example.com") -> str:
    user = _signup(conn, email)
    conn.execute("update public.sp_profiles set role = 'owner' where user_id = %s", (user,))
    return user


def _publisher(conn, admin) -> tuple[str, str]:
    made = _as(conn, admin, "select public.sp_admin_publisher_create('Sample University', "
                            "'https://events.sample-univ.edu', array['sample-univ.edu'])")
    return made["id"], made["signing_secret"]


def _deliver(conn, pub, delivery, **payload):
    from psycopg.types.json import Jsonb
    return conn.execute(
        "select public.sp_publisher_publish(%s, %s, %s, now())", (pub, delivery, Jsonb(payload))
    ).fetchone()[0]


def test_only_admins_register_publishers_and_secrets_stay_server_side(conn):
    student = _signup(conn, "student@example.com")
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, student, "select public.sp_admin_publisher_create('X Org', 'https://x.org', array['x.org'])")
    admin = _admin(conn)
    pub, secret = _publisher(conn, admin)
    assert len(secret) == 64
    for user in (student, admin, None):
        with pytest.raises(errors.InsufficientPrivilege):
            _as(conn, user, "select public.sp_publisher_secret(%s)", (pub,))
        with pytest.raises(errors.InsufficientPrivilege):
            _as(conn, user, "select public.sp_publisher_publish(%s, 'delivery-01', '{}'::jsonb, now())", (pub,))
    with pytest.raises(errors.InvalidParameterValue):
        _as(conn, admin, "select public.sp_admin_publisher_create('Y Org', 'https://evil.example', array['y.org'])")


def test_a_verified_organizer_publishes_updates_and_cancels(conn):
    conn.execute("delete from realtime.sent")
    pub, _ = _publisher(conn, _admin(conn))
    first = _deliver(conn, pub, "delivery-0001", action="publish", external_id="hack-2027",
                     title="Sample University AI Hackathon 2027", category="hackathon",
                     url="https://events.sample-univ.edu/hack", application_url="https://apply.sample-univ.edu/hack",
                     deadline="2030-01-10T18:00:00+05:30", domains=["ai", "medical", "nonsense"], mode="hybrid")
    eid = first["event_id"]
    row = conn.execute("select verified, application_url, deadline, source from public.events where id = %s", (eid,)).fetchone()
    assert row[0] is True and row[1] == "https://apply.sample-univ.edu/hack" and row[3].startswith("publisher_")
    doms = [r[0] for r in conn.execute("select domain from public.event_domains where event_id = %s order by rank", (eid,))]
    assert set(doms) == {"ai", "medical"}
    assert first["status"] == "registration_open"
    assert conn.execute("select count(*) from realtime.sent").fetchone()[0] >= 1  # live to students
    # A replayed delivery changes nothing.
    again = _deliver(conn, pub, "delivery-0001", action="publish", external_id="hack-2027",
                     title="Changed title", category="hackathon", url="https://events.sample-univ.edu/hack")
    assert again["replayed"] is True
    assert conn.execute("select title from public.events where id = %s", (eid,)).fetchone()[0].startswith("Sample University")
    # Deadline extension updates the same row.
    _deliver(conn, pub, "delivery-0002", action="update", external_id="hack-2027",
             title="Sample University AI Hackathon 2027", category="hackathon",
             url="https://events.sample-univ.edu/hack", deadline="2030-02-10T18:00:00+05:30")
    assert conn.execute("select count(*) from public.events where source like 'publisher_%%'").fetchone()[0] == 1
    assert conn.execute("select extract(month from deadline at time zone 'UTC') from public.events where id = %s", (eid,)).fetchone()[0] == 2
    # Cancellation: status cancelled, gone from discovery.
    assert _deliver(conn, pub, "delivery-0003", action="cancel", external_id="hack-2027")["status"] == "cancelled"
    visible = {r[0] for r in conn.execute("select id from public.sp_recent_events()").fetchall()}
    assert eid not in visible


def test_publisher_payloads_are_validated(conn):
    pub, _ = _publisher(conn, _admin(conn))
    good = dict(action="publish", external_id="x-1", title="Sample Workshop on Robotics", category="workshop",
                url="https://events.sample-univ.edu/w")
    bad_cases = [
        {**good, "url": "https://elsewhere.example/w"},
        {**good, "url": "http://events.sample-univ.edu/w"},
        {**good, "application_url": "https://phish.example/apply"},
        {**good, "category": "party"},
        {**good, "title": "Hi"},
        {**good, "external_id": "bad id with spaces"},
        {**good, "action": "delete_everything"},
    ]
    for i, payload in enumerate(bad_cases):
        with pytest.raises(errors.InvalidParameterValue):
            _deliver(conn, pub, f"bad-delivery-{i:03}", **payload)
    with pytest.raises(errors.NoDataFound):
        _deliver(conn, pub, "close-unknown", action="close", external_id="never-published")
    conn.execute("update public.sp_publishers set status = 'suspended' where id = %s", (pub,))
    with pytest.raises(errors.InsufficientPrivilege):
        _deliver(conn, pub, "after-suspend", **good)


def test_organizer_requests_and_student_submissions_wait_for_review(conn):
    org = _signup(conn, "events@sample-univ.edu")
    other = _signup(conn, "someone@gmail.com")
    assert _as(conn, org, "select public.sp_request_publisher('Sample University', 'https://sample-univ.edu', 'sample-univ.edu')")["email_domain_match"] is True
    assert _as(conn, other, "select public.sp_request_publisher('Sample University', 'https://sample-univ.edu', 'sample-univ.edu')")["email_domain_match"] is False
    from psycopg.types.json import Jsonb
    before = conn.execute("select count(*) from public.events").fetchone()[0]
    result = _as(conn, other, "select public.sp_submit_opportunity(%s)",
                 (Jsonb({"title": "Sample Coding Quiz", "url": "https://quiz.example.org/q", "category": "quiz"}),))
    assert result["status"] == "pending"
    assert conn.execute("select count(*) from public.events").fetchone()[0] == before  # not published
    with pytest.raises(errors.InvalidParameterValue):
        _as(conn, other, "select public.sp_submit_opportunity(%s)",
            (Jsonb({"title": "Sample", "url": "http://insecure.example", "category": "quiz"}),))
    for i in range(4):
        _as(conn, other, "select public.sp_submit_opportunity(%s)",
            (Jsonb({"title": f"Sample quiz {i}", "url": f"https://q{i}.example.org", "category": "quiz"}),))
    with pytest.raises(errors.ProgramLimitExceeded):
        _as(conn, other, "select public.sp_submit_opportunity(%s)",
            (Jsonb({"title": "One too many", "url": "https://q9.example.org", "category": "quiz"}),))


def test_websub_only_accepts_what_we_subscribed_to(conn):
    conn.execute("delete from public.sp_inbound")
    conn.execute("delete from public.sp_websub_subscriptions")
    conn.execute(
        "insert into public.sp_websub_subscriptions (source_id, hub_url, topic_url, secret) "
        "values ('github_blog', 'https://hub.example.org/', 'https://github.blog/feed/', %s)", ("s" * 40,))
    # Not active until the hub verifies the exact topic.
    assert conn.execute("select public.sp_websub_secret('github_blog')").fetchone()[0] is None
    with pytest.raises(errors.NoDataFound):
        conn.execute("select public.sp_inbound_add('github_blog', '<feed/>', now())")
    assert conn.execute("select public.sp_websub_verify('github_blog', 'https://evil.example/feed', 'subscribe', 600)").fetchone()[0] is False
    assert conn.execute("select public.sp_websub_verify('github_blog', 'https://github.blog/feed/', 'subscribe', 600)").fetchone()[0] is True
    assert conn.execute("select public.sp_websub_secret('github_blog')").fetchone()[0] == "s" * 40
    inbound = conn.execute("select public.sp_inbound_add('github_blog', '<feed/>', now())").fetchone()[0]
    assert inbound > 0
    user = _signup(conn, "ws@example.com")
    for fn in ("select public.sp_websub_secret('github_blog')",
               "select public.sp_inbound_add('github_blog', 'x', now())",
               "select public.sp_websub_verify('github_blog', 'https://github.blog/feed/', 'subscribe', 1)"):
        with pytest.raises(errors.InsufficientPrivilege):
            _as(conn, user, fn)
    conn.execute("select public.sp_websub_verify('github_blog', 'https://github.blog/feed/', 'unsubscribe', null)")
    assert conn.execute("select public.sp_websub_secret('github_blog')").fetchone()[0] is None


SAMPLE_RSS = """<?xml version="1.0"?><rss version="2.0"><channel><title>GitHub Blog</title>
<item><title>Sample post pushed by a hub for the test</title><link>https://github.blog/2026-12-23-sample-post/</link>
<guid>sample-guid-1</guid><pubDate>Wed, 23 Dec 2026 09:00:00 GMT</pubDate><description>Sample body.</description></item>
</channel></rss>"""


def test_pushed_feed_content_goes_through_the_normal_pipeline(db_url, conn):
    conn.execute("delete from public.sp_inbound")
    conn.execute("delete from public.sp_websub_subscriptions")
    conn.execute(
        "insert into public.sp_websub_subscriptions (source_id, hub_url, topic_url, secret, active) "
        "values ('github_blog', 'https://hub.example.org/', 'https://github.blog/feed/', %s, true)", ("s" * 40,))
    conn.execute("select public.sp_inbound_add('github_blog', %s, now())", (SAMPLE_RSS,))
    conn.execute("insert into public.sp_inbound (source_id, received_at, body) values ('no_such_source', now(), 'x')")
    env = dict(os.environ, DATABASE_URL=db_url, STUDENTPULSE_COLLECTOR="0")
    run = subprocess.run(
        [sys.executable, "-c", "from app.services.inbound import process_inbound; print(process_inbound())"],
        cwd=BACKEND, env=env, capture_output=True, text=True, timeout=120,
    )
    assert run.returncode == 0, run.stderr
    assert run.stdout.strip().endswith("2")
    row = conn.execute("select source, verified, category from public.events where title like 'Sample post pushed%%'").fetchone()
    assert row == ("github_blog", True, "news")
    states = dict(conn.execute("select source_id, error from public.sp_inbound").fetchall())
    assert states["github_blog"] is None and "cannot read" in states["no_such_source"]
    assert conn.execute("select count(*) from public.sp_inbound where processed_at is null").fetchone()[0] == 0


def _has_tzdata(conn) -> bool:
    try:
        conn.execute("select now() at time zone 'Asia/Kolkata'")
        return True
    except errors.InvalidParameterValue:
        return False


def _reset_notify(conn):
    for table in ("sp_notification_outbox", "sp_devices", "sp_notify_settings", "sp_notification_preferences", "sp_saved"):
        conn.execute(f"delete from public.{table}")


def test_devices_follow_the_latest_account_and_stay_private(conn):
    _reset_notify(conn)
    a = _signup(conn, "dev-a@example.com")
    b = _signup(conn, "dev-b@example.com")
    token = "fcm-token-" + "x" * 30
    _as(conn, a, "select public.sp_register_device(%s, 'android')", (token,))
    _as(conn, b, "select public.sp_register_device(%s, 'android')", (token,))  # same phone, new account
    assert conn.execute("select user_id::text from public.sp_devices where token = %s", (token,)).fetchone()[0] == b
    _as(conn, a, "select public.sp_unregister_device(%s)", (token,))  # not a's any more: no effect
    assert conn.execute("select count(*) from public.sp_devices").fetchone()[0] == 1
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, None, "select public.sp_register_device(%s, 'android')", (token,))


def test_notify_settings_validate_and_shape_delivery_time(conn):
    _reset_notify(conn)
    if not _has_tzdata(conn):
        pytest.skip("this PostgreSQL build has no time-zone database (Supabase and CI do)")
    from psycopg.types.json import Jsonb
    user = _signup(conn, "times@example.com")
    assert _as(conn, user, "select public.sp_notify_settings_get()")["frequency"] == "immediate"
    for bad in ({"frequency": "hourly"}, {"timezone": "Mars/Base"}, {"quiet_start": 22}):
        with pytest.raises(errors.InvalidParameterValue):
            _as(conn, user, "select public.sp_notify_settings_set(%s)", (Jsonb(bad),))

    def due(local_now: str):
        return conn.execute(
            "select (public.sp_next_delivery(%s, (%s::timestamp at time zone 'Asia/Kolkata')) at time zone 'Asia/Kolkata')::text",
            (user, local_now),
        ).fetchone()[0]

    assert due("2026-12-23 14:00") == "2026-12-23 14:00:00"
    _as(conn, user, "select public.sp_notify_settings_set(%s)", (Jsonb({"quiet_start": 22, "quiet_end": 7}),))
    assert due("2026-12-23 23:30") == "2026-12-24 07:00:00"
    assert due("2026-12-24 03:00") == "2026-12-24 07:00:00"
    assert due("2026-12-24 12:00") == "2026-12-24 12:00:00"
    _as(conn, user, "select public.sp_notify_settings_set(%s)", (Jsonb({"frequency": "daily"}),))
    assert due("2026-12-23 09:00") == "2026-12-24 08:00:00"
    _as(conn, user, "select public.sp_notify_settings_set(%s)", (Jsonb({"frequency": "weekly"}),))
    assert due("2026-12-23 09:00") == "2026-12-28 08:00:00"  # next Monday
    _as(conn, user, "select public.sp_notify_settings_set(%s)", (Jsonb({"frequency": "off"}),))
    assert due("2026-12-23 09:00") is None


def test_new_items_are_planned_for_matching_students_once_and_capped(conn):
    _reset_notify(conn)
    from psycopg.types.json import Jsonb
    ai = _signup(conn, "ai-fan@example.com", domains=["ai"])
    law = _signup(conn, "law-fan@example.com", domains=["law"])
    picky = _signup(conn, "picky@example.com", domains=["ai"])
    off = _signup(conn, "off@example.com", domains=["ai"])
    conn.execute("insert into public.sp_notification_preferences (user_id, categories, verified_only) values (%s, '{contest}', false)", (picky,))
    _as(conn, off, "select public.sp_notify_settings_set(%s)", (Jsonb({"frequency": "off"}),))
    hack = _event(conn, "Sample AI hackathon to notify", "hackathon", ["ai"], deadline_in_days=10)
    closed = _event(conn, "Sample closed AI hackathon", "hackathon", ["ai"], deadline_in_days=-1)
    planned = conn.execute("select public.sp_plan_new(%s)", ([hack, closed],)).fetchone()[0]
    rows = conn.execute("select user_id::text, event_id from public.sp_notification_outbox").fetchall()
    assert rows == [(ai, hack)] and planned == 1  # not law, not picky (contest only), not off, not closed
    assert conn.execute("select public.sp_plan_new(%s)", ([hack],)).fetchone()[0] == 0  # no duplicates
    many = [_event(conn, f"Sample AI paper {i}", "research", ["ai"]) for i in range(25)]
    conn.execute("select public.sp_plan_new(%s)", (many,))
    count = conn.execute("select count(*) from public.sp_notification_outbox where user_id = %s and event_id = any(%s)", (ai, many)).fetchone()[0]
    assert count == 20


def test_saved_items_notify_about_extensions_and_cancellations(conn):
    _reset_notify(conn)
    saver = _signup(conn, "saver@example.com", domains=["law"])
    other = _signup(conn, "other-saver@example.com")
    event_id = _event(conn, "Sample saved workshop", "workshop", ["law"], deadline_in_days=5)
    _as(conn, saver, "select public.sp_save(%s)", (event_id,))
    conn.execute("update public.events set deadline = deadline + interval '7 days' where id = %s", (event_id,))
    conn.execute("update public.events set last_verified_at = now() where id = %s", (event_id,))  # nothing to say
    conn.execute("update public.events set lifecycle_override = 'cancelled' where id = %s", (event_id,))
    kinds = sorted(r[0] for r in conn.execute("select kind from public.sp_notification_outbox where user_id = %s", (saver,)))
    assert kinds == ["cancelled", "deadline_extended"]
    assert conn.execute("select count(*) from public.sp_notification_outbox where user_id = %s", (other,)).fetchone()[0] == 0


def test_delivery_by_pull_and_push_never_sends_twice(conn):
    _reset_notify(conn)
    from psycopg.types.json import Jsonb
    a = _signup(conn, "pull@example.com", domains=["ai"])
    b = _signup(conn, "push@example.com", domains=["ai"])
    later = _signup(conn, "digest@example.com", domains=["ai"])
    tz = _has_tzdata(conn)
    if tz:
        _as(conn, later, "select public.sp_notify_settings_set(%s)", (Jsonb({"frequency": "weekly"}),))
    else:
        _as(conn, later, "select public.sp_notify_settings_set(%s)", (Jsonb({"frequency": "off"}),))
    token = "fcm-token-" + "y" * 30
    _as(conn, b, "select public.sp_register_device(%s, 'android')", (token,))
    event_id = _event(conn, "Sample AI quiz to deliver", "quiz", ["ai"], deadline_in_days=10)
    conn.execute("select public.sp_plan_new(%s)", ([event_id],))
    pulled = _as(conn, a, "select public.sp_my_notifications()")["items"]
    assert [i["event_id"] for i in pulled] == [event_id] and pulled[0]["kind"] == "new"
    assert _as(conn, a, "select public.sp_my_notifications()")["items"] == []  # already delivered
    assert _as(conn, later, "select public.sp_my_notifications()")["items"] == []  # weekly digest not due yet
    claimed = conn.execute("select id, user_id::text, tokens from public.sp_outbox_claim(10)").fetchall()
    assert [(c[1], c[2]) for c in claimed] == [(b, [token])]  # only students with a device
    conn.execute("select public.sp_outbox_done(%s, %s)", ([claimed[0][0]], [token]))
    assert _as(conn, b, "select public.sp_my_notifications()")["items"] == []  # pushed, not pulled again
    assert conn.execute("select count(*) from public.sp_devices").fetchone()[0] == 0  # dead token removed
    for fn in ("select public.sp_plan_new(array[1])", "select * from public.sp_outbox_claim(1)",
               "select public.sp_outbox_done(array[1]::bigint[], array[]::text[])"):
        with pytest.raises(errors.InsufficientPrivilege):
            _as(conn, a, fn)


def test_an_organizer_publish_notifies_matching_students(conn):
    _reset_notify(conn)
    fan = _signup(conn, "robot-fan@example.com", domains=["robotics"])
    pub, _ = _publisher(conn, _admin(conn, "admin2@example.com"))
    result = _deliver(conn, pub, "delivery-notify-1", action="publish", external_id="robo-1",
                      title="Sample Robotics Workshop", category="workshop",
                      url="https://events.sample-univ.edu/robo", domains=["robotics"])
    assert conn.execute("select count(*) from public.sp_notification_outbox where user_id = %s and event_id = %s",
                        (fan, result["event_id"])).fetchone()[0] == 1


ADMIN_FUNCTIONS = [
    "select public.sp_admin_overview()",
    "select public.sp_admin_source_set('devpost', false)",
    "select public.sp_admin_reports()",
    "select public.sp_admin_resolve_reports(1, false)",
    "select public.sp_admin_correct_event(1, '{}'::jsonb)",
    "select public.sp_admin_queue()",
    "select public.sp_admin_review_submission(1, true)",
    "select public.sp_admin_review_publisher(1, true)",
]


@pytest.mark.parametrize("sql", ADMIN_FUNCTIONS)
def test_admin_functions_refuse_students_and_anonymous(conn, sql):
    student = _signup(conn, "not-admin@example.com")
    for user in (student, None):
        with pytest.raises(errors.InsufficientPrivilege):
            _as(conn, user, sql)


def test_admin_overview_counts_and_alerts_without_student_data(conn):
    conn.execute("delete from public.collector_runs")
    conn.execute("update public.sp_sources set last_success_at = null, last_attempt_at = null, "
                 "consecutive_failures = 0, health = 'unknown'")
    admin = _admin(conn, "ops@example.com")
    student = _signup(conn, "private-student@example.com", name="Private Name", domains=["ai"])
    hack = _event(conn, "Sample overview hackathon", "hackathon", ["ai"], deadline_in_days=10)
    _as(conn, student, "select public.sp_report_event(%s, 'broken_link', 'gone')", (hack,))
    for minutes in (30, 20, 10):
        _run(conn, "codeforces", ok=False, minutes_ago=minutes)
    conn.execute("select public.sp_sources_refresh_health()")
    data = _as(conn, admin, "select public.sp_admin_overview()")
    assert data["items"]["discovered_today"] >= 1 and data["broken_link_reports"] == 1
    assert data["sources"]["failing"] >= 1 and data["sources"]["awaiting"] >= 1
    assert any("Codeforces" in a for a in data["alerts"])
    assert any(a.startswith("No collection succeeded") for a in data["alerts"])
    by_cat = {c["category"]: c for c in data["coverage"]}
    assert by_cat["hackathon"]["items"] >= 1 and by_cat["scholarship"]["sources"] >= 1
    assert data["domains"]["ai"] >= 1
    text = json.dumps(data)
    assert "private-student@example.com" not in text and "Private Name" not in text
    conn.execute("delete from public.collector_runs")


def test_admin_actions_change_sources_reports_items_and_queues(conn):
    from psycopg.types.json import Jsonb
    admin = _admin(conn, "ops2@example.com")
    student = _signup(conn, "suggester@example.com")
    _as(conn, admin, "select public.sp_admin_source_set('codeforces', false, true)")
    row = conn.execute("select enabled, retry_requested_at is not null from public.sp_sources where id = 'codeforces'").fetchone()
    assert row == (False, True)
    _as(conn, admin, "select public.sp_admin_source_set('codeforces', true)")

    event_id = _event(conn, "Sample misfiled item", "news", ["ai"])
    _as(conn, student, "select public.sp_report_event(%s, 'incorrect_info', 'This is a workshop')", (event_id,))
    reports = _as(conn, admin, "select public.sp_admin_reports()")
    assert reports[0]["event_id"] == event_id and reports[0]["notes"] == ["This is a workshop"]
    _as(conn, admin, "select public.sp_admin_correct_event(%s, %s)", (event_id, Jsonb({"category": "workshop"})))
    _as(conn, admin, "select public.sp_admin_resolve_reports(%s, true)", (event_id,))
    assert conn.execute("select category, active from public.events where id = %s", (event_id,)).fetchone() == ("workshop", False)
    assert _as(conn, admin, "select public.sp_admin_reports()") == []
    with pytest.raises(errors.InvalidParameterValue):
        _as(conn, admin, "select public.sp_admin_correct_event(%s, %s)", (event_id, Jsonb({"category": "party"})))

    sub = _as(conn, student, "select public.sp_submit_opportunity(%s)",
              (Jsonb({"title": "Sample State Scholarship", "url": "https://scholarship.example.gov.in/apply",
                      "category": "scholarship", "organizer": "Sample Department"}),))["id"]
    queue = _as(conn, admin, "select public.sp_admin_queue()")
    assert [s["id"] for s in queue["submissions"]] == [sub]
    approved = _as(conn, admin, "select public.sp_admin_review_submission(%s, true)", (sub,))
    row = conn.execute("select category, verified, verification_note from public.events where id = %s",
                       (approved["event_id"],)).fetchone()
    assert row[0] == "scholarship" and row[1] is False and "Community suggestion" in row[2]
    with pytest.raises(errors.NoDataFound):
        _as(conn, admin, "select public.sp_admin_review_submission(%s, true)", (sub,))

    org = _signup(conn, "dean@sample-college.ac.in")
    _as(conn, org, "select public.sp_request_publisher('Sample College', 'https://sample-college.ac.in', 'sample-college.ac.in')")
    req = _as(conn, admin, "select public.sp_admin_queue()")["publisher_requests"][0]
    assert req["email_domain_match"] is True
    made = _as(conn, admin, "select public.sp_admin_review_publisher(%s, true)", (req["id"],))
    assert len(made["signing_secret"]) == 64
    assert conn.execute("select count(*) from public.sp_publishers where name = 'Sample College'").fetchone()[0] == 1


def test_organizer_details_are_allow_listed_and_shown(conn):
    pub, _ = _publisher(conn, _admin(conn, "admin-details@example.com"))
    result = _deliver(conn, pub, "delivery-details-1", action="publish", external_id="intern-1",
                      title="Sample University Research Internship", category="internship",
                      url="https://events.sample-univ.edu/intern",
                      details={"stipend": "Rs 10,000 a month", "skills": ["Python", " ", "SQL"] + [f"s{i}" for i in range(30)],
                               "duration": "8 weeks", "certificate": True, "secret_admin_flag": "x",
                               "team_size": {"nested": "dropped"}})
    stored = conn.execute("select details::jsonb from public.events where id = %s", (result["event_id"],)).fetchone()[0]
    assert stored["stipend"] == "Rs 10,000 a month" and stored["certificate"] is True
    assert stored["skills"][:2] == ["Python", "SQL"] and len(stored["skills"]) == 20
    assert "secret_admin_flag" not in stored and "team_size" not in stored
    user = _signup(conn, "details-reader@example.com")
    shown = _as(conn, user, "select public.sp_event(%s)", (result["event_id"],))
    assert shown["details"]["duration"] == "8 weeks"


def test_notifications_respect_how_and_where_a_student_can_take_part(conn):
    _reset_notify(conn)
    from psycopg.types.json import Jsonb
    online_only = _signup(conn, "online-only@example.com", domains=["ai"])
    hyderabad = _signup(conn, "hyderabad@example.com", domains=["ai"])
    telangana = _signup(conn, "telangana@example.com", domains=["ai"])
    anywhere = _signup(conn, "anywhere@example.com", domains=["ai"])
    _as(conn, online_only, "select public.sp_notify_settings_set(%s)", (Jsonb({"modes": ["online"]}),))
    _as(conn, hyderabad, "select public.sp_notify_settings_set(%s)",
        (Jsonb({"modes": ["offline"], "places": ["Hyderabad"]}),))
    _as(conn, telangana, "select public.sp_notify_settings_set(%s)", (Jsonb({"places": ["telangana"]}),))

    def item(name, mode, location):
        event_id = _event(conn, f"Sample {name} AI workshop", "workshop", ["ai"], deadline_in_days=10)
        conn.execute("update public.events set mode = %s, location = %s where id = %s", (mode, location, event_id))
        return event_id

    online = item("online", "online", "Online")
    hyd = item("Hyderabad", "offline", "Hyderabad, Telangana")
    blr = item("Bengaluru", "offline", "Bengaluru, Karnataka")
    unknown = item("unknown", "", "")
    hybrid = item("hybrid", "hybrid", "Bengaluru, Karnataka")
    remote = item("remote", "", "Remote (India)")
    conn.execute("select public.sp_plan_new(%s)", ([online, hyd, blr, unknown, hybrid, remote],))
    got = {}
    for user, event_id in conn.execute("select user_id::text, event_id from public.sp_notification_outbox").fetchall():
        got.setdefault(user, set()).add(event_id)
    assert got[online_only] == {online, unknown, hybrid, remote}
    assert got[hyderabad] == {hyd, unknown}  # online items left out; hybrid in Bengaluru too far
    assert got[telangana] == {online, hyd, unknown, hybrid, remote}
    assert got[anywhere] == {online, hyd, blr, unknown, hybrid, remote}

    # Stored cleanly; settings sent without them keep them.
    _as(conn, hyderabad, "select public.sp_notify_settings_set(%s)",
        (Jsonb({"places": [" Hyderabad ", "hyderabad", "Ranga Reddy"]}),))
    _as(conn, hyderabad, "select public.sp_notify_settings_set(%s)", (Jsonb({"frequency": "daily"}),))
    settings = _as(conn, hyderabad, "select public.sp_notify_settings_get()")
    assert settings["places"] == ["Hyderabad", "Ranga Reddy"] and settings["modes"] == ["offline"]
    assert settings["frequency"] == "daily"
    for bad, message in (({"modes": ["teleport"]}, "Modes must be"),
                         ({"places": [f"Town{c}" for c in "abcdef"]}, "At most five"),
                         ({"places": ["Hyd%"]}, "letters only"),
                         ({"places": "Hyderabad"}, "must be a list")):
        with pytest.raises(errors.InvalidParameterValue, match=message):
            _as(conn, hyderabad, "select public.sp_notify_settings_set(%s)", (Jsonb(bad),))


def test_uncertain_categories_wait_for_an_admin_check(conn):
    from psycopg.types.json import Jsonb
    admin = _admin(conn, "category-admin@example.com")
    student = _signup(conn, "category-student@example.com", domains=["ai"])
    first = _event(conn, "Sample AI innovation challenge", "hackathon", ["ai"], deadline_in_days=10)
    second = _event(conn, "Sample AI quiz contest", "quiz", ["ai"], deadline_in_days=10)
    conn.execute("update public.events set review_reason = 'Equally likely: Quizzes or Coding contests' "
                 "where id = any(%s)", ([first, second],))
    assert _as(conn, admin, "select public.sp_admin_overview()")["category_checks"] >= 2
    queue = _as(conn, admin, "select public.sp_admin_queue()")["category_checks"]
    waiting = {row["id"]: row for row in queue}
    assert waiting[second]["reason"].startswith("Equally likely") and waiting[second]["category"] == "quiz"
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, student, "select public.sp_admin_review_category(%s)", (first,))
    _as(conn, admin, "select public.sp_admin_review_category(%s)", (first,))  # confirmed as it is
    _as(conn, admin, "select public.sp_admin_review_category(%s, 'contest')", (second,))
    rows = dict(conn.execute("select id, category from public.events where id = any(%s)", ([first, second],)).fetchall())
    assert rows == {first: "hackathon", second: "contest"}
    assert not {first, second} & {r["id"] for r in _as(conn, admin, "select public.sp_admin_queue()")["category_checks"]}
    with pytest.raises(errors.NoDataFound):
        _as(conn, admin, "select public.sp_admin_review_category(%s)", (first,))  # already checked
    conn.execute("update public.events set review_reason = 'x' where id = %s", (first,))
    with pytest.raises(errors.InvalidParameterValue, match="Unknown category"):
        _as(conn, admin, "select public.sp_admin_review_category(%s, 'party')", (first,))
    _as(conn, admin, "select public.sp_admin_correct_event(%s, %s)", (first, Jsonb({"category": "workshop"})))
    assert conn.execute("select review_reason from public.events where id = %s", (first,)).fetchone()[0] == ""


def test_students_can_follow_an_empty_category_once(conn):
    _reset_notify(conn)
    from psycopg.types.json import Jsonb
    conn.execute("delete from public.sp_category_watches")
    keen = _signup(conn, "keen@example.com", domains=["law"])  # domains do not matter for a watch
    muted = _signup(conn, "muted@example.com")
    _as(conn, muted, "select public.sp_notify_settings_set(%s)", (Jsonb({"frequency": "off"}),))
    assert _as(conn, keen, "select public.sp_watch_category('scholarship')") == {"category": "scholarship", "watching": True}
    _as(conn, keen, "select public.sp_watch_category('scholarship')")  # twice is fine
    _as(conn, muted, "select public.sp_watch_category('scholarship')")
    _as(conn, keen, "select public.sp_watch_category('quiz')")
    _as(conn, keen, "select public.sp_watch_category('quiz', false)")
    assert _as(conn, keen, "select public.sp_my_category_watches()") == ["scholarship"]
    with pytest.raises(errors.InvalidParameterValue):
        _as(conn, keen, "select public.sp_watch_category('party')")
    with pytest.raises(errors.InsufficientPrivilege):
        _as(conn, None, "select public.sp_watch_category('quiz')")

    older = _event(conn, "Sample engineering scholarship", "scholarship", ["general"], deadline_in_days=20)
    newer = _event(conn, "Sample merit scholarship", "scholarship", ["general"], deadline_in_days=30)
    assert conn.execute("select public.sp_plan_category_watches(%s)", ([older, newer],)).fetchone()[0] == 1
    rows = conn.execute("select user_id::text, event_id, kind from public.sp_notification_outbox").fetchall()
    assert rows == [(keen, newer, "category_available")]
    assert _as(conn, keen, "select public.sp_my_category_watches()") == []  # the watch ended
    assert _as(conn, muted, "select public.sp_my_category_watches()") == ["scholarship"]  # kept while off
    pulled = _as(conn, keen, "select public.sp_my_notifications()")["items"]
    assert pulled[0]["kind"] == "category_available" and pulled[0]["category_label"] == "Scholarships"


def test_what_a_student_asked_for_is_delivered_before_a_backlog(conn):
    _reset_notify(conn)
    puller = _signup(conn, "backlog-pull@example.com", domains=["ai"])
    pushed = _signup(conn, "backlog-push@example.com", domains=["ai"])
    _as(conn, pushed, "select public.sp_register_device(%s, 'android')", ("fcm-token-" + "z" * 30,))
    papers = [_event(conn, f"Sample backlog paper {n}", "research", ["ai"], deadline_in_days=20) for n in range(3)]
    quiz = _event(conn, "Sample followed quiz", "quiz", ["law"], deadline_in_days=20)
    for user in (puller, pushed):
        for event_id in papers:  # waiting longer than the quiz
            conn.execute(
                "insert into public.sp_notification_outbox (user_id, event_id, kind, due_at) "
                "values (%s, %s, 'new', now() - interval '1 hour')", (user, event_id))
        conn.execute(
            "insert into public.sp_notification_outbox (user_id, event_id, kind, due_at) "
            "values (%s, %s, 'category_available', now() - interval '1 minute')", (user, quiz))
    first = _as(conn, puller, "select public.sp_my_notifications(2)")["items"]
    assert [i["event_id"] for i in first][0] == quiz and len(first) == 2
    rest = _as(conn, puller, "select public.sp_my_notifications(20)")["items"]
    assert len(rest) == 2 and {i["kind"] for i in rest} == {"new"}  # nothing lost
    claimed = conn.execute("select event_id from public.sp_outbox_claim(1)").fetchall()
    assert claimed == [(quiz,)]


def test_other_sources_links_are_offered_as_alternatives(conn):
    from psycopg.types.json import Jsonb
    student = _signup(conn, "alternates@example.com", domains=["ai"])
    event_id = _event(conn, "Sample alternates hackathon", "hackathon", ["ai"], deadline_in_days=10)
    conn.execute("update public.events set alternates = %s where id = %s", (Jsonb([
        {"source": "hackerearth", "url": "https://www.hackerearth.com/challenges/sample"},
        {"source": "unknown_feed", "url": "http://insecure.example/sample"},
    ]), event_id))
    shown = _as(conn, student, "select public.sp_event(%s)", (event_id,))
    assert shown["also_listed"] == [{"source": "hackerearth", "source_label": "HackerEarth challenges",
                                     "url": "https://www.hackerearth.com/challenges/sample"}]
    other = _event(conn, "Sample plain hackathon", "hackathon", ["ai"], deadline_in_days=10)
    assert _as(conn, student, "select public.sp_event(%s)", (other,))["also_listed"] == []


def test_test_only_organizers_notify_nobody(conn):
    _reset_notify(conn)
    conn.execute("delete from public.sp_category_watches")
    pub, _ = _publisher(conn, _admin(conn, "test-only-admin@example.com"))
    fan = _signup(conn, "test-only-fan@example.com")  # no domains: would match everything
    _as(conn, fan, "select public.sp_watch_category('workshop')")
    conn.execute("update public.sp_publishers set test_only = true where id = %s", (pub,))
    made = _deliver(conn, pub, "test-only-1", action="publish", external_id="t-1", category="workshop",
                    title="[TEST] Sample staging workshop", url="https://events.sample-univ.edu/w",
                    deadline="2030-01-10T12:00:00Z")
    assert made["event_id"]
    assert conn.execute("select count(*) from public.sp_notification_outbox").fetchone()[0] == 0
    assert _as(conn, fan, "select public.sp_my_category_watches()") == ["workshop"]  # not used up
    conn.execute("update public.sp_publishers set test_only = false where id = %s", (pub,))
    _deliver(conn, pub, "test-only-2", action="publish", external_id="t-2", category="workshop",
             title="Sample real workshop", url="https://events.sample-univ.edu/w2", deadline="2030-01-10T12:00:00Z")
    kinds = {k for (k,) in conn.execute("select kind from public.sp_notification_outbox where user_id = %s", (fan,))}
    assert kinds == {"new", "category_available"}
