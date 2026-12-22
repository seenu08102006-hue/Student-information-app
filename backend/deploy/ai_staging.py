"""Explicit, fail-closed StudentSphere staging deployment.

No secret values, account IDs, response bodies or database exceptions are
printed. This is deliberately tied to the owner's existing staging project.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import re
import sys
import time
import uuid
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import parse_qs, unquote, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

REF = "kgnbwbhbzekguccyerdl"
BRANCH = "refs/heads/feat/personal-ai-assistant"
URL = f"https://{REF}.supabase.co"
POOL = "aws-1-eu-west-1.pooler.supabase.com"
# Supabase's database servers present a chain that ends in their own root, which
# no public certificate list contains. This is Supabase's published "Supabase
# Root 2021 CA" (public, not a secret); its hash is pinned so a changed file is
# refused.
CA_FILE = Path(__file__).with_name("supabase-root-ca-2021.crt")
CA_SHA256 = "700723581420dd1ac98fd7e9ac529f0ef210eadcaf87fc868a3ad7d114c2f3b7"
MIGRATIONS = Path(__file__).resolve().parents[2] / "supabase" / "migrations"
FEATURES = (
    "ai_assistant", "ai_goal_generation", "ai_quiz_generation",
    "ai_course_analysis", "ai_practice_generation", "ai_skill_gap_analysis",
    "ai_research_summary", "ai_news_summary", "ai_opportunity_matching",
    "ai_career_recommendations",
)
PRIVATE = (
    "sp_assistant_test_users", "sp_assistant_privacy", "sp_assistant_threads",
    "sp_assistant_messages", "sp_assistant_memory", "sp_assistant_requests",
    "sp_assistant_quizzes", "sp_assistant_roadmaps", "sp_assistant_summaries",
)


class Hold(RuntimeError):
    pass


_DB_REASONS = (
    ("password authentication failed", "the database rejected the user name or password"),
    ("tenant or user not found", "the pooler does not recognise this project or its region"),
    ("certificate verify failed", "the TLS certificate could not be verified"),
    ("certificate", "the TLS certificate could not be verified"),
    ("timeout expired", "the connection timed out"),
    ("timed out", "the connection timed out"),
    ("could not translate host name", "the server name was not found"),
    ("name or service not known", "the server name was not found"),
    ("connection refused", "the server refused the connection"),
    ("ssl", "the TLS settings were rejected"),
)


def classify_db_error(exc):
    """A fixed phrase for a connection failure. The raw message may contain
    private values, so it is never returned or printed."""
    text = str(exc).lower()
    for needle, reason in _DB_REASONS:
        if needle in text:
            return reason
    return "unclassified connection problem"


def require(condition, reason):
    if not condition:
        raise Hold(reason)


def validate(env):
    require(env.get("GITHUB_REF") == BRANCH, "Wrong deployment branch")
    require(env.get("STAGING_ENABLED") == "true" and
            env.get("STAGING_AI_READY") == "true", "Staging deployment not authorized")
    require(env.get("STAGING_REF") == REF and env.get("STAGING_URL", "").rstrip("/") == URL,
            "Staging project mismatch")
    prod = env.get("PRODUCTION_URL", "").rstrip("/")
    require(bool(re.fullmatch(r"https://[a-z0-9]{20}\.supabase\.co", prod)) and prod != URL,
            "Production URL must be present and different")
    key = env.get("STAGING_KEY", "")
    if not key.startswith("sb_publishable_"):
        try:
            payload = key.split(".")
            require(len(payload) == 3, "Invalid public key")
            claims = json.loads(base64.urlsafe_b64decode(payload[1] + "=" * (-len(payload[1]) % 4)))
            require(claims.get("role") == "anon" and claims.get("ref") == REF,
                    "Use a public staging anon key")
        except (ValueError, TypeError, AttributeError, IndexError) as exc:
            raise Hold("Invalid public staging key") from exc
    require(len(key) > 25 and not any(c.isspace() for c in key), "Missing public key")
    db = urlsplit(env.get("DATABASE_URL", ""))
    query = parse_qs(db.query, strict_parsing=True)
    require(db.scheme == "postgresql" and db.hostname == POOL and db.port == 5432
            and db.username == f"postgres.{REF}" and db.password and db.path == "/postgres"
            and not db.fragment and set(query) == {"sslmode"}
            and query["sslmode"] in (["require"], ["verify-full"]),
            "Use the designated staging session pooler with TLS")
    require(CA_FILE.is_file() and hashlib.sha256(CA_FILE.read_bytes().replace(b"\r\n", b"\n")).hexdigest() == CA_SHA256,
            "The pinned Supabase certificate file is missing or changed")
    # Ignore connection-string options entirely; reconstruct connection settings.
    uid = env.get("STAGING_AI_TEST_USER", "").strip()
    try:
        uid = str(uuid.UUID(uid)) if uid else None
    except ValueError as exc:
        raise Hold("Test account must be a UUID") from exc
    return {
        "host": POOL, "port": 5432, "dbname": "postgres", "user": db.username,
        "password": unquote(db.password), "sslmode": "verify-full",
        "sslrootcert": str(CA_FILE), "connect_timeout": 12,
    }, uid


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def http_status(path, key, *, payload=None, bearer=None):
    headers = {"apikey": key, "Content-Type": "application/json"}
    if bearer:
        headers["Authorization"] = "Bearer " + bearer
    req = Request(URL + path, headers=headers,
                  data=json.dumps(payload).encode() if payload is not None else None)
    try:
        with build_opener(NoRedirect()).open(req, timeout=20) as response:
            return response.status
    except HTTPError as exc:
        return exc.code


def table_exists(conn, name):
    return conn.execute("select to_regclass(%s) is not null", ("public." + name,)).fetchone()[0]


def setting(conn, name):
    return conn.execute("select value from public.sp_settings where key=%s", (name,)).fetchone()


def guard_database(conn, uid):
    require(all(table_exists(conn, t) for t in (
        "sp_settings", "sp_goals", "sp_goal_files", "sp_goal_ai_history", "sp_profiles",
    )), "Install the Phase 1 staging schema first")
    # Do not touch a project with existing subscription checkout or purchase tests.
    require(setting(conn, "play_checkout_enabled") in (None, (False,)) and
            setting(conn, "play_test_mode") in (None, (False,)),
            "Existing subscription testing must not be disrupted")
    if table_exists(conn, "sp_billing_purchases"):
        require(not conn.execute("select exists(select 1 from public.sp_billing_purchases)").fetchone()[0],
                "Existing billing records: use separate staging")
    if table_exists(conn, "sp_assistant_test_users"):
        require(setting(conn, "assistant_v2_enabled") != (True,) or
                (setting(conn, "assistant_v2_development") == (True,) and
                 setting(conn, "assistant_v2_provider") == ("mock",)),
                "Existing live assistant must not be changed")
        require(not conn.execute(
            "select exists(select 1 from public.sp_assistant_test_users where user_id is distinct from %s::uuid)",
            (uid,),
        ).fetchone()[0], "Existing AI pilot accounts must not be disrupted")
    if uid:
        require(conn.execute(
            "select exists(select 1 from auth.users u join public.sp_profiles p on p.user_id=u.id "
            "where u.id=%s and u.email_confirmed_at is not null)", (uid,)
        ).fetchone()[0], "Choose an existing, confirmed disposable staging account")


def check_permissions(conn):
    for name in PRIVATE:
        require(conn.execute(
            "select relrowsecurity from pg_class where oid=to_regclass(%s)",
            ("public." + name,),
        ).fetchone() == (True,), "Assistant private table missing RLS")
        for role in ("anon", "authenticated"):
            for privilege in ("SELECT", "INSERT", "UPDATE", "DELETE", "TRUNCATE", "REFERENCES", "TRIGGER"):
                require(not conn.execute("select has_table_privilege(%s,%s,%s)",
                    (role, "public." + name, privilege)).fetchone()[0],
                    "Assistant private table has client privileges")
    for signature in (
        "sp_assistant_reserve(uuid,uuid,uuid,text,text,text,text,bigint,bigint,bigint)",
        "sp_assistant_context(uuid,uuid,text,text,text)",
        "sp_assistant_finish(uuid,uuid,boolean,text,jsonb,jsonb,jsonb,integer,integer)",
    ):
        for role, allowed in (("anon", False), ("authenticated", False), ("service_role", True)):
            require(conn.execute("select has_function_privilege(%s,%s,'EXECUTE')",
                (role, "public." + signature)).fetchone()[0] == allowed,
                "Assistant service function grants incorrect")
    for signature in ("sp_assistant_manage(text,jsonb)", "sp_assistant_roadmap(uuid,boolean,integer)"):
        for role, allowed in (("anon", False), ("authenticated", True)):
            require(conn.execute("select has_function_privilege(%s,%s,'EXECUTE')",
                (role, "public." + signature)).fetchone()[0] == allowed,
                "Assistant client function grants incorrect")


def prepare(conn, uid):
    guard_database(conn, uid)
    # Only the additive subscription prerequisites and personal AI migrations.
    # Do NOT replay schema.sql, change existing goals, or deploy billing functions.
    files = sorted(MIGRATIONS.glob("20261222000[1-6]_*.sql"))
    require(len(files) == 6, "Expected six reviewed migration files")
    for file in files:
        conn.execute(file.read_text(encoding="utf-8"))
    conn.execute("update public.sp_settings set value='false' where key='assistant_v2_enabled'")
    conn.execute("update public.sp_settings set value='true' where key='assistant_v2_development'")
    conn.execute("update public.sp_settings set value='\"mock\"' where key='assistant_v2_provider'")
    check_permissions(conn)
    require(setting(conn, "play_checkout_enabled") == (False,), "Checkout must remain disabled")
    print("Additive migrations and RLS/function-grant checks passed; AI remains disabled.")


def activate(conn, uid):
    guard_database(conn, uid)
    check_permissions(conn)
    if not uid:
        print("No disposable test account selected; AI remains disabled.")
        return
    conn.execute("insert into public.sp_assistant_test_users(user_id) values(%s) on conflict do nothing", (uid,))
    conn.execute("update public.sp_feature_config set enabled=true where implemented and feature=any(%s)", (list(FEATURES),))
    conn.execute("update public.sp_settings set value='true' where key='assistant_v2_enabled'")
    require(conn.execute("select public.sp_assistant_allowed(%s)", (uid,)).fetchone() == (True,),
            "Selected test account did not receive fixture access")
    other = str(uuid.uuid4())
    require(conn.execute("select public.sp_assistant_allowed(%s)", (other,)).fetchone() == (False,),
            "Non-allowlisted account must not see assistant")
    require(setting(conn, "play_checkout_enabled") == (False,), "Checkout must remain disabled")
    print("Zero-cost fixture enabled for exactly one selected staging account; all other users blocked.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("validate", "prepare", "verify", "activate"))
    args = parser.parse_args()
    try:
        params, uid = validate(os.environ)
        key = os.environ["STAGING_KEY"]
        require(http_status("/auth/v1/settings", key) == 200, "Public staging API key check failed")
        if args.action == "validate":
            print("Staging project, API and TLS configuration validated.")
            return
        if args.action == "verify":
            # Check genuine Edge code, anonymous and invalid-token handling; allow for rollout.
            for _ in range(6):
                anonymous = http_status("/functions/v1/ai-assistant-v2", key, payload={})
                invalid = http_status("/functions/v1/ai-assistant-v2", key, payload={}, bearer="invalid-fixture-token")
                if anonymous == invalid == 401:
                    break
                time.sleep(5)
            else:
                raise Hold("Edge deployment failed anonymous/invalid-token checks")
            print("Live Edge endpoint rejects anonymous and invalid tokens.")
            return
        import psycopg
        with psycopg.connect(**params) as conn:
            conn.execute("set local lock_timeout='10s'")
            conn.execute("set local statement_timeout='90s'")
            conn.execute("select pg_advisory_xact_lock(70123981)")
            (prepare if args.action == "prepare" else activate)(conn, uid)
    except Hold as exc:
        print(f"Staging held: {exc}", file=sys.stderr)
        sys.exit(1)
    except Exception as exc:
        # Exceptions may contain credentials or private database values.
        reason = classify_db_error(exc) if type(exc).__name__ == "OperationalError" else None
        detail = f" ({reason})" if reason else ""
        print(f"Staging held: {type(exc).__name__}{detail}; inspect privately, no sensitive details logged.", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
