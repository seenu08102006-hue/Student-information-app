"""Server-side commands. Run from the backend folder:

    python -m app.cli create-owner you@example.com
    python -m app.cli list-owners
    python -m app.cli reset-password you@example.com
    python -m app.cli import-legacy data/studentpulse.db
    python -m app.cli supabase-setup      (Supabase mode, DATABASE_URL set)
    python -m app.cli collect-once        (Supabase mode, run by GitHub Actions)

The owner role is granted only here, on the server, never over the network, so
a stolen student login can never become an admin login. Passwords are typed
at a hidden prompt, never passed on the command line (where shell history
and process lists would record them).
"""
from __future__ import annotations

import argparse
import getpass
import json
import sqlite3
import sys
from datetime import datetime, timezone
from pathlib import Path

from sqlalchemy import select

from .core.audit import audit
from .core.db import migrate, session_scope
from .core.models import Bookmark, Event, User
from .core.security import EMAIL_RE, hash_password, password_problem


def _ask_password() -> str:
    while True:
        first = getpass.getpass("New password (hidden): ")
        problem = password_problem(first)
        if problem:
            print(problem)
            continue
        if first != getpass.getpass("Repeat password: "):
            print("Passwords did not match. Try again.")
            continue
        return first


def create_owner(email: str) -> int:
    email = email.strip().lower()
    if not EMAIL_RE.match(email):
        print("That is not a valid email address.")
        return 2
    migrate()
    with session_scope() as db:
        user = db.scalar(select(User).where(User.email == email))
        if user is None:
            user = User(email=email, password_hash=hash_password(_ask_password()),
                        name="Owner", role="owner")
            db.add(user)
            created = True
        else:
            user.role = "owner"
            created = False
        db.flush()
        audit(db, "cli.owner_granted", actor_id=user.id, target=email,
              detail={"created": created}, commit=False)
    print(("Created owner account " if created else "Promoted to owner: ") + email)
    return 0


def list_owners() -> int:
    migrate()
    with session_scope() as db:
        for owner in db.scalars(select(User).where(User.role == "owner")):
            print(f"{owner.id}\t{owner.email}\t{'active' if owner.is_active else 'DISABLED'}")
    return 0


def reset_password(email: str) -> int:
    migrate()
    with session_scope() as db:
        user = db.scalar(select(User).where(User.email == email.strip().lower()))
        if user is None:
            print("No account with that email.")
            return 1
        user.password_hash = hash_password(_ask_password())
        user.token_version += 1  # every existing login stops working
        audit(db, "cli.password_reset", actor_id=user.id, target=user.email, commit=False)
    print("Password changed. The account was signed out everywhere.")
    return 0


def _legacy_time(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        parsed = datetime.fromisoformat(value)
    except ValueError:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def import_legacy(path: str) -> int:
    """Carry accounts and bookmarks over from the first (SQLite-only) version.

    Passwords come across as they are: the old and new versions use the same
    salted PBKDF2 hash, so nobody has to reset anything. Events are not copied;
    the collector re-gathers them. Safe to run again: accounts that already
    exist are left alone.
    """
    source = Path(path)
    if not source.is_file():
        print(f"No such file: {source}")
        return 1
    migrate()
    old = sqlite3.connect(f"file:{source.as_posix()}?mode=ro", uri=True)
    old.row_factory = sqlite3.Row
    try:
        old_users = old.execute("SELECT * FROM users ORDER BY id").fetchall()
        old_marks = old.execute(
            "SELECT b.user_id, e.url, e.title FROM bookmarks b JOIN events e ON e.id = b.event_id"
        ).fetchall()
        email_of = {r["id"]: r["email"] for r in old_users}
    except sqlite3.DatabaseError as exc:
        old.close()
        print(f"That does not look like a StudentPulse database: {exc}")
        return 1

    added = skipped = marks = 0
    with session_scope() as db:
        for row in old_users:
            email = row["email"].strip().lower()
            if db.scalar(select(User).where(User.email == email)):
                skipped += 1
                continue
            db.add(User(
                email=email,
                password_hash=row["password_hash"],
                name=row["name"] or "",
                institution=row["institution"] or "",
                graduation_year=row["graduation_year"],
                domains=json.loads(row["domains"] or "[]"),
                categories=json.loads(row["categories"] or "[]"),
                created_at=_legacy_time(row["created_at"]) or datetime.now(timezone.utc),
                last_seen_at=_legacy_time(row["last_seen_at"]),
            ))
            added += 1
        db.flush()

        # Bookmarks: match the saved item by its link, once the collector has
        # re-gathered it. Items it has not found again are skipped.
        for mark in old_marks:
            user = db.scalar(select(User).where(User.email == email_of[mark["user_id"]].strip().lower()))
            event = db.scalar(select(Event).where(Event.url == mark["url"]))
            if user and event and db.get(Bookmark, (user.id, event.id)) is None:
                db.add(Bookmark(user_id=user.id, event_id=event.id))
                marks += 1
        audit(db, "cli.legacy_import", detail={"accounts": added, "skipped": skipped,
                                               "bookmarks": marks}, commit=False)
    old.close()
    print(f"Imported {added} account(s); {skipped} already existed; {marks} bookmark(s) restored.")
    return 0


def _connection_hint(message: str) -> str | None:
    """Plain-language advice for the usual database connection failures."""
    text = message.lower()
    if "password authentication failed" in text:
        return ("The database refused the password. Use the DATABASE password (not your "
                "Supabase login). If unsure, reset it: Supabase -> Project Settings -> "
                "Database -> Reset database password, then paste the new one.")
    if "tenant or user not found" in text:
        return ("Supabase does not recognise that user name. Copy the Session pooler URI "
                "again; the user must look like postgres.<project-ref>.")
    if "could not translate host name" in text or "getaddrinfo failed" in text:
        return "That host name could not be found. Check the URI and your internet connection."
    if "timeout" in text or "timed out" in text:
        return ("The database did not answer in time. Your network may block port 5432; "
                "try another network (for example a phone hotspot).")
    return None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m app.cli")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("create-owner", help="create or promote an owner").add_argument("email")
    sub.add_parser("list-owners", help="show owner accounts")
    sub.add_parser("reset-password", help="set a new password for any account").add_argument("email")
    sub.add_parser("import-legacy", help="carry accounts over from the first version's database").add_argument("path")
    sub.add_parser("supabase-setup", help="create or update the Supabase schema (Supabase mode)")
    once = sub.add_parser("collect-once", help="run every collector once, then exit (Supabase mode)")
    once.add_argument(
        "--skip-schema", action="store_true",
        help="only collect; do not apply schema or migrations (schema is deployed separately)",
    )
    sub.add_parser(
        "run-worker",
        help="run collection continuously (each source on its own interval) and process pushed content",
    )
    sub.add_parser(
        "realtime-keepalive",
        help="join a public Realtime channel once so database broadcasts have their daily partitions "
             "(reads SUPABASE_URL and SUPABASE_ANON_KEY)",
    )
    ws = sub.add_parser("websub-subscribe", help="ask a WebSub hub to push a feed source's updates")
    ws.add_argument("source")
    ws.add_argument("hub")
    ws.add_argument("functions_base", help="https://<project>.supabase.co")
    args = parser.parse_args(argv)
    if args.command == "realtime-keepalive":
        import os

        from .services.realtime_keepalive import keep_ready

        result = keep_ready(os.environ.get("SUPABASE_URL", ""), os.environ.get("SUPABASE_ANON_KEY", ""))
        print(f"Realtime keep-alive: {result}")
        if result != "ok" and os.environ.get("GITHUB_ACTIONS"):
            # Best effort: never fail collection over it, but make it visible.
            print(f"::warning::Realtime keep-alive did not succeed: {result}")
        return 0
    if args.command in ("run-worker", "websub-subscribe"):
        import asyncio
        import logging

        logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
        from .services import inbound

        if args.command == "websub-subscribe":
            print("Callback:", inbound.websub_subscribe(args.source, args.hub, args.functions_base))
            print("Waiting for the hub to confirm; the subscription is active once it does.")
            return 0
        try:
            asyncio.run(inbound.run_worker())
        except KeyboardInterrupt:
            pass
        return 0
    if args.command in ("supabase-setup", "collect-once"):
        import logging

        from .services import supabase_setup

        logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
        try:
            if args.command == "supabase-setup":
                supabase_setup.apply_schema()
                print("Supabase schema is up to date.")
                return 0
            return supabase_setup.collect_once(apply=not args.skip_schema)
        except supabase_setup.SetupError as exc:
            print(exc, file=sys.stderr)
            return 2
        except Exception as exc:  # connection problems: one clear line, not a traceback
            hint = _connection_hint(str(exc))
            if hint is None:
                raise
            print(hint, file=sys.stderr)
            return 3
    if args.command == "create-owner":
        return create_owner(args.email)
    if args.command == "list-owners":
        return list_owners()
    if args.command == "import-legacy":
        return import_legacy(args.path)
    return reset_password(args.email)


if __name__ == "__main__":
    sys.exit(main())
