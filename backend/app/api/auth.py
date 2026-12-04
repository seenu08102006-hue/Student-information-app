"""Registration, login, profile and account deletion."""
from __future__ import annotations

import json
import sqlite3
import time
from collections import defaultdict

from fastapi import APIRouter, Depends, HTTPException, Request, status

from ..core.db import get_connection, now_iso, row_to_dict, transaction
from .deps import current_user, user_out
from .schemas import (
    AuthResponse,
    DeviceRequest,
    LoginRequest,
    MessageResponse,
    ProfileUpdate,
    RegisterRequest,
    UserOut,
)
from ..core.security import (
    EMAIL_RE,
    create_token,
    hash_password,
    password_problem,
    verify_password,
)

router = APIRouter(prefix="/api/auth", tags=["auth"])

# --- brute force protection ------------------------------------------------
# Small, in-process, and deliberately simple. It costs nothing and stops the
# obvious credential-stuffing run against a single account.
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


def _record_failure(key: str) -> None:
    _attempts[key].append(time.time())


def _clear_attempts(key: str) -> None:
    _attempts.pop(key, None)


# --- routes ----------------------------------------------------------------

@router.post("/register", response_model=AuthResponse, status_code=201)
def register(payload: RegisterRequest) -> AuthResponse:
    email = payload.email.strip().lower()
    if not EMAIL_RE.match(email):
        raise HTTPException(status_code=422, detail="Enter a valid email address.")
    problem = password_problem(payload.password)
    if problem:
        raise HTTPException(status_code=422, detail=problem)

    try:
        with transaction() as conn:
            cursor = conn.execute(
                """INSERT INTO users (email, password_hash, name, institution,
                                      graduation_year, domains, categories, created_at)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
                (
                    email,
                    hash_password(payload.password),
                    payload.name.strip(),
                    payload.institution.strip(),
                    payload.graduation_year,
                    json.dumps(payload.domains),
                    json.dumps(payload.categories),
                    now_iso(),
                ),
            )
            user_id = cursor.lastrowid
    except sqlite3.IntegrityError:
        raise HTTPException(
            status_code=409, detail="An account with that email already exists."
        )

    conn = get_connection()
    user = row_to_dict(conn.execute("SELECT * FROM users WHERE id = ?", (user_id,)).fetchone())
    return AuthResponse(token=create_token(user_id, email), user=user_out(user))


@router.post("/login", response_model=AuthResponse)
def login(payload: LoginRequest, request: Request) -> AuthResponse:
    email = payload.email.strip().lower()
    key = _throttle_key(request, email)
    _check_attempts(key)

    conn = get_connection()
    user = row_to_dict(
        conn.execute("SELECT * FROM users WHERE email = ?", (email,)).fetchone()
    )
    # The same message either way: it must not reveal whether an account exists.
    if user is None or not verify_password(payload.password, user["password_hash"]):
        _record_failure(key)
        raise HTTPException(status_code=401, detail="Incorrect email or password.")

    _clear_attempts(key)
    with transaction() as write:
        write.execute(
            "UPDATE users SET last_seen_at = ? WHERE id = ?", (now_iso(), user["id"])
        )
    return AuthResponse(token=create_token(user["id"], email), user=user_out(user))


me_router = APIRouter(prefix="/api/me", tags=["me"])


@me_router.get("", response_model=UserOut)
def read_me(user: dict = Depends(current_user)) -> UserOut:
    return user_out(user)


@me_router.patch("", response_model=UserOut)
def update_me(
    payload: ProfileUpdate, user: dict = Depends(current_user)
) -> UserOut:
    fields: dict[str, object] = {}
    if payload.name is not None:
        fields["name"] = payload.name.strip()
    if payload.institution is not None:
        fields["institution"] = payload.institution.strip()
    if payload.graduation_year is not None:
        fields["graduation_year"] = payload.graduation_year
    if payload.domains is not None:
        fields["domains"] = json.dumps(payload.domains)
    if payload.categories is not None:
        fields["categories"] = json.dumps(payload.categories)

    if fields:
        assignments = ", ".join(f"{k} = ?" for k in fields)
        with transaction() as conn:
            conn.execute(
                f"UPDATE users SET {assignments} WHERE id = ?",
                (*fields.values(), user["id"]),
            )

    conn = get_connection()
    fresh = row_to_dict(
        conn.execute("SELECT * FROM users WHERE id = ?", (user["id"],)).fetchone()
    )
    return user_out(fresh)


@me_router.post("/device", response_model=MessageResponse)
def register_device(
    payload: DeviceRequest, user: dict = Depends(current_user)
) -> MessageResponse:
    """Store a push token so the server can notify this device."""
    token = payload.token.strip()
    if not token:
        raise HTTPException(status_code=422, detail="Device token is required.")
    with transaction() as conn:
        conn.execute(
            """INSERT INTO devices (user_id, token, platform, created_at)
               VALUES (?, ?, ?, ?)
               ON CONFLICT(token) DO UPDATE SET user_id = excluded.user_id""",
            (user["id"], token, payload.platform, now_iso()),
        )
    return MessageResponse(message="Device registered.")


@me_router.delete("", response_model=MessageResponse)
def delete_me(user: dict = Depends(current_user)) -> MessageResponse:
    """Delete the account and everything attached to it.

    Bookmarks, read markers and device tokens go with it through ON DELETE
    CASCADE. This is immediate and cannot be undone.
    """
    with transaction() as conn:
        conn.execute("DELETE FROM users WHERE id = ?", (user["id"],))
    return MessageResponse(message="Account deleted.")
