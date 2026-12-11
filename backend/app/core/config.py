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

DB_PATH = Path(os.environ.get("STUDENTPULSE_DB", DATA_DIR / "studentpulse.sqlite3"))

# PostgreSQL in production, e.g. postgresql+psycopg://user:pass@db:5432/studentpulse
def normalize_database_url(url: str) -> str:
    """Hosting services hand out ``postgres://`` or ``postgresql://`` links.

    SQLAlchemy would read those as the older psycopg2 driver, which is not
    installed, so point them at the psycopg 3 driver we ship.
    """
    for prefix in ("postgres://", "postgresql://"):
        if url.startswith(prefix):
            return "postgresql+psycopg://" + url[len(prefix):]
    return url


DATABASE_URL = normalize_database_url(
    os.environ.get("DATABASE_URL") or f"sqlite:///{DB_PATH.as_posix()}"
)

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

# Browser origins allowed to call the API. The Android app is not a browser and
# the admin portal is served from the API's own origin, so none are needed by
# default. Add one only for a separate web front end.
CORS_ORIGINS = [o for o in os.environ.get("STUDENTPULSE_CORS", "").split(",") if o]

# Plans and limits --------------------------------------------------------------
# Free accounts follow this many study domains; premium has no limit.
FREE_DOMAIN_LIMIT = int(os.environ.get("STUDENTPULSE_FREE_DOMAIN_LIMIT", 3))
# Premium: remind about saved items this many hours before their deadline.
DEADLINE_REMINDER_HOURS = int(os.environ.get("STUDENTPULSE_REMINDER_HOURS", 48))
# Keep premium this long after a failed renewal while the provider retries.
PAYMENT_GRACE_DAYS = int(os.environ.get("STUDENTPULSE_GRACE_DAYS", 3))

# Payments (Razorpay). Empty means payments are switched off: the purchase
# endpoints answer "not configured" instead of pretending to work.
RAZORPAY_KEY_ID = os.environ.get("RAZORPAY_KEY_ID", "")
RAZORPAY_KEY_SECRET = os.environ.get("RAZORPAY_KEY_SECRET", "")
RAZORPAY_WEBHOOK_SECRET = os.environ.get("RAZORPAY_WEBHOOK_SECRET", "")
PAYMENTS_ENABLED = bool(RAZORPAY_KEY_ID and RAZORPAY_KEY_SECRET and RAZORPAY_WEBHOOK_SECRET)

# Email (SMTP) and sign-up verification ----------------------------------------
# Empty host means email is switched off. Any SMTP provider works; Brevo and
# Gmail (with an app password) both have free tiers.
SMTP_HOST = os.environ.get("SMTP_HOST", "")
SMTP_PORT = int(os.environ.get("SMTP_PORT", 587))
SMTP_USER = os.environ.get("SMTP_USER", "")
SMTP_PASSWORD = os.environ.get("SMTP_PASSWORD", "")
SMTP_FROM = os.environ.get("SMTP_FROM", "") or SMTP_USER
EMAIL_ENABLED = bool(SMTP_HOST and SMTP_FROM)
# "auto": new accounts must verify their email when email is configured.
# "1": always required (sign-up is refused while email is not configured).
# "0": never required.
_REQUIRE_OTP = os.environ.get("STUDENTPULSE_REQUIRE_OTP", "auto").strip().lower()
REQUIRE_EMAIL_OTP = EMAIL_ENABLED if _REQUIRE_OTP == "auto" else _REQUIRE_OTP == "1"
OTP_TTL_SECONDS = int(os.environ.get("STUDENTPULSE_OTP_TTL", 10 * 60))
OTP_MAX_TRIES = int(os.environ.get("STUDENTPULSE_OTP_TRIES", 5))
OTP_RESEND_SECONDS = int(os.environ.get("STUDENTPULSE_OTP_RESEND", 60))
