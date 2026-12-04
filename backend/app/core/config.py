"""Runtime configuration for StudentPulse.

Every value can be overridden with an environment variable so the same code
runs on a laptop, an Oracle Cloud Always Free box, or any other host.
"""
from __future__ import annotations

import os
import secrets
from pathlib import Path

# backend/ (this file is backend/app/core/config.py)
BASE_DIR = Path(__file__).resolve().parent.parent.parent
DATA_DIR = Path(os.environ.get("STUDENTPULSE_DATA_DIR", BASE_DIR / "data"))
DATA_DIR.mkdir(parents=True, exist_ok=True)

DB_PATH = Path(os.environ.get("STUDENTPULSE_DB", DATA_DIR / "studentpulse.db"))

# A stable secret is required so tokens survive a restart. In production set
# STUDENTPULSE_SECRET. If it is missing we persist a generated one next to the
# database rather than invalidating everyone's session on every boot.
_SECRET_FILE = DATA_DIR / "secret.key"


def _load_secret() -> str:
    env = os.environ.get("STUDENTPULSE_SECRET")
    if env:
        return env
    if _SECRET_FILE.exists():
        return _SECRET_FILE.read_text(encoding="utf-8").strip()
    generated = secrets.token_urlsafe(48)
    _SECRET_FILE.write_text(generated, encoding="utf-8")
    try:  # best effort on POSIX; Windows ignores the mode
        _SECRET_FILE.chmod(0o600)
    except OSError:
        pass
    return generated


SECRET_KEY = _load_secret()
TOKEN_TTL_SECONDS = int(os.environ.get("STUDENTPULSE_TOKEN_TTL", 60 * 60 * 24 * 30))

# Collector behaviour -------------------------------------------------------
# A polite, generic client name. It deliberately carries no personal details.
USER_AGENT = os.environ.get(
    "STUDENTPULSE_USER_AGENT",
    "StudentPulse/1.0 (+student opportunity aggregator; contact via app settings)",
)
HTTP_TIMEOUT = float(os.environ.get("STUDENTPULSE_HTTP_TIMEOUT", 20.0))
# Seconds between two requests to the same host. Keeps us inside sane limits.
PER_HOST_DELAY = float(os.environ.get("STUDENTPULSE_HOST_DELAY", 2.0))
# How often the scheduler wakes up to decide what is due.
SCHEDULER_TICK_SECONDS = int(os.environ.get("STUDENTPULSE_TICK", 60))
# Set to "0" to start the API without the background collector.
COLLECTOR_ENABLED = os.environ.get("STUDENTPULSE_COLLECTOR", "1") != "0"
# Events older than this are pruned from the feed query (kept in the DB).
FEED_MAX_AGE_DAYS = int(os.environ.get("STUDENTPULSE_FEED_MAX_AGE_DAYS", 120))

CORS_ORIGINS = [o for o in os.environ.get("STUDENTPULSE_CORS", "*").split(",") if o]
