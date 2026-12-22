"""Database tables, as SQLAlchemy ORM classes.

Written against standard SQL types only, so the same models run on SQLite
(local development, tests) and PostgreSQL (production). Schema changes go
through Alembic migrations in backend/migrations/.
"""
from __future__ import annotations

from datetime import datetime, timezone

from sqlalchemy import (
    JSON,
    BigInteger,
    Boolean,
    DateTime,
    ForeignKey,
    Index,
    Integer,
    String,
    Text,
    TypeDecorator,
    UniqueConstraint,
)
from sqlalchemy import text as sa_text
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, relationship


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


class UTCDateTime(TypeDecorator):
    """Always hands back timezone-aware UTC datetimes.

    PostgreSQL stores time zones natively; SQLite does not, and returns naive
    values. Normalising here means application code never compares a naive
    datetime with an aware one, on either database.
    """

    impl = DateTime(timezone=True)
    cache_ok = True

    def process_bind_param(self, value, dialect):
        if value is None:
            return None
        if value.tzinfo is None:
            value = value.replace(tzinfo=timezone.utc)
        value = value.astimezone(timezone.utc)
        if dialect.name == "sqlite":
            return value.replace(tzinfo=None)
        return value

    def process_result_value(self, value, dialect):
        if value is None:
            return None
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)


class Base(DeclarativeBase):
    type_annotation_map = {datetime: UTCDateTime}


# ---------------------------------------------------------------------------
# People
# ---------------------------------------------------------------------------

class User(Base):
    __tablename__ = "users"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    email: Mapped[str] = mapped_column(String(254), unique=True, index=True)
    password_hash: Mapped[str] = mapped_column(String(255))
    name: Mapped[str] = mapped_column(String(120), default="")
    institution: Mapped[str] = mapped_column(String(200), default="")
    graduation_year: Mapped[int | None] = mapped_column(Integer, nullable=True)
    domains: Mapped[list] = mapped_column(JSON, default=list)
    categories: Mapped[list] = mapped_column(JSON, default=list)
    # "student" or "owner". Owners can open the admin portal. There is no API
    # that grants this role; it is set from the command line (app/cli.py).
    role: Mapped[str] = mapped_column(String(16), default="student")
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    # Bumped to sign the user out everywhere (password change, disable).
    token_version: Mapped[int] = mapped_column(Integer, default=0)
    # Cached from the subscription so feature checks need no join.
    premium_until: Mapped[datetime | None] = mapped_column(nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=utcnow)
    last_seen_at: Mapped[datetime | None] = mapped_column(nullable=True)
    # Set when the email address was proven with a one-time code at sign-up.
    email_verified_at: Mapped[datetime | None] = mapped_column(nullable=True)

    bookmarks: Mapped[list[Bookmark]] = relationship(
        back_populates="user", cascade="all, delete-orphan", passive_deletes=True
    )
    devices: Mapped[list[Device]] = relationship(
        back_populates="user", cascade="all, delete-orphan", passive_deletes=True
    )

    def is_premium(self, now: datetime | None = None) -> bool:
        return self.premium_until is not None and self.premium_until > (now or utcnow())


class EmailOtp(Base):
    """One pending code per email and purpose ("signup" or "reset").

    Only a keyed hash of the code is stored.
    """

    __tablename__ = "email_otps"

    email: Mapped[str] = mapped_column(String(254), primary_key=True)
    purpose: Mapped[str] = mapped_column(String(16), primary_key=True, default="signup")
    code_hash: Mapped[str] = mapped_column(String(64))
    expires_at: Mapped[datetime] = mapped_column()
    attempts: Mapped[int] = mapped_column(Integer, default=0)
    created_at: Mapped[datetime] = mapped_column(default=utcnow)


class Device(Base):
    __tablename__ = "devices"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    token: Mapped[str] = mapped_column(String(512), unique=True)
    platform: Mapped[str] = mapped_column(String(16), default="android")
    created_at: Mapped[datetime] = mapped_column(default=utcnow)

    user: Mapped[User] = relationship(back_populates="devices")


# ---------------------------------------------------------------------------
# Opportunities
# ---------------------------------------------------------------------------

class Event(Base):
    __tablename__ = "events"
    __table_args__ = (
        Index("ix_events_category_seen", "category", "first_seen_at"),
        Index("ix_events_source_external", "source", "external_id"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    # Canonical URL + normalised title. The unique rule is what makes
    # duplicate detection safe even with several collectors running at once.
    content_hash: Mapped[str] = mapped_column(String(64), unique=True)
    source: Mapped[str] = mapped_column(String(64), index=True)
    external_id: Mapped[str | None] = mapped_column(String(255), nullable=True)
    title: Mapped[str] = mapped_column(String(500))
    summary: Mapped[str] = mapped_column(Text, default="")
    # One or two sentences, for notifications and compact cards.
    short_summary: Mapped[str] = mapped_column(String(300), default="")
    url: Mapped[str] = mapped_column(String(2048))
    # The official application / registration page when the source gives one
    # separately from the announcement (url). Empty otherwise; never guessed.
    application_url: Mapped[str] = mapped_column(String(2048), default="", server_default="")
    category: Mapped[str] = mapped_column(String(32), index=True)
    organizer: Mapped[str] = mapped_column(String(300), default="")
    location: Mapped[str] = mapped_column(String(300), default="")
    mode: Mapped[str] = mapped_column(String(16), default="")
    prize: Mapped[str] = mapped_column(String(120), default="")
    # Who may take part, as stated by the source ("undergraduates", ...).
    eligibility: Mapped[str] = mapped_column(String(500), default="")
    deadline: Mapped[datetime | None] = mapped_column(nullable=True, index=True)
    starts_at: Mapped[datetime | None] = mapped_column(nullable=True)
    published_at: Mapped[datetime | None] = mapped_column(nullable=True)
    first_seen_at: Mapped[datetime] = mapped_column(default=utcnow, index=True)
    # Source verification: link host belongs to the source that reported it.
    verified: Mapped[bool] = mapped_column(Boolean, default=False)
    verification_note: Mapped[str] = mapped_column(String(200), default="")
    # The owner can hide an item (spam, wrong, expired) without deleting it.
    active: Mapped[bool] = mapped_column(Boolean, default=True, index=True)
    # Update detection: a hash of the fields a source may change, when they
    # last changed, and when a collection last confirmed the item still exists.
    version_hash: Mapped[str] = mapped_column(String(64), default="", server_default="")
    updated_at: Mapped[datetime | None] = mapped_column(nullable=True)
    last_verified_at: Mapped[datetime | None] = mapped_column(nullable=True)
    # Lifecycle. closed_at: the source stopped listing it (a filled job, a
    # closed call). lifecycle_override: set by an administrator or a verified
    # organizer: "postponed", "cancelled" or "under_review"; empty otherwise.
    closed_at: Mapped[datetime | None] = mapped_column(nullable=True)
    lifecycle_override: Mapped[str] = mapped_column(String(20), default="", server_default="")
    # Category-specific facts exactly as the source gives them (contest
    # duration, paper authors and DOI, internship team, conference ranking).
    details: Mapped[dict] = mapped_column(JSON, default=dict, server_default=sa_text("'{}'"))
    # Why the category needs a person's check ("" = no doubt). Cleared when
    # an admin confirms or corrects it; collection never sets it again.
    review_reason: Mapped[str] = mapped_column(String(200), default="", server_default="")
    # The same item as listed by other sources: [{"source", "url"}], at most
    # five, never the main link again. Shown as "Also on ...".
    alternates: Mapped[list] = mapped_column(JSON, default=list, server_default=sa_text("'[]'"))

    domain_links: Mapped[list[EventDomain]] = relationship(
        back_populates="event",
        cascade="all, delete-orphan",
        lazy="selectin",
        order_by="EventDomain.rank",
    )

    @property
    def domains(self) -> list[str]:
        return [link.domain for link in self.domain_links]

    @property
    def sort_time(self) -> datetime:
        return self.published_at or self.first_seen_at


class EventDomain(Base):
    """Which study domains an event belongs to (best match first).

    A separate table rather than a JSON list, so "all AI events" is an indexed
    lookup on any database.
    """

    __tablename__ = "event_domains"

    event_id: Mapped[int] = mapped_column(
        ForeignKey("events.id", ondelete="CASCADE"), primary_key=True
    )
    domain: Mapped[str] = mapped_column(String(32), primary_key=True, index=True)
    rank: Mapped[int] = mapped_column(Integer, default=0)

    event: Mapped[Event] = relationship(back_populates="domain_links")


class Bookmark(Base):
    __tablename__ = "bookmarks"

    user_id: Mapped[int] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    event_id: Mapped[int] = mapped_column(
        ForeignKey("events.id", ondelete="CASCADE"), primary_key=True
    )
    created_at: Mapped[datetime] = mapped_column(default=utcnow)
    # Set once a deadline reminder has gone out, so it is sent only once.
    reminded_at: Mapped[datetime | None] = mapped_column(nullable=True)

    user: Mapped[User] = relationship(back_populates="bookmarks")
    event: Mapped[Event] = relationship(lazy="joined")


class Seen(Base):
    __tablename__ = "seen"

    user_id: Mapped[int] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    event_id: Mapped[int] = mapped_column(
        ForeignKey("events.id", ondelete="CASCADE"), primary_key=True
    )
    seen_at: Mapped[datetime] = mapped_column(default=utcnow)


class SourceCursor(Base):
    """Conditional-request validators per fetched URL (ETag, Last-Modified),
    so separate collection runs can still ask "changed since last time?"."""

    __tablename__ = "source_cursors"

    request_key: Mapped[str] = mapped_column(String(1024), primary_key=True)
    etag: Mapped[str] = mapped_column(String(256), default="")
    last_modified: Mapped[str] = mapped_column(String(64), default="")
    updated_at: Mapped[datetime] = mapped_column(default=utcnow)


class CollectorRun(Base):
    __tablename__ = "collector_runs"
    __table_args__ = (Index("ix_runs_source_started", "source", "started_at"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    source: Mapped[str] = mapped_column(String(64))
    started_at: Mapped[datetime] = mapped_column(default=utcnow)
    finished_at: Mapped[datetime | None] = mapped_column(nullable=True)
    found: Mapped[int] = mapped_column(Integer, default=0)
    inserted: Mapped[int] = mapped_column(Integer, default=0)
    error: Mapped[str | None] = mapped_column(Text, nullable=True)


# ---------------------------------------------------------------------------
# Security
# ---------------------------------------------------------------------------

class AuditLog(Base):
    """Append-only record of sensitive actions: admin operations, account
    deletion, failed logins, payment state changes."""

    __tablename__ = "audit_log"

    id: Mapped[int] = mapped_column(BigInteger().with_variant(Integer, "sqlite"), primary_key=True)
    at: Mapped[datetime] = mapped_column(default=utcnow, index=True)
    actor_id: Mapped[int | None] = mapped_column(Integer, nullable=True, index=True)
    action: Mapped[str] = mapped_column(String(64), index=True)
    target: Mapped[str] = mapped_column(String(200), default="")
    detail: Mapped[dict] = mapped_column(JSON, default=dict)
    ip: Mapped[str] = mapped_column(String(64), default="")


# ---------------------------------------------------------------------------
# Subscriptions
# ---------------------------------------------------------------------------

class Plan(Base):
    __tablename__ = "plans"

    code: Mapped[str] = mapped_column(String(32), primary_key=True)
    name: Mapped[str] = mapped_column(String(64))
    price_paise: Mapped[int] = mapped_column(Integer)  # ₹49 = 4900
    period_months: Mapped[int] = mapped_column(Integer)
    # The matching plan id in the payment provider's dashboard.
    provider_plan_id: Mapped[str | None] = mapped_column(String(64), nullable=True)
    active: Mapped[bool] = mapped_column(Boolean, default=True)


class Subscription(Base):
    __tablename__ = "subscriptions"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    plan_code: Mapped[str] = mapped_column(ForeignKey("plans.code"))
    provider: Mapped[str] = mapped_column(String(16), default="razorpay")
    provider_subscription_id: Mapped[str] = mapped_column(String(64), unique=True)
    # created -> active -> (pending ->) halted / cancelled / completed
    status: Mapped[str] = mapped_column(String(16), default="created", index=True)
    current_period_end: Mapped[datetime | None] = mapped_column(nullable=True)
    cancel_at_period_end: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)

    plan: Mapped[Plan] = relationship(lazy="joined")


class Payment(Base):
    __tablename__ = "payments"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int | None] = mapped_column(
        ForeignKey("users.id", ondelete="SET NULL"), nullable=True, index=True
    )
    subscription_id: Mapped[int | None] = mapped_column(
        ForeignKey("subscriptions.id", ondelete="SET NULL"), nullable=True
    )
    provider_payment_id: Mapped[str] = mapped_column(String(64), unique=True)
    amount_paise: Mapped[int] = mapped_column(Integer, default=0)
    status: Mapped[str] = mapped_column(String(16))  # captured / refunded / failed
    created_at: Mapped[datetime] = mapped_column(default=utcnow)


class WebhookEvent(Base):
    """Every processed provider event id, so a webhook delivered twice is
    applied once."""

    __tablename__ = "webhook_events"
    __table_args__ = (UniqueConstraint("provider", "event_id"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    provider: Mapped[str] = mapped_column(String(16))
    event_id: Mapped[str] = mapped_column(String(128))
    event_type: Mapped[str] = mapped_column(String(64))
    received_at: Mapped[datetime] = mapped_column(default=utcnow)
