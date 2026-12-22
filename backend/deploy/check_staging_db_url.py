"""Check the staging database address against the deployment guard's rules,
then (if it passes) save it as the GitHub secret STAGING_DATABASE_URL.

    python backend/deploy/check_staging_db_url.py

The address is typed here (hidden) and is never printed. Only the parts that
are not secret (server name, port, user name, path) are ever shown, and only
when they are wrong. Needs the GitHub CLI (`gh`) signed in.
"""
from __future__ import annotations

import getpass
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent))
from ai_staging import CA_FILE, POOL, REF, classify_db_error  # noqa: E402

REPO = "seenu08102006-hue/Student-information-app"


def normalize(raw: str) -> str:
    """Fix only what cannot change the meaning: whitespace, scheme, sslmode."""
    text = "".join(raw.split())
    if text.startswith("postgres://"):
        text = "postgresql://" + text[len("postgres://"):]
    if text.startswith("postgresql://") and "?" not in text:
        text += "?sslmode=require"
    return text


def problems(url: str) -> list[str]:
    """What is wrong, in plain words. Empty means the guard will accept it."""
    out: list[str] = []
    try:
        parts = urlsplit(url)
        query = parse_qs(parts.query, strict_parsing=True) if parts.query else {}
        host, port, user = parts.hostname, parts.port, parts.username
    except ValueError:
        return [
            "The address could not be read. A symbol in the password probably "
            "needs encoding (@ = %40, # = %23, / = %2F, : = %3A, ? = %3F, % = %25)."
        ]
    if parts.scheme != "postgresql":
        out.append("It must start with postgresql://")
    if host != POOL:
        out.append(f"The server name is '{host}', but it must be '{POOL}'.")
    if port != 5432:
        out.append(f"The port is {port}, but it must be 5432 (Session pooler, not 6543).")
    if user != f"postgres.{REF}":
        out.append(f"The user is '{user}', but it must be 'postgres.{REF}'.")
    if not parts.password:
        out.append("There is no password in the address.")
    if parts.path != "/postgres":
        out.append(
            f"The path is '{parts.path}', but it must be '/postgres'. "
            "A '/' inside the password must be written %2F."
        )
    if parts.fragment:
        out.append("A '#' in the password must be written %23.")
    if set(query) != {"sslmode"} or query.get("sslmode") not in (["require"], ["verify-full"]):
        out.append("The end must be exactly ?sslmode=require")
    return out


def test_connection(url: str) -> list[str]:
    """Try the database the way the deployment will. Returns plain findings."""
    try:
        import psycopg
    except ImportError:
        return [
            "The connection test needs psycopg. Run this checker with "
            "backend\\.pgvenv\\Scripts\\python.exe instead of python."
        ]
    findings = []
    for mode, extra in (("require", {}), ("verify-full", {"sslrootcert": str(CA_FILE)})):
        try:
            with psycopg.connect(url, sslmode=mode, connect_timeout=12, **extra) as conn:
                conn.execute("select 1")
            findings.append(f"sslmode={mode}: connected.")
        except Exception as error:  # noqa: BLE001 - classified, never echoed
            findings.append(f"sslmode={mode}: failed, {classify_db_error(error)}.")
    return findings


def save_secret(url: str) -> bool:
    handle, name = tempfile.mkstemp(suffix=".env")
    os.close(handle)
    path = Path(name)
    try:
        path.write_text(f"STAGING_DATABASE_URL={url}\n", encoding="ascii")
        result = subprocess.run(
            ["gh", "secret", "set", "--env-file", str(path), "--repo", REPO],
            capture_output=True, text=True,
        )
        return result.returncode == 0
    finally:
        path.unlink(missing_ok=True)


def main() -> int:
    raw = getpass.getpass("Staging database address (hidden), then Enter: ")
    url = normalize(raw)
    found = problems(url)
    if found:
        print("NOT accepted by the guard. Fix these, then run this again:")
        for line in found:
            print(" -", line)
        return 1
    print("OK: this address passes the guard's checks.")
    if input("Also test the database connection now? (y/n): ").strip().lower() == "y":
        for line in test_connection(url):
            print(" -", line)
    if input("Save it as the GitHub secret STAGING_DATABASE_URL now? (y/n): ").strip().lower() != "y":
        return 0
    if save_secret(url):
        print("Saved. Nothing was printed or kept on disk.")
        return 0
    print("GitHub refused it. Check that `gh auth status` shows you signed in.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
