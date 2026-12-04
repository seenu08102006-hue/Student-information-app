"""StudentPulse API entry point."""
from __future__ import annotations

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware

from .core.config import COLLECTOR_ENABLED, CORS_ORIGINS
from .core.db import init_db
from .api import auth, feed, meta, notifications
from .services.scheduler import scheduler

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)-7s %(name)s: %(message)s",
)
log = logging.getLogger("studentpulse")


@asynccontextmanager
async def lifespan(app: FastAPI):
    init_db()
    log.info("database ready")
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
    version="1.0.0",
    summary="Live hackathon, contest, scholarship and research updates for students.",
    lifespan=lifespan,
)

# Feed and search replies are repetitive JSON and shrink a lot with gzip,
# which saves students' mobile data and keeps the server inside free-tier
# bandwidth limits (Google Cloud's free VM includes only 1 GB/month out).
# Replies under 500 bytes, like an empty notification check, aren't worth it.
# The Android app's HTTP client requests gzip and unpacks it automatically.
app.add_middleware(GZipMiddleware, minimum_size=500, compresslevel=6)

app.add_middleware(
    CORSMiddleware,
    allow_origins=CORS_ORIGINS or ["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(auth.router)
app.include_router(auth.me_router)
app.include_router(feed.router)
app.include_router(meta.router)
app.include_router(notifications.router)


@app.get("/", tags=["meta"])
def root() -> dict:
    return {
        "service": "StudentPulse",
        "docs": "/docs",
        "status": "/api/status",
    }


@app.get("/healthz", tags=["meta"])
def healthz() -> dict:
    return {"ok": True}
