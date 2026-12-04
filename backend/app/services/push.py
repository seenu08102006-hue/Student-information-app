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

from ..processing.classifier import is_match, relevance_score
from ..core.db import get_connection, row_to_dict, rows_to_dicts, transaction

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


def plan_notifications(new_event_ids: list[int]) -> list[PlannedPush]:
    """One message per student who has a device and at least one match."""
    if not new_event_ids:
        return []
    conn = get_connection()
    placeholders = ",".join("?" for _ in new_event_ids)
    events = rows_to_dicts(
        conn.execute(
            f"SELECT * FROM events WHERE active = 1 AND id IN ({placeholders})",
            new_event_ids,
        ).fetchall()
    )
    if not events:
        return []

    users = conn.execute(
        """SELECT u.id, u.domains, u.categories, GROUP_CONCAT(d.token, '\n') AS tokens
           FROM users u JOIN devices d ON d.user_id = u.id
           GROUP BY u.id"""
    ).fetchall()

    plans: list[PlannedPush] = []
    for raw in users:
        user = row_to_dict(raw)
        user_domains = user.get("domains") or []
        user_categories = user.get("categories") or []
        matches = []
        for event in events:
            domains = event.get("domains") or []
            if is_match(domains, event["category"], user_domains, user_categories):
                score = relevance_score(
                    domains, event["category"], user_domains, user_categories,
                    event.get("published_at") or event.get("first_seen_at"),
                )
                matches.append((score, event))
        if not matches:
            continue
        matches.sort(key=lambda pair: pair[0], reverse=True)
        top = matches[0][1]
        tokens = [t for t in (user["tokens"] or "").split("\n") if t]

        if len(matches) == 1:
            kind = _SINGULAR.get(top["category"], "update")
            title = f"New {kind}"
            if top.get("organizer"):
                title += f" · {top['organizer'][:40]}"
            plans.append(PlannedPush(
                user_id=user["id"], tokens=tokens, title=title,
                body=top["title"][:180],
                data={"event_id": str(top["id"])}, match_count=1,
            ))
        else:
            names = "; ".join(e["title"][:70] for _, e in matches[:2])
            more = len(matches) - 2
            body = names + (f" and {more} more" if more > 0 else "")
            plans.append(PlannedPush(
                user_id=user["id"], tokens=tokens,
                title=f"{len(matches)} new opportunities for you",
                body=body[:200],
                data={"open": "feed"}, match_count=len(matches),
            ))
    return plans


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
        with transaction() as conn:
            conn.executemany("DELETE FROM devices WHERE token = ?", [(t,) for t in dead])
    if stats["users"]:
        log.info("push: %s", stats)
    return stats
