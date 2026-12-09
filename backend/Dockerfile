# StudentPulse API image.
#   docker build -t studentpulse-api backend
FROM python:3.12-slim

# No .pyc files, unbuffered logs (so `docker logs` is live).
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

# Run as an ordinary user: a bug in the app must not be root in the container.
RUN useradd --create-home --uid 10001 studentpulse \
    && mkdir -p /app /data \
    && chown studentpulse:studentpulse /app /data
WORKDIR /app

# Dependencies first so rebuilding after a code change reuses this layer.
COPY requirements.txt .
RUN pip install -r requirements.txt

COPY --chown=studentpulse:studentpulse . .
USER studentpulse

# Uploaded state (SQLite fallback, signing secret) lives here, not in the image.
ENV STUDENTPULSE_DATA_DIR=/data
VOLUME ["/data"]
EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=4)"

# The app creates or upgrades its tables itself on start (Alembic migrations).
# --proxy-headers: trust X-Forwarded-* from the reverse proxy in front of it.
# Hosts such as Render say which port to use in $PORT; locally it stays 8000.
CMD ["sh", "-c", "exec uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8000} --proxy-headers --forwarded-allow-ips=*"]
