"""Owner-only administration API.

Every route requires a signed-in user whose role is "owner". The role cannot
be granted over the API (see app/cli.py). Every change is written to the
audit log. Passwords are stored only as salted hashes, so there is nothing
to show: the only password action available is disabling an account or
signing it out everywhere.
"""
from __future__ import annotations

from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from ..collectors import REGISTRY
from ..core import config
from ..core.audit import audit
from ..core.db import get_db, now_utc
from ..core.models import (
    AuditLog, Bookmark, CollectorRun, Device, Event, Payment, Plan, Subscription, User,
)
from ..services import billing
from ..services.pipeline import pipeline
from ..services.push import sender as push_sender
from ..services.scheduler import scheduler
from .deps import iso, owner_user

router = APIRouter(prefix="/api/admin", tags=["admin"], dependencies=[Depends(owner_user)])


# --- dashboard ---------------------------------------------------------------------

@router.get("/dashboard")
def dashboard(db: Session = Depends(get_db)) -> dict:
    now = now_utc()
    count = lambda stmt: db.scalar(stmt) or 0  # noqa: E731
    premium = count(select(func.count()).select_from(User).where(User.premium_until > now))
    students = count(select(func.count()).select_from(User).where(User.role == "student"))
    month_ago = now - timedelta(days=30)
    revenue = count(
        select(func.coalesce(func.sum(Payment.amount_paise), 0)).where(
            Payment.status == "captured", Payment.created_at >= month_ago
        )
    )
    return {
        "students": students,
        "premium_students": premium,
        "free_students": max(0, students - premium),
        "conversion_percent": round(100 * premium / students, 1) if students else 0.0,
        "new_students_7d": count(select(func.count()).select_from(User).where(
            User.created_at >= now - timedelta(days=7))),
        "events_total": count(select(func.count()).select_from(Event)),
        "events_24h": count(select(func.count()).select_from(Event).where(
            Event.first_seen_at >= now - timedelta(hours=24))),
        "events_hidden": count(select(func.count()).select_from(Event).where(Event.active.is_(False))),
        "events_unverified": count(select(func.count()).select_from(Event).where(
            Event.verified.is_(False), Event.active.is_(True))),
        "devices": count(select(func.count()).select_from(Device)),
        "revenue_30d_rupees": revenue / 100,
        "revenue_note": "Captured payments in the last 30 days, before provider fees and tax.",
        "collector": scheduler.status(),
        "queue": {"pending": pipeline.pending, "processed": pipeline.processed},
        "push": push_sender.status(),
        "payments_enabled": config.PAYMENTS_ENABLED,
    }


@router.get("/sources")
def source_health(db: Session = Depends(get_db)) -> dict:
    """Last run and recent error rate for every source."""
    out = []
    for collector in REGISTRY:
        runs = db.scalars(
            select(CollectorRun).where(CollectorRun.source == collector.name)
            .order_by(CollectorRun.started_at.desc()).limit(10)
        ).all()
        last = runs[0] if runs else None
        out.append({
            "name": collector.name,
            "label": collector.label,
            "interval_seconds": collector.interval_seconds,
            "last_run": iso(last.started_at) if last else None,
            "last_error": last.error if last and last.error else None,
            "recent_failures": sum(1 for r in runs if r.error),
            "recent_runs": len(runs),
            "events_total": db.scalar(
                select(func.count()).select_from(Event).where(Event.source == collector.name)) or 0,
        })
    return {"sources": out}


@router.post("/collect")
async def collect_now(request: Request, source: str | None = Query(default=None),
                      owner: User = Depends(owner_user), db: Session = Depends(get_db)) -> dict:
    if source and not any(c.name == source for c in REGISTRY):
        raise HTTPException(status_code=404, detail=f"No source named {source!r}.")
    results = await scheduler.run_once(only=source)
    audit(db, "admin.collect_now", actor_id=owner.id, target=source or "all", request=request)
    return {"ran": len(results), "results": {k: {"found": v[0], "inserted": v[1]} for k, v in results.items()}}


# --- users ----------------------------------------------------------------------------

def _user_row(user: User, bookmarks: int = 0, devices: int = 0) -> dict:
    return {
        "id": user.id, "email": user.email, "name": user.name, "role": user.role,
        "is_active": user.is_active, "is_premium": user.is_premium(),
        "premium_until": iso(user.premium_until), "domains": user.domains,
        "created_at": iso(user.created_at), "last_seen_at": iso(user.last_seen_at),
        "bookmarks": bookmarks, "devices": devices,
    }


@router.get("/users")
def list_users(q: str | None = None, page: int = Query(1, ge=1), page_size: int = Query(25, ge=1, le=100),
               db: Session = Depends(get_db)) -> dict:
    query = select(User)
    if q:
        like = f"%{q.strip().lower()}%"
        query = query.where(func.lower(User.email).like(like) | func.lower(User.name).like(like))
    total = db.scalar(select(func.count()).select_from(query.subquery())) or 0
    rows = db.scalars(query.order_by(User.created_at.desc()).limit(page_size).offset((page - 1) * page_size)).all()
    ids = [u.id for u in rows]
    marks = dict(db.execute(select(Bookmark.user_id, func.count()).where(Bookmark.user_id.in_(ids)).group_by(Bookmark.user_id)).all()) if ids else {}
    devs = dict(db.execute(select(Device.user_id, func.count()).where(Device.user_id.in_(ids)).group_by(Device.user_id)).all()) if ids else {}
    return {"total": total, "page": page, "users": [_user_row(u, marks.get(u.id, 0), devs.get(u.id, 0)) for u in rows]}


class UserAction(BaseModel):
    action: str  # disable | enable | logout | grant_premium | revoke_premium
    days: int = 30


@router.post("/users/{user_id}")
def user_action(user_id: int, payload: UserAction, request: Request,
                owner: User = Depends(owner_user), db: Session = Depends(get_db)) -> dict:
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(status_code=404, detail="No such user.")
    if user.id == owner.id and payload.action in {"disable", "revoke_premium"}:
        raise HTTPException(status_code=400, detail="You cannot do that to your own account.")
    if user.role == "owner" and payload.action == "disable":
        raise HTTPException(status_code=400, detail="Owner accounts cannot be disabled here.")

    now = now_utc()
    if payload.action == "disable":
        user.is_active = False
        user.token_version += 1  # signs them out everywhere, immediately
    elif payload.action == "enable":
        user.is_active = True
    elif payload.action == "logout":
        user.token_version += 1
    elif payload.action == "grant_premium":
        if not 1 <= payload.days <= 3650:
            raise HTTPException(status_code=422, detail="Days must be between 1 and 3650.")
        start = user.premium_until if user.premium_until and user.premium_until > now else now
        user.premium_until = start + timedelta(days=payload.days)
    elif payload.action == "revoke_premium":
        user.premium_until = None
    else:
        raise HTTPException(status_code=422, detail="Unknown action.")

    audit(db, f"admin.user.{payload.action}", actor_id=owner.id,
          target=f"user:{user.id}", detail={"days": payload.days} if "premium" in payload.action else {},
          request=request, commit=False)
    db.commit()
    return _user_row(user)


@router.delete("/users/{user_id}")
def delete_user(user_id: int, request: Request, owner: User = Depends(owner_user),
                db: Session = Depends(get_db)) -> dict:
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(status_code=404, detail="No such user.")
    if user.id == owner.id or user.role == "owner":
        raise HTTPException(status_code=400, detail="Owner accounts cannot be deleted here.")
    billing.cancel_all_for_deletion(db, user)
    audit(db, "admin.user.deleted", actor_id=owner.id, target=f"user:{user.id}",
          request=request, commit=False)
    db.delete(user)
    db.commit()
    return {"ok": True}


# --- events ---------------------------------------------------------------------------

@router.get("/events")
def list_events(q: str | None = None, only: str | None = Query(None, pattern="^(hidden|unverified)$"),
                page: int = Query(1, ge=1), page_size: int = Query(25, ge=1, le=100),
                db: Session = Depends(get_db)) -> dict:
    query = select(Event)
    if q:
        query = query.where(Event.title.ilike(f"%{q.strip()}%"))
    if only == "hidden":
        query = query.where(Event.active.is_(False))
    elif only == "unverified":
        query = query.where(Event.verified.is_(False))
    total = db.scalar(select(func.count()).select_from(query.subquery())) or 0
    rows = db.scalars(query.order_by(Event.first_seen_at.desc()).limit(page_size).offset((page - 1) * page_size)).all()
    return {"total": total, "events": [{
        "id": e.id, "title": e.title, "source": e.source, "category": e.category,
        "url": e.url, "active": e.active, "verified": e.verified,
        "verification_note": e.verification_note, "first_seen_at": iso(e.first_seen_at),
    } for e in rows]}


class EventAction(BaseModel):
    active: bool


@router.post("/events/{event_id}")
def set_event_visibility(event_id: int, payload: EventAction, request: Request,
                         owner: User = Depends(owner_user), db: Session = Depends(get_db)) -> dict:
    """Hide (or restore) an item. Hidden items vanish from every student's
    feed and notifications but stay in the database."""
    event = db.get(Event, event_id)
    if event is None:
        raise HTTPException(status_code=404, detail="No such event.")
    event.active = payload.active
    audit(db, "admin.event.restored" if payload.active else "admin.event.hidden",
          actor_id=owner.id, target=f"event:{event.id}", detail={"title": event.title[:120]},
          request=request, commit=False)
    db.commit()
    return {"id": event.id, "active": event.active}


# --- plans, payments, audit ------------------------------------------------------------

class PlanUpdate(BaseModel):
    price_rupees: float | None = None
    provider_plan_id: str | None = None
    active: bool | None = None


@router.get("/plans")
def list_plans(db: Session = Depends(get_db)) -> dict:
    rows = db.scalars(select(Plan).order_by(Plan.price_paise)).all()
    return {"plans": [{"code": p.code, "name": p.name, "price_rupees": p.price_paise / 100,
                       "period_months": p.period_months, "provider_plan_id": p.provider_plan_id,
                       "active": p.active} for p in rows]}


@router.post("/plans/{code}")
def update_plan(code: str, payload: PlanUpdate, request: Request,
                owner: User = Depends(owner_user), db: Session = Depends(get_db)) -> dict:
    plan = db.get(Plan, code)
    if plan is None:
        raise HTTPException(status_code=404, detail="No such plan.")
    if payload.price_rupees is not None:
        if not 1 <= payload.price_rupees <= 100000:
            raise HTTPException(status_code=422, detail="Price must be between ₹1 and ₹1,00,000.")
        plan.price_paise = round(payload.price_rupees * 100)
    if payload.provider_plan_id is not None:
        plan.provider_plan_id = payload.provider_plan_id.strip() or None
    if payload.active is not None:
        plan.active = payload.active
    audit(db, "admin.plan.updated", actor_id=owner.id, target=f"plan:{code}",
          detail=payload.model_dump(exclude_none=True), request=request, commit=False)
    db.commit()
    return {"code": plan.code, "price_rupees": plan.price_paise / 100, "active": plan.active}


@router.get("/payments")
def list_payments(page: int = Query(1, ge=1), page_size: int = Query(25, ge=1, le=100),
                  db: Session = Depends(get_db)) -> dict:
    total = db.scalar(select(func.count()).select_from(Payment)) or 0
    rows = db.scalars(select(Payment).order_by(Payment.created_at.desc()).limit(page_size).offset((page - 1) * page_size)).all()
    return {"total": total, "payments": [{
        "id": p.id, "user_id": p.user_id, "provider_payment_id": p.provider_payment_id,
        "amount_rupees": p.amount_paise / 100, "status": p.status, "created_at": iso(p.created_at),
    } for p in rows]}


@router.get("/subscriptions")
def list_subscriptions(status: str | None = None, page: int = Query(1, ge=1),
                       page_size: int = Query(25, ge=1, le=100), db: Session = Depends(get_db)) -> dict:
    query = select(Subscription)
    if status:
        query = query.where(Subscription.status == status)
    total = db.scalar(select(func.count()).select_from(query.subquery())) or 0
    rows = db.scalars(query.order_by(Subscription.created_at.desc()).limit(page_size).offset((page - 1) * page_size)).all()
    return {"total": total, "subscriptions": [{
        "id": s.id, "user_id": s.user_id, "plan": s.plan_code, "status": s.status,
        "current_period_end": iso(s.current_period_end),
        "cancel_at_period_end": s.cancel_at_period_end,
    } for s in rows]}


@router.get("/audit")
def audit_log(action: str | None = None, page: int = Query(1, ge=1),
              page_size: int = Query(50, ge=1, le=200), db: Session = Depends(get_db)) -> dict:
    query = select(AuditLog)
    if action:
        query = query.where(AuditLog.action.like(f"{action}%"))
    total = db.scalar(select(func.count()).select_from(query.subquery())) or 0
    rows = db.scalars(query.order_by(AuditLog.id.desc()).limit(page_size).offset((page - 1) * page_size)).all()
    return {"total": total, "entries": [{
        "id": r.id, "at": iso(r.at), "actor_id": r.actor_id, "action": r.action,
        "target": r.target, "detail": r.detail, "ip": r.ip,
    } for r in rows]}
