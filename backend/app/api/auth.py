"""Registration, login, profile, password, sign-out and account deletion."""
from __future__ import annotations

import hashlib
import hmac
import secrets
import time
from collections import defaultdict
from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, Request, status
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..core.audit import audit
from ..core import config
from ..core.config import FREE_DOMAIN_LIMIT
from ..core.db import get_db, now_utc
from ..core.models import Device, EmailOtp, User
from ..core.security import (
    EMAIL_RE,
    create_token,
    hash_password,
    password_problem,
    verify_password,
)
from ..services import billing, mailer
from .deps import current_user, domain_limit_for, user_out
from .schemas import (
    AuthResponse,
    DeviceRequest,
    LoginRequest,
    MessageResponse,
    OtpCheck,
    OtpRequest,
    PasswordReset,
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


# --- emailed one-time codes (sign-up verification, password reset) ----------------
_otp_requests: dict[str, list[float]] = defaultdict(list)
_OTP_IP_LIMIT = 10  # codes per IP per hour
SIGNUP = "signup"
RESET = "reset"


def _otp_hash(email: str, purpose: str, code: str) -> str:
    message = f"{purpose}|{email}|{code}".encode()
    return hmac.new(config.SECRET_KEY.encode(), message, hashlib.sha256).hexdigest()


def _clean_email(raw: str) -> str:
    email = raw.strip().lower()
    if not EMAIL_RE.match(email):
        raise HTTPException(status_code=422, detail="Enter a valid email address.")
    return email


def _require_email() -> None:
    if not config.EMAIL_ENABLED:
        raise HTTPException(status_code=503, detail="Email is not set up on this server yet.")


def _ip_allows_code(request: Request) -> str:
    now = time.time()
    ip = request.client.host if request.client else "unknown"
    recent = [t for t in _otp_requests[ip] if now - t < 3600]
    _otp_requests[ip] = recent
    if len(recent) >= _OTP_IP_LIMIT:
        raise HTTPException(status_code=429, detail="Too many codes requested. Try again later.")
    return ip


def _cooldown_left(db: Session, email: str, purpose: str) -> float:
    row = db.get(EmailOtp, (email, purpose))
    if row is None:
        return 0
    return config.OTP_RESEND_SECONDS - (now_utc() - row.created_at).total_seconds()


def _issue_code(db: Session, email: str, purpose: str, ip: str, subject: str, intro: str) -> None:
    """Store a fresh code's hash and email the code. 503 if the email fails."""
    old = db.get(EmailOtp, (email, purpose))
    if old is not None:
        db.delete(old)
        db.flush()
    code = f"{secrets.randbelow(10**6):06d}"
    db.add(
        EmailOtp(
            email=email,
            purpose=purpose,
            code_hash=_otp_hash(email, purpose, code),
            expires_at=now_utc() + timedelta(seconds=config.OTP_TTL_SECONDS),
        )
    )
    db.commit()
    try:
        mailer.send_email(
            email,
            subject,
            f"{intro}\n\nYour StudentPulse code is {code}.\n\n"
            f"It expires in {config.OTP_TTL_SECONDS // 60} minutes. "
            "If you did not ask for it, ignore this email.",
        )
    except mailer.MailError:
        row = db.get(EmailOtp, (email, purpose))
        if row is not None:
            db.delete(row)
            db.commit()
        raise HTTPException(status_code=503, detail="Could not send the email. Try again shortly.")
    _otp_requests[ip].append(time.time())


def _check_code(db: Session, email: str, purpose: str, code: str, *, consume: bool) -> None:
    """Raise 400 unless ``code`` is the live code. Wrong guesses count toward a lockout.

    With ``consume`` the row is deleted on success; the caller commits.
    """
    row = db.get(EmailOtp, (email, purpose))
    if row is None or row.expires_at <= now_utc():
        if row is not None:
            db.delete(row)
            db.commit()
        raise HTTPException(status_code=400, detail="That code has expired. Request a new one.")
    if not hmac.compare_digest(row.code_hash, _otp_hash(email, purpose, code.strip())):
        row.attempts += 1
        left = config.OTP_MAX_TRIES - row.attempts
        if left <= 0:
            db.delete(row)
        db.commit()
        if left <= 0:
            raise HTTPException(status_code=400, detail="Too many wrong tries. Request a new code.")
        tries = "1 try" if left == 1 else f"{left} tries"
        raise HTTPException(status_code=400, detail=f"That code is not right. {tries} left.")
    if consume:
        db.delete(row)


@router.post("/otp/request", response_model=MessageResponse)
def request_otp(payload: OtpRequest, request: Request, db: Session = Depends(get_db)) -> MessageResponse:
    """Email a one-time code. Sign-up must present it to create the account."""
    if not config.REQUIRE_EMAIL_OTP:
        raise HTTPException(status_code=404, detail="Email verification is not switched on.")
    _require_email()
    email = _clean_email(payload.email)
    if db.scalar(select(User.id).where(User.email == email)) is not None:
        raise HTTPException(status_code=409, detail="An account with that email already exists.")
    ip = _ip_allows_code(request)
    wait = _cooldown_left(db, email, SIGNUP)
    if wait > 0:
        raise HTTPException(
            status_code=429, detail=f"Wait {int(wait) + 1} seconds before asking for another code."
        )
    _issue_code(db, email, SIGNUP, ip, "Your StudentPulse verification code",
                "Welcome to StudentPulse. Use this code to confirm your email address.")
    return MessageResponse(message="We sent a 6-digit code to that email.")


@router.post("/otp/verify", response_model=MessageResponse)
def verify_otp(payload: OtpCheck, db: Session = Depends(get_db)) -> MessageResponse:
    """Check a sign-up code early, so the app can say at once if it is wrong.

    The code stays valid: registration still has to present it.
    """
    if not config.REQUIRE_EMAIL_OTP:
        raise HTTPException(status_code=404, detail="Email verification is not switched on.")
    email = _clean_email(payload.email)
    _check_code(db, email, SIGNUP, payload.code, consume=False)
    return MessageResponse(message="Email confirmed.")


# --- forgotten password ---------------------------------------------------------

_RESET_SENT = "If an account exists for that email, we sent it a 6-digit code."


@router.post("/password/forgot", response_model=MessageResponse)
def forgot_password(
    payload: OtpRequest, request: Request, db: Session = Depends(get_db)
) -> MessageResponse:
    """Email a reset code. The answer is the same whether the account exists."""
    _require_email()
    email = _clean_email(payload.email)
    ip = _ip_allows_code(request)
    user = db.scalar(select(User).where(User.email == email))
    if user is None or not user.is_active:
        _otp_requests[ip].append(time.time())  # unknown emails cost the same budget
        return MessageResponse(message=_RESET_SENT)
    if _cooldown_left(db, email, RESET) > 0:
        return MessageResponse(message=_RESET_SENT)
    _issue_code(db, email, RESET, ip, "Reset your StudentPulse password",
                "Someone (hopefully you) asked to reset your StudentPulse password.")
    audit(db, "account.password_reset_requested", actor_id=user.id, target=email, request=request)
    return MessageResponse(message=_RESET_SENT)


@router.post("/password/reset", response_model=AuthResponse)
def reset_password(
    payload: PasswordReset, request: Request, db: Session = Depends(get_db)
) -> AuthResponse:
    """Set a new password with an emailed code. Signs out every other device."""
    _require_email()
    email = _clean_email(payload.email)
    problem = password_problem(payload.new_password)
    if problem:
        raise HTTPException(status_code=422, detail=problem)
    _check_code(db, email, RESET, payload.code, consume=True)
    user = db.scalar(select(User).where(User.email == email))
    if user is None or not user.is_active:
        db.commit()
        raise HTTPException(status_code=400, detail="That code has expired. Request a new one.")
    user.password_hash = hash_password(payload.new_password)
    user.token_version += 1
    if user.email_verified_at is None:
        user.email_verified_at = now_utc()  # receiving the code proves the address
    db.query(Device).filter(Device.user_id == user.id).delete()
    _attempts.pop(_throttle_key(request, email), None)
    audit(db, "account.password_reset", actor_id=user.id, target=email, request=request, commit=False)
    db.commit()
    return AuthResponse(token=create_token(user.id, user.token_version), user=user_out(user))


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
    verified_at = None
    if config.REQUIRE_EMAIL_OTP:
        _require_email()
        _check_code(db, email, SIGNUP, payload.otp, consume=True)
        verified_at = now_utc()

    user = User(
        email_verified_at=verified_at,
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
