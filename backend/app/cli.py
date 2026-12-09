"""Server-side commands. Run from the backend folder:

    python -m app.cli create-owner you@example.com
    python -m app.cli list-owners
    python -m app.cli reset-password you@example.com

The owner role is granted only here, on the server, never over the network, so
a stolen student login can never become an admin login. Passwords are typed
at a hidden prompt, never passed on the command line (where shell history
and process lists would record them).
"""
from __future__ import annotations

import argparse
import getpass
import sys

from sqlalchemy import select

from .core.audit import audit
from .core.db import migrate, session_scope
from .core.models import User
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


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m app.cli")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("create-owner", help="create or promote an owner").add_argument("email")
    sub.add_parser("list-owners", help="show owner accounts")
    sub.add_parser("reset-password", help="set a new password for any account").add_argument("email")
    args = parser.parse_args(argv)
    if args.command == "create-owner":
        return create_owner(args.email)
    if args.command == "list-owners":
        return list_owners()
    return reset_password(args.email)


if __name__ == "__main__":
    sys.exit(main())
