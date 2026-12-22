"""Read-only feed diagnosis: does the database an APK reads actually hold data?

    DATABASE_URL=... python backend/deploy/diagnose_feed.py <label>

Prints only aggregate counts, dates, source names and yes/no checks. Runs in a
read-only transaction; never prints the address, row contents or error text.
"""
from __future__ import annotations

import os
import sys
from pathlib import Path
from urllib.parse import urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent))
from ai_staging import CA_FILE, classify_db_error  # noqa: E402

CATEGORIES = (
    "hackathon", "contest", "quiz", "internship", "research",
    "news", "workshop", "conference", "scholarship",
)
RPCS = ("sp_feed", "sp_events", "sp_events_filtered", "sp_saved_filtered", "sp_new_for_me", "sp_event")


def connect(url: str):
    import psycopg

    host = urlsplit(url).hostname or ""
    tls = (
        {"sslmode": "verify-full", "sslrootcert": str(CA_FILE)}
        if host.endswith(".pooler.supabase.com") or host.endswith(".supabase.co")
        else {"sslmode": "require"}
    )
    return psycopg.connect(url, connect_timeout=15, **tls)


def report(conn) -> list[str]:
    out: list[str] = []
    with conn.cursor() as cur:
        cur.execute("set transaction read only")
        cur.execute("select to_regclass('public.events') is not null")
        if not cur.fetchone()[0]:
            return ["events table: MISSING (schema never applied here)"]
        # "Visible" uses the feed's own rule when the database has it.
        cur.execute("select to_regprocedure('public.sp_recent_events()') is not null")
        if cur.fetchone()[0]:
            visible_sql = "count(*) filter (where id in (select id from public.sp_recent_events()))"
        else:
            visible_sql = ("count(*) filter (where active and coalesce(published_at, first_seen_at) "
                           ">= now() - interval '120 days')")
        cur.execute(
            f"""
            select category, count(*) as total, {visible_sql} as visible, max(first_seen_at) as newest
            from public.events group by category
            """
        )
        rows = {r[0]: r[1:] for r in cur.fetchall()}
        out.append("category       total  visible  newest_seen_utc")
        for c in CATEGORIES:
            total, visible, newest = rows.get(c, (0, 0, None))
            out.append(f"{c:<13} {total:>6} {visible:>8}  {newest:%Y-%m-%d %H:%M}" if newest
                       else f"{c:<13} {total:>6} {visible:>8}  -")
        others = sorted(set(rows) - set(CATEGORIES))
        if others:
            out.append(f"other categories present: {', '.join(others)}")
        cur.execute("select count(distinct source), max(finished_at) from public.collector_runs")
        sources, last = cur.fetchone()
        out.append(f"collector runs: {sources} sources, last finished {last:%Y-%m-%d %H:%M} UTC"
                   if last else "collector runs: none ever recorded")
        cur.execute(
            """
            select source, bool_or(error is null) filter (where finished_at > now() - interval '1 day'),
                   coalesce(sum(found) filter (where finished_at > now() - interval '1 day'), 0)
            from public.collector_runs group by source order by source
            """
        )
        for source, ok, found in cur.fetchall():
            state = "ok" if ok else ("failing" if ok is False else "no run in 24h")
            out.append(f"  source {source:<28} last 24h: {state:<14} items seen {found}")
        for rpc in RPCS:
            cur.execute(
                """
                select coalesce(bool_or(has_function_privilege('authenticated', p.oid, 'execute')), false),
                       coalesce(bool_or(has_function_privilege('anon', p.oid, 'execute')), false),
                       count(*)
                from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                where n.nspname = 'public' and p.proname = %s
                """,
                (rpc,),
            )
            student, anonymous, count = cur.fetchone()
            out.append(f"rpc {rpc:<19} exists={count > 0} student={student} anonymous={anonymous}")
    return out


def main() -> int:
    label = sys.argv[1] if len(sys.argv) > 1 else "database"
    url = os.environ.get("DATABASE_URL", "").strip()
    if not url:
        print(f"[{label}] DATABASE_URL is not set; skipped.")
        return 0
    try:
        with connect(url) as conn:
            lines = report(conn)
    except Exception as exc:  # noqa: BLE001 - classified, never echoed
        print(f"[{label}] could not read: {type(exc).__name__} ({classify_db_error(exc)})")
        return 1
    print(f"[{label}]")
    for line in lines:
        print("  " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
