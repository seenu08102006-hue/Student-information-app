"""Controlled end-to-end test of the organizer publishing path on STAGING.

    DATABASE_URL=<staging session pooler>  STAGING_URL=https://<ref>.supabase.co \
        python backend/deploy/staging_latency_test.py

Creates a temporary test organization (domain studentsphere-test.example),
publishes a clearly labelled "[TEST]" hackathon through the deployed
publisher-webhook Edge Function, extends its deadline, cancels it, and
measures each step from server timestamps:

  request sent -> webhook answered       (network + function)
  webhook received -> database committed  (validation + write)
  committed -> Realtime broadcast row     (from realtime.messages, if readable)

It checks the update kept the same row (no duplicate) and the cancellation
set status "cancelled". All test rows are deleted at the end, even on
failure. It never touches production: it refuses any database that is not
the staging project. Display time on a phone cannot be measured from CI and
is not reported.
"""
from __future__ import annotations

import hashlib
import hmac
import json
import os
import sys
import time
import uuid
from pathlib import Path
from urllib.parse import urlsplit
from urllib.request import Request, urlopen

sys.path.insert(0, str(Path(__file__).resolve().parent))
from ai_staging import CA_FILE, REF  # noqa: E402

TEST_DOMAIN = "studentsphere-test.example"


def sign(secret: str, body: str, t: int) -> str:
    mac = hmac.new(secret.encode(), f"{t}.{body}".encode(), hashlib.sha256).hexdigest()
    return f"t={t},v1={mac}"


def post(url: str, publisher: str, secret: str, payload: dict) -> tuple[int, dict, float]:
    body = json.dumps(payload)
    req = Request(url, data=body.encode(), method="POST", headers={
        "Content-Type": "application/json",
        "X-StudentSphere-Publisher": publisher,
        "X-StudentSphere-Signature": sign(secret, body, int(time.time())),
    })
    started = time.perf_counter()
    try:
        with urlopen(req, timeout=30) as res:
            status, data = res.status, json.loads(res.read() or b"{}")
    except Exception as exc:  # urllib raises for 4xx/5xx
        status = getattr(exc, "code", 0)
        try:
            data = json.loads(exc.read())  # type: ignore[attr-defined]
        except Exception:
            data = {"error": type(exc).__name__}
    return status, data, (time.perf_counter() - started) * 1000


def main() -> int:
    import psycopg

    url = os.environ.get("DATABASE_URL", "")
    base = os.environ.get("STAGING_URL", "").rstrip("/")
    if urlsplit(url).username != f"postgres.{REF}" or REF not in base:
        print("Refusing: this test only runs against the staging project.")
        return 2
    endpoint = f"{base}/functions/v1/publisher-webhook"
    publisher = str(uuid.uuid4())
    secret = uuid.uuid4().hex + uuid.uuid4().hex
    external = f"latency-{int(time.time())}"
    rows: list[str] = []
    ok = True

    with psycopg.connect(url, sslmode="verify-full", sslrootcert=str(CA_FILE), autocommit=True) as db:
        db.execute(
            "insert into public.sp_publishers (id, name, website_url, verified_domains, signing_secret, verified_at) "
            "values (%s, 'StudentSphere staging test organizer', %s, %s, %s, now())",
            (publisher, f"https://{TEST_DOMAIN}", [TEST_DOMAIN], secret),
        )
        try:
            steps = [
                ("publish", {"action": "publish", "title": "[TEST] StudentSphere latency check hackathon",
                             "category": "hackathon", "url": f"https://{TEST_DOMAIN}/hack",
                             "deadline": "2030-01-10T12:00:00Z", "domains": ["ai"], "mode": "online"}),
                ("deadline extended", {"action": "update", "title": "[TEST] StudentSphere latency check hackathon",
                                       "category": "hackathon", "url": f"https://{TEST_DOMAIN}/hack",
                                       "deadline": "2030-02-10T12:00:00Z"}),
                ("cancel", {"action": "cancel"}),
            ]
            event_ids = set()
            for label, fields in steps:
                payload = {"delivery_id": f"{external}-{label.split()[0]}", "external_id": external, **fields}
                sent_at = time.time()
                status, data, round_trip = post(endpoint, publisher, secret, payload)
                if status != 200:
                    rows.append(f"| {label} | FAILED: HTTP {status} {data.get('error', '')} | | |")
                    # Same call straight to the database, to show its own message.
                    try:
                        from psycopg.types.json import Jsonb
                        db.execute(
                            "select public.sp_publisher_publish(%s, %s, %s, now())",
                            (publisher, payload["delivery_id"] + "-direct", Jsonb(payload)),
                        )
                        rows.append("| diagnosis | the direct database call succeeded | | |")
                    except Exception as exc:  # noqa: BLE001 - our own error text
                        first = str(exc).splitlines()[0][:200]
                        rows.append(f"| diagnosis | {type(exc).__name__}: {first} | | |")
                    try:
                        grant = db.execute(
                            "select has_function_privilege('service_role', "
                            "'public.sp_publisher_publish(uuid, text, jsonb, timestamptz)', 'execute')"
                        ).fetchone()[0]
                        rows.append(f"| diagnosis | service_role may execute publish: {grant} | | |")
                    except Exception:  # noqa: BLE001
                        pass
                    ok = False
                    break
                event_ids.add(data.get("event_id"))
                commit_ms, broadcast_ms = None, None
                rec = db.execute(
                    "select extract(epoch from committed_at - received_at) * 1000, committed_at "
                    "from public.sp_publisher_deliveries where publisher_id = %s and delivery_id = %s",
                    (publisher, payload["delivery_id"]),
                ).fetchone()
                if rec:
                    commit_ms = round(float(rec[0]))
                    try:
                        msg = db.execute(
                            "select extract(epoch from min(inserted_at) - %s) * 1000 from realtime.messages "
                            "where topic = 'opportunities' and inserted_at >= %s - interval '5 seconds' "
                            "and payload::text like %s",
                            (rec[1], rec[1], f"%{data.get('event_id')}%"),
                        ).fetchone()
                        broadcast_ms = None if msg[0] is None else max(0, round(float(msg[0])))
                    except Exception:
                        broadcast_ms = None
                rows.append(
                    f"| {label} | {round(round_trip)} ms | {commit_ms if commit_ms is not None else 'n/a'} ms | "
                    f"{broadcast_ms if broadcast_ms is not None else 'not readable'} {'ms' if broadcast_ms is not None else ''} |"
                )
                if label == "cancel" and data.get("status") != "cancelled":
                    rows.append(f"| check | FAILED: status {data.get('status')} | | |")
                    ok = False
                _ = sent_at
            if ok and len(event_ids) != 1:
                rows.append(f"| check | FAILED: {len(event_ids)} rows, expected 1 | | |")
                ok = False
            elif ok:
                rows.append("| check | same row updated, no duplicate, status cancelled | | |")
        finally:
            src = "publisher_" + publisher.replace("-", "")[:12]
            db.execute("delete from public.events where source = %s", (src,))
            db.execute("delete from public.sp_publishers where id = %s", (publisher,))

    report = [
        "### Organizer publishing latency (staging)",
        "",
        "| Step | Request to answer | Received to committed | Committed to broadcast |",
        "|---|---|---|---|",
        *rows,
        "",
        "Phone display time is not measured from CI.",
    ]
    text = "\n".join(report)
    print(text)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as fh:
            fh.write(text + "\n")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
