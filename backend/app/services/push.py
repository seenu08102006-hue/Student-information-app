"""Instant push through Firebase Cloud Messaging (HTTP v1 API).

Dormant until STUDENTPULSE_FCM_CREDENTIALS points at a Firebase service
account JSON file. Without it every function here is a cheap no-op, and the
app falls back to its own background check, so nothing breaks.

Deciding who gets what (plan_notifications) is kept separate from sending
(PushSender) so the decision can be tested without a Firebase project.
"""
from __future__ import annotations

import json
import logging
import os
import threading
from dataclasses import dataclass, field
from pathlib import Path

import httpx

from datetime import datetime, timedelta

from sqlalchemy import delete, select
from sqlalchemy.orm import Session, selectinload

from ..core.config import DEADLINE_REMINDER_HOURS
from ..core.db import now_utc, session_scope
from ..core.models import Bookmark, Device, Event, User
from ..processing.classifier import is_match, relevance_score

log = logging.getLogger("studentpulse.push")

FCM_CREDENTIALS = os.environ.get("STUDENTPULSE_FCM_CREDENTIALS", "")
_SCOPE = "https://www.googleapis.com/auth/firebase.messaging"

# Singular labels for one-item notifications: "New hackathon".
_SINGULAR = {
    "hackathon": "hackathon",
    "quiz": "quiz",
    "contest": "coding contest",
    "internship": "internship",
    "scholarship": "scholarship",
    "research": "research paper",
    "workshop": "workshop",
    "conference": "conference",
    "news": "update",
}


@dataclass
class PlannedPush:
    user_id: int
    tokens: list[str]
    title: str
    body: str
    data: dict[str, str] = field(default_factory=dict)
    match_count: int = 0


def _event_message(event: Event) -> tuple[str, str, dict[str, str]]:
    kind = _SINGULAR.get(event.category, "update")
    title = f"New {kind}"
    if event.organizer:
        title += f" · {event.organizer[:40]}"
    return title, event.title[:180], {"event_id": str(event.id)}


def plan_notifications(new_event_ids: list[int], db: Session | None = None) -> list[PlannedPush]:
    """One message per student who has a device and at least one match."""
    if not new_event_ids:
        return []

    def _plan(session: Session) -> list[PlannedPush]:
        events = session.scalars(
            select(Event).where(Event.active.is_(True), Event.id.in_(new_event_ids))
        ).all()
        if not events:
            return []
        users = session.scalars(
            select(User)
            .where(User.is_active.is_(True), User.devices.any())
            .options(selectinload(User.devices))
        ).all()

        plans: list[PlannedPush] = []
        for user in users:
            matches = []
            for event in events:
                if is_match(event.domains, event.category, user.domains or [], user.categories or []):
                    score = relevance_score(
                        event.domains, event.category, user.domains or [],
                        user.categories or [], event.sort_time.isoformat(),
                    )
                    matches.append((score, event))
            if not matches:
                continue
            matches.sort(key=lambda pair: pair[0], reverse=True)
            tokens = [d.token for d in user.devices]
            if len(matches) == 1:
                title, body, data = _event_message(matches[0][1])
                plans.append(PlannedPush(user.id, tokens, title, body, data, 1))
            else:
                names = "; ".join(e.title[:70] for _, e in matches[:2])
                more = len(matches) - 2
                body = names + (f" and {more} more" if more > 0 else "")
                plans.append(PlannedPush(
                    user.id, tokens, f"{len(matches)} new opportunities for you",
                    body[:200], {"open": "feed"}, len(matches),
                ))
        return plans

    if db is not None:
        return _plan(db)
    with session_scope() as session:
        return _plan(session)


# --- deadline reminders (premium) ----------------------------------------------

def due_reminders(db: Session, user: User, now: datetime | None = None) -> list[Bookmark]:
    """Saved items whose deadline falls within the reminder window and which
    have not been reminded about yet. Premium accounts only."""
    now = now or now_utc()
    if not user.is_premium(now):
        return []
    return list(
        db.scalars(
            select(Bookmark)
            .join(Event, Event.id == Bookmark.event_id)
            .where(
                Bookmark.user_id == user.id,
                Bookmark.reminded_at.is_(None),
                Event.active.is_(True),
                Event.deadline.is_not(None),
                Event.deadline > now,
                Event.deadline <= now + timedelta(hours=DEADLINE_REMINDER_HOURS),
            )
            .order_by(Event.deadline)
        ).all()
    )


def reminder_message(bookmarks: list[Bookmark], now: datetime | None = None) -> tuple[str, str, dict[str, str]]:
    now = now or now_utc()
    first = bookmarks[0].event
    hours = max(1, int((first.deadline - now).total_seconds() // 3600))
    when = f"{hours} hours" if hours < 48 else f"{hours // 24} days"
    if len(bookmarks) == 1:
        return (f"Deadline in {when}", first.title[:180], {"event_id": str(first.id)})
    return (
        f"{len(bookmarks)} saved deadlines are close",
        f"{first.title[:90]} closes in {when}",
        {"open": "saved"},
    )


def send_deadline_reminders() -> int:
    """Push reminders to premium students with phones. Returns how many
    students were reminded. Without Firebase, phones collect the same
    reminders through /api/notifications/new instead."""
    if not sender.enabled:
        return 0
    reminded = 0
    now = now_utc()
    with session_scope() as db:
        users = db.scalars(
            select(User)
            .where(User.is_active.is_(True), User.premium_until > now, User.devices.any())
            .options(selectinload(User.devices))
        ).all()
        for user in users:
            due = due_reminders(db, user, now)
            if not due:
                continue
            title, body, data = reminder_message(due, now)
            delivered = False
            for device in user.devices:
                if sender.send(device.token, title, body, data) == "sent":
                    delivered = True
            if delivered:
                for bookmark in due:
                    bookmark.reminded_at = now
                reminded += 1
    return reminded


class PushSender:
    """Sends through FCM. Loads google-auth lazily so it stays optional."""

    def __init__(self, credentials_path: str = FCM_CREDENTIALS) -> None:
        self._path = credentials_path
        self._credentials = None
        self._project_id: str | None = None
        self._lock = threading.Lock()
        self._error: str | None = None
        self._load()

    def _load(self) -> None:
        if not self._path:
            return
        path = Path(self._path)
        if not path.is_file():
            self._error = f"credentials file not found: {path}"
            log.warning("push disabled: %s", self._error)
            return
        try:
            from google.oauth2 import service_account  # type: ignore[import-not-found]

            info = json.loads(path.read_text(encoding="utf-8"))
            self._project_id = info["project_id"]
            self._credentials = service_account.Credentials.from_service_account_info(
                info, scopes=[_SCOPE]
            )
            log.info("push enabled for Firebase project %s", self._project_id)
        except ImportError:
            self._error = "google-auth is not installed (pip install google-auth)"
            log.warning("push disabled: %s", self._error)
        except (KeyError, ValueError, json.JSONDecodeError) as exc:
            self._error = f"credentials file is not a service account key: {exc}"
            log.warning("push disabled: %s", self._error)

    @property
    def enabled(self) -> bool:
        return self._credentials is not None

    def status(self) -> dict:
        return {
            "enabled": self.enabled,
            "project_id": self._project_id,
            "problem": self._error,
        }

    def _token(self) -> str:
        from google.auth.transport.requests import Request  # type: ignore[import-not-found]

        with self._lock:
            if not self._credentials.valid:
                self._credentials.refresh(Request())
            return self._credentials.token

    def send(self, device_token: str, title: str, body: str, data: dict[str, str]) -> str:
        """Returns "sent", "gone" (token no longer valid) or "failed"."""
        url = f"https://fcm.googleapis.com/v1/projects/{self._project_id}/messages:send"
        message = {
            "message": {
                "token": device_token,
                "notification": {"title": title, "body": body},
                "data": data,
                "android": {
                    "priority": "high",
                    "notification": {"channel_id": "opportunities"},
                },
            }
        }
        try:
            response = httpx.post(
                url,
                json=message,
                headers={"Authorization": f"Bearer {self._token()}"},
                timeout=15,
            )
        except Exception as exc:  # noqa: BLE001 - network trouble must not stop the collector
            log.warning("push send failed: %s", exc)
            return "failed"
        if response.status_code == 200:
            return "sent"
        # FCM reports an uninstalled app / revoked token as 404 UNREGISTERED,
        # and a malformed token as 400 INVALID_ARGUMENT.
        if response.status_code in (404, 400) and (
            "UNREGISTERED" in response.text or "registration token" in response.text
        ):
            return "gone"
        log.warning("push rejected %s: %s", response.status_code, response.text[:200])
        return "failed"


sender = PushSender()


def notify_new_events(new_event_ids: list[int]) -> dict[str, int]:
    """Plan and send. Runs in a worker thread; never raises."""
    stats = {"users": 0, "sent": 0, "gone": 0, "failed": 0}
    if not sender.enabled or not new_event_ids:
        return stats
    try:
        plans = plan_notifications(new_event_ids)
    except Exception:  # noqa: BLE001
        log.exception("could not plan notifications")
        return stats

    dead: list[str] = []
    for plan in plans:
        stats["users"] += 1
        for token in plan.tokens:
            outcome = sender.send(token, plan.title, plan.body, plan.data)
            stats[outcome] += 1
            if outcome == "gone":
                dead.append(token)

    if dead:
        # Uninstalled apps: stop paying to message them.
        with session_scope() as db:
            db.execute(delete(Device).where(Device.token.in_(dead)))
    if stats["users"]:
        log.info("push: %s", stats)
    return stats
