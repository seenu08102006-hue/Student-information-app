"""Run the backend tests on a throwaway, real PostgreSQL. No install of a
database server is needed:

    py -3.12 -m venv .pgvenv
    .pgvenv\Scripts\python -m pip install pgserver -r requirements-dev.txt
    .pgvenv\Scripts\python tests\run_on_postgres.py            # all tests
    .pgvenv\Scripts\python tests\run_on_postgres.py tests/test_otp.py -q

It starts PostgreSQL in a temporary folder, points TEST_DATABASE_URL and
SUPABASE_TEST_PG_URL at it (so the Supabase schema tests run too), runs pytest,
and removes everything afterwards. Run it from the backend folder.
"""
from __future__ import annotations

import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

import pgserver


def main() -> int:
    args = sys.argv[1:] or ["tests", "-q", "-p", "no:cacheprovider"]
    data = pathlib.Path(tempfile.mkdtemp(prefix="studentpulse-pg-"))
    server = pgserver.get_server(data, cleanup_mode="stop")
    try:
        uri = server.get_uri()
        print("PostgreSQL ready:", uri.split("@")[-1])
        env = dict(os.environ, TEST_DATABASE_URL=uri, SUPABASE_TEST_PG_URL=uri, PYTHONUTF8="1")
        return subprocess.call([sys.executable, "-m", "pytest", *args], env=env)
    finally:
        server.cleanup()
        shutil.rmtree(data, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
