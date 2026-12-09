"""StudentPulse API entry point."""
from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import FileResponse, JSONResponse

from .api import admin, auth, billing, feed, meta, notifications
from .core.config import COLLECTOR_ENABLED, CORS_ORIGINS
from .core.db import migrate
from .services.scheduler import scheduler

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)-7s %(name)s: %(message)s",
)
log = logging.getLogger("studentpulse")

_ADMIN_PAGE = Path(__file__).parent / "admin_portal" / "index.html"

# The admin page is one self-contained file with inline script, so it gets its
# own strict policy: it may talk only to this server and load nothing else.
_ADMIN_CSP = (
    "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
    "connect-src 'self'; img-src 'self' data:; base-uri 'none'; "
    "form-action 'none'; frame-ancestors 'none'"
)


@asynccontextmanager
async def lifespan(app: FastAPI):
    migrate()  # create or upgrade tables; safe on every start
    if COLLECTOR_ENABLED:
        scheduler.start()
    else:
        log.info("collector disabled (STUDENTPULSE_COLLECTOR=0)")
    try:
        yield
    finally:
        await scheduler.stop()
        log.info("shutdown complete")


app = FastAPI(
    title="StudentPulse API",
    version="2.0.0",
    summary="Live hackathon, contest, scholarship and research updates for students.",
    lifespan=lifespan,
)

# Feed and search replies are repetitive JSON and shrink a lot with gzip.
app.add_middleware(GZipMiddleware, minimum_size=500, compresslevel=6)

if CORS_ORIGINS:
    app.add_middleware(
        CORSMiddleware,
        allow_origins=CORS_ORIGINS,
        allow_credentials=False,
        allow_methods=["*"],
        allow_headers=["*"],
    )


@app.middleware("http")
async def security_headers(request: Request, call_next):
    response = await call_next(request)
    response.headers.setdefault("X-Content-Type-Options", "nosniff")
    response.headers.setdefault("X-Frame-Options", "DENY")
    response.headers.setdefault("Referrer-Policy", "no-referrer")
    response.headers.setdefault("Cache-Control", "no-store")
    if request.url.path.startswith("/admin"):
        response.headers["Content-Security-Policy"] = _ADMIN_CSP
    # HSTS is only meaningful (and only honoured) over HTTPS, which the
    # reverse proxy terminates in production.
    if request.headers.get("x-forwarded-proto") == "https":
        response.headers.setdefault("Strict-Transport-Security", "max-age=31536000")
    return response


app.include_router(auth.router)
app.include_router(auth.me_router)
app.include_router(feed.router)
app.include_router(notifications.router)
app.include_router(meta.router)
app.include_router(billing.router)
app.include_router(admin.router)


@app.get("/admin", include_in_schema=False)
def admin_portal() -> FileResponse:
    """The owner portal. The page itself is public; every call it makes needs
    an owner login, so it reveals nothing without one."""
    return FileResponse(_ADMIN_PAGE, media_type="text/html")


@app.get("/", tags=["meta"])
def root() -> dict:
    return {"service": "StudentPulse", "docs": "/docs", "status": "/api/status"}


@app.get("/healthz", tags=["meta"])
def healthz() -> dict:
    return {"ok": True}


@app.exception_handler(Exception)
async def unhandled(request: Request, exc: Exception) -> JSONResponse:
    """Never leak a stack trace or internals to a client."""
    log.exception("unhandled error on %s %s", request.method, request.url.path)
    return JSONResponse(status_code=500, content={"detail": "Something went wrong on the server."})
