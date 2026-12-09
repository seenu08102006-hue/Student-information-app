"""Database engine and sessions (SQLAlchemy 2).

DATABASE_URL picks the database:
  sqlite:///data/studentpulse.db                         (default, local)
  postgresql+psycopg://user:pass@host:5432/studentpulse  (production)

The schema is created and upgraded by Alembic (see migrate()), never by
create_all() in production, so every change is versioned.
"""
from __future__ import annotations

import logging
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path

from sqlalchemy import create_engine, event
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session, sessionmaker

from .config import BASE_DIR, DATABASE_URL

log = logging.getLogger("studentpulse.db")


def _make_engine(url: str) -> Engine:
    if url.startswith("sqlite"):
        engine = create_engine(
            url,
            connect_args={"check_same_thread": False, "timeout": 30},
            pool_pre_ping=True,
        )

        @event.listens_for(engine, "connect")
        def _sqlite_pragmas(dbapi_conn, _record):  # pragma: no cover - trivial
            cursor = dbapi_conn.cursor()
            cursor.execute("PRAGMA foreign_keys=ON")
            cursor.execute("PRAGMA journal_mode=WAL")
            cursor.execute("PRAGMA busy_timeout=30000")
            cursor.close()

        return engine

    return create_engine(
        url,
        pool_size=10,
        max_overflow=10,
        pool_pre_ping=True,  # survive a database restart without errors
        pool_recycle=1800,
    )


engine = _make_engine(DATABASE_URL)
SessionLocal = sessionmaker(bind=engine, expire_on_commit=False, autoflush=False)


def get_db() -> Iterator[Session]:
    """FastAPI dependency: one session per request, always closed."""
    session = SessionLocal()
    try:
        yield session
    finally:
        session.close()


@contextmanager
def session_scope() -> Iterator[Session]:
    """For background work: commit on success, roll back on any error."""
    session = SessionLocal()
    try:
        yield session
        session.commit()
    except Exception:
        session.rollback()
        raise
    finally:
        session.close()


def now_utc() -> datetime:
    return datetime.now(timezone.utc)


def migrate() -> None:
    """Bring the schema up to date. Safe to run on every start."""
    from alembic import command
    from alembic.config import Config

    cfg = Config(str(Path(BASE_DIR) / "alembic.ini"))
    cfg.set_main_option("script_location", str(Path(BASE_DIR) / "migrations"))
    cfg.set_main_option("sqlalchemy.url", DATABASE_URL.replace("%", "%%"))
    command.upgrade(cfg, "head")
    log.info("database schema up to date")
