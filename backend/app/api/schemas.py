"""Request and response models."""
from __future__ import annotations

from pydantic import BaseModel, Field, field_validator

from ..processing.taxonomy import CATEGORIES, DOMAINS


def _clean_keys(values: list[str], allowed: dict[str, str]) -> list[str]:
    seen: list[str] = []
    for value in values:
        key = value.strip().lower()
        if key in allowed and key not in seen:
            seen.append(key)
    return seen


class OtpRequest(BaseModel):
    email: str


class OtpCheck(BaseModel):
    email: str
    code: str


class PasswordReset(BaseModel):
    email: str
    code: str
    new_password: str


class RegisterRequest(BaseModel):
    email: str
    password: str
    otp: str = ""
    name: str = ""
    institution: str = ""
    graduation_year: int | None = None
    domains: list[str] = Field(default_factory=list)
    categories: list[str] = Field(default_factory=list)

    @field_validator("domains")
    @classmethod
    def valid_domains(cls, v: list[str]) -> list[str]:
        return _clean_keys(v, DOMAINS)

    @field_validator("categories")
    @classmethod
    def valid_categories(cls, v: list[str]) -> list[str]:
        return _clean_keys(v, CATEGORIES)

    @field_validator("graduation_year")
    @classmethod
    def sane_year(cls, v: int | None) -> int | None:
        if v is not None and not (1950 <= v <= 2100):
            raise ValueError("graduation_year is out of range")
        return v


class LoginRequest(BaseModel):
    email: str
    password: str


class ProfileUpdate(BaseModel):
    name: str | None = None
    institution: str | None = None
    graduation_year: int | None = None
    domains: list[str] | None = None
    categories: list[str] | None = None

    @field_validator("domains")
    @classmethod
    def valid_domains(cls, v: list[str] | None) -> list[str] | None:
        return None if v is None else _clean_keys(v, DOMAINS)

    @field_validator("categories")
    @classmethod
    def valid_categories(cls, v: list[str] | None) -> list[str] | None:
        return None if v is None else _clean_keys(v, CATEGORIES)


class UserOut(BaseModel):
    id: int
    email: str
    name: str
    institution: str
    graduation_year: int | None
    domains: list[str]
    categories: list[str]
    created_at: str
    role: str = "student"
    is_premium: bool = False
    premium_until: str | None = None
    # How many domains this account may follow (None = unlimited).
    domain_limit: int | None = None


class AuthResponse(BaseModel):
    token: str
    user: UserOut


class EventOut(BaseModel):
    id: int
    title: str
    summary: str
    url: str
    source: str
    source_label: str
    category: str
    category_label: str
    domains: list[str]
    domain_labels: list[str]
    organizer: str
    location: str
    mode: str
    prize: str
    short_summary: str = ""
    # Who may take part, quoted from the source; empty if it doesn't say.
    eligibility: str = ""
    # Link is on the reporting source's own site (see processing/verify.py).
    verified: bool = False
    verification_note: str = ""
    deadline: str | None
    starts_at: str | None
    published_at: str | None
    first_seen_at: str
    bookmarked: bool = False
    score: float | None = None


class FeedResponse(BaseModel):
    items: list[EventOut]
    page: int
    page_size: int
    total: int
    has_more: bool


class DeviceRequest(BaseModel):
    token: str
    platform: str = "android"


class MessageResponse(BaseModel):
    ok: bool = True
    message: str = ""
