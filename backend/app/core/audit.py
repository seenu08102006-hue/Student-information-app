"""Audit log: a permanent record of sensitive actions.

Written for: every admin action, account deletion, failed and successful
owner logins, failed student logins (throttling evidence), and every payment
state change. Never contains passwords or tokens.
"""
from __future__ import annotations

import logging

from fastapi import Request
from sqlalchemy.orm import Session

from .models import AuditLog

log = logging.getLogger("studentpulse.audit")


def client_ip(request: Request | None) -> str:
    if request is None or request.client is None:
        return ""
    return request.client.host


def audit(
    db: Session,
    action: str,
    *,
    actor_id: int | None = None,
    target: str = "",
    detail: dict | None = None,
    request: Request | None = None,
    commit: bool = True,
) -> None:
    db.add(
        AuditLog(
            actor_id=actor_id,
            action=action,
            target=target[:200],
            detail=detail or {},
            ip=client_ip(request),
        )
    )
    if commit:
        db.commit()
    log.info("audit %s actor=%s target=%s", action, actor_id, target)
