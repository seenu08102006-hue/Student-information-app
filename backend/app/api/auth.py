"""Registration, login, profile, password, sign-out and account deletion."""
from __future__ import annotations

import time
from collections import defaultdict

from fastapi import APIRouter, Depends, HTTPException, Request, status
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..core.audit import audit
from ..core.config import FREE_DOMAIN_LIMIT
from ..core.db import get_db, now_utc
from ..core.models import Device, User
from ..core.security import (
    EMAIL_RE,
    create_token,
    hash_password,
    password_problem,
    verify_password,
)
from ..services import billing
from .deps import current_user, domain_limit_for, user_out
from .schemas import (
    AuthResponse,
    DeviceRequest,
    LoginRequest,
    MessageResponse,
    ProfileUpdate,
    RegisterRequest,
    UserOut,
)

router = APIRouter(prefix="/api/auth", tags=["auth"])
me_router = APIRouter(prefix="/api/me", tags=["me"])

# --- brute force protection ------------------------------------------------
# In-process and deliberately simple: it costs nothing and stops the obvious
# credential-stuffing run against one account. (Per server process; with
# several servers behind a load balancer, move this to Redis.)
_ATTEMPT_WINDOW = 15 * 60
_MAX_ATTEMPTS = 8
_attempts: dict[str, list[float]] = defaultdict(list)


def _throttle_key(request: Request, email: str) -> str:
    client = request.client.host if request.client else "unknown"
    return f"{client}|{email.lower()}"


def _check_attempts(key: str) -> None:
    now = time.time()
    recent = [t for t in _attempts[key] if now - t < _ATTEMPT_WINDOW]
    _attempts[key] = recent
    if len(recent) >= _MAX_ATTEMPTS:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Too many failed attempts. Try again in a few minutes.",
        )


def _enforce_domain_limit(user: User | None, domains: list[str]) -> None:
    """New accounts start free, so registration gets the free limit."""
    limit = FREE_DOMAIN_LIMIT if user is None else domain_limit_for(user)
    if limit is not None and len(domains) > limit:
        raise HTTPException(
            status_code=403,
            detail=f"Free accounts can follow up to {limit} study domains. "
            "Upgrade to Premium to follow more.",
        )


# --- sign up / sign in --------------------------------------------------------

@router.post("/register", response_model=AuthResponse, status_code=201)
def register(payload: RegisterRequest, db: Session = Depends(get_db)) -> AuthResponse:
    email = payload.email.strip().lower()
    if not EMAIL_RE.match(email):
        raise HTTPException(status_code=422, detail="Enter a valid email address.")
    problem = password_problem(payload.password)
    if problem:
        raise HTTPException(status_code=422, detail=problem)
    _enforce_domain_limit(None, payload.domains)

    user = User(
        email=email,
        password_hash=hash_password(payload.password),
        name=payload.name.strip()[:120],
        institution=payload.institution.strip()[:200],
        graduation_year=payload.graduation_year,
        domains=payload.domains,
        categories=payload.categories,
    )
    db.add(user)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="An account with that email already exists.")
    db.refresh(user)
    return AuthResponse(token=create_token(user.id, user.token_version), user=user_out(user))


@router.post("/login", response_model=AuthResponse)
def login(payload: LoginRequest, request: Request, db: Session = Depends(get_db)) -> AuthResponse:
    email = payload.email.strip().lower()
    key = _throttle_key(request, email)
    _check_attempts(key)

    user = db.scalar(select(User).where(User.email == email))
    # Same answer whether the account exists or not: no user enumeration.
    if user is None or not verify_password(payload.password, user.password_hash):
        _attempts[key].append(time.time())
        audit(db, "login.failed", target=email, request=request)
        raise HTTPException(status_code=401, detail="Incorrect email or password.")
    if not user.is_active:
        audit(db, "login.blocked_disabled", actor_id=user.id, target=email, request=request)
        raise HTTPException(status_code=403, detail="This account has been disabled.")

    _attempts.pop(key, None)
    user.last_seen_at = now_utc()
    if user.role == "owner":
        audit(db, "login.owner", actor_id=user.id, target=email, request=request, commit=False)
    db.commit()
    return AuthResponse(token=create_token(user.id, user.token_version), user=user_out(user))


# --- profile -------------------------------------------------------------------

@me_router.get("", response_model=UserOut)
def read_me(user: User = Depends(current_user)) -> UserOut:
    return user_out(user)


@me_router.patch("", response_model=UserOut)
def update_me(
    payload: ProfileUpdate, user: User = Depends(current_user), db: Session = Depends(get_db)
) -> UserOut:
    if payload.name is not None:
        user.name = payload.name.strip()[:120]
    if payload.institution is not None:
        user.institution = payload.institution.strip()[:200]
    if payload.graduation_year is not None:
        user.graduation_year = payload.graduation_year
    if payload.domains is not None:
        _enforce_domain_limit(user, payload.domains)
        user.domains = payload.domains
    if payload.categories is not None:
        user.categories = payload.categories
    db.commit()
    db.refresh(user)
    return user_out(user)


class PasswordChange(BaseModel):
    current_password: str
    new_password: str


@me_router.post("/password", response_model=AuthResponse)
def change_password(
    payload: PasswordChange,
    request: Request,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
) -> AuthResponse:
    """Change password and sign out every other device."""
    if not verify_password(payload.current_password, user.password_hash):
        raise HTTPException(status_code=401, detail="Current password is incorrect.")
    problem = password_problem(payload.new_password)
    if problem:
        raise HTTPException(status_code=422, detail=problem)
    user.password_hash = hash_password(payload.new_password)
    user.token_version += 1
    audit(db, "account.password_changed", actor_id=user.id, target=user.email,
          request=request, commit=False)
    db.commit()
    return AuthResponse(token=create_token(user.id, user.token_version), user=user_out(user))


@me_router.post("/logout-all", response_model=MessageResponse)
def logout_everywhere(
    request: Request, user: User = Depends(current_user), db: Session = Depends(get_db)
) -> MessageResponse:
    """Invalidate every login token for this account, including this one."""
    user.token_version += 1
    db.query(Device).filter(Device.user_id == user.id).delete()
    audit(db, "account.logout_all", actor_id=user.id, target=user.email,
          request=request, commit=False)
    db.commit()
    return MessageResponse(message="Signed out on every device.")


@me_router.post("/device", response_model=MessageResponse)
def register_device(
    payload: DeviceRequest, user: User = Depends(current_user), db: Session = Depends(get_db)
) -> MessageResponse:
    """Store a push token so the server can notify this phone."""
    token = payload.token.strip()
    if not token:
        raise HTTPException(status_code=422, detail="Device token is required.")
    existing = db.scalar(select(Device).where(Device.token == token))
    if existing:
        existing.user_id = user.id  # a phone that changed hands
    else:
        db.add(Device(user_id=user.id, token=token[:512], platform=payload.platform[:16]))
    db.commit()
    return MessageResponse(message="Device registered.")


@me_router.delete("", response_model=MessageResponse)
def delete_me(
    request: Request, user: User = Depends(current_user), db: Session = Depends(get_db)
) -> MessageResponse:
    """Delete the account and everything attached to it, immediately.

    Any running subscription is cancelled with the payment provider first so
    the student is never charged again. Payment records are kept without the
    user link, as accounting law requires; bookmarks, read history and device
    tokens are deleted.
    """
    billing.cancel_all_for_deletion(db, user)
    audit(db, "account.deleted", actor_id=user.id, target=f"user:{user.id}",
          request=request, commit=False)
    db.delete(user)
    db.commit()
    return MessageResponse(message="Account deleted.")
