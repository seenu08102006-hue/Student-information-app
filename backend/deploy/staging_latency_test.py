"""Controlled end-to-end test of live opportunity delivery on STAGING.

    DATABASE_URL=<staging session pooler>  STAGING_URL=https://<ref>.supabase.co \
    STAGING_KEY=<staging anon key>  SUPABASE_ACCESS_TOKEN=<management token> \
        python backend/deploy/staging_latency_test.py

All on the staging project; it refuses any other database or URL:

1. Creates a temporary test organizer (domain studentsphere-test.example,
   marked test_only, so no student is notified and no "notify me" request is
   used up) and a temporary confirmed student account. The staging service
   key is read at run time from the Management API and never printed.
2. Signs the student in and joins the private Realtime topic
   "opportunities" exactly as the app does.
3. Publishes one clearly labelled "[TEST]" item in each of the nine
   categories through the deployed publisher-webhook Edge Function, then
   extends the hackathon's deadline and cancels it.
4. For every step measures request -> webhook answer, received -> committed
   (server timestamps) and request -> broadcast received by the signed-in
   student (what makes an open app refresh), and checks the item is listed
   in its category for that student (sp_events, as Explore asks).
5. Checks the update kept one row and the cancellation shows as cancelled.

Everything is removed afterwards, even on failure: the items are hidden
first (so open apps drop them), then deleted, with the test organizer and
the test student. Drawing on a phone's screen cannot be measured from CI.
"""
from __future__ import annotations

import asyncio
import hashlib
import hmac
import json
import os
import re
import secrets
import sys
import time
import uuid
from pathlib import Path
from urllib.parse import urlsplit

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(1, str(Path(__file__).resolve().parent.parent))  # backend/, for app.services
from ai_staging import CA_FILE, REF  # noqa: E402

TEST_DOMAIN = "studentsphere-test.example"
CATEGORIES = ("hackathon", "quiz", "contest", "internship", "scholarship",
              "research", "workshop", "conference", "news")
OPPORTUNITIES = set(CATEGORIES) - {"research", "news"}
MANAGEMENT = "https://api.supabase.com/v1"
TOPIC = "realtime:opportunities"
BROADCAST_WAIT = 10.0


def sign(secret: str, body: str, t: int) -> str:
    mac = hmac.new(secret.encode(), f"{t}.{body}".encode(), hashlib.sha256).hexdigest()
    return f"t={t},v1={mac}"


def key_headers(key: str) -> dict[str, str]:
    """A legacy JWT key also goes in Authorization; a new sb_secret key
    only in apikey."""
    headers = {"apikey": key}
    if key.startswith("eyJ"):
        headers["Authorization"] = f"Bearer {key}"
    return headers


def pick_service_key(keys: list[dict]) -> str | None:
    """The secret (server) key from the Management API's key list."""
    for wanted in (lambda k: k.get("type") == "secret", lambda k: k.get("name") == "service_role"):
        for key in keys:
            value = str(key.get("api_key") or "")
            # A masked key ("sb_secret_ab••••") is not usable: real keys hold
            # only these characters.
            if wanted(key) and len(value) > 20 and ".." not in value and re.fullmatch(r"[A-Za-z0-9._-]+", value):
                return value
    return None


async def with_retries(send, attempts: int = 4, pause: float = 3.0):
    """Send a request, retrying network errors and 5xx answers (the
    Management API answered 502 once on 2026-12-22); other errors raise."""
    for attempt in range(1, attempts + 1):
        try:
            response = await send()
            if response.status_code < 500 or attempt == attempts:
                response.raise_for_status()
                return response
        except httpx.TransportError:
            if attempt == attempts:
                raise
        await asyncio.sleep(pause * attempt)
    raise RuntimeError("unreachable")


class Listener:
    """The app's Realtime subscription, recording when each broadcast arrives."""

    def __init__(self) -> None:
        self.arrivals: list[tuple[float, str, set[int]]] = []
        self.joined = asyncio.Event()
        self.refused = asyncio.Event()
        self.refusals: list[str] = []
        self.last_refusal = ""
        self.join_ref = "1"
        self.status = "not joined"

    def first_after(self, event_id: int, started: float) -> float | None:
        for at, _kind, ids in self.arrivals:
            if at >= started and event_id in ids:
                return at
        return None

    def handle(self, raw: str) -> bool:
        """Returns False when the channel was refused or closed."""
        try:
            message = json.loads(raw)
        except ValueError:
            return True
        event, payload = message.get("event"), message.get("payload") or {}
        if event == "phx_reply" and message.get("topic") == TOPIC and not self.joined.is_set():
            if str(message.get("ref")) != self.join_ref:
                return True
            if payload.get("status") == "ok":
                self.status = "joined"
                self.joined.set()
            else:
                # The run loop answers as the app does (warm up, join again).
                self.last_refusal = str(payload.get("response"))
                self.refused.set()
            return True
        if event == "broadcast" and payload.get("event") == "opportunities_changed":
            body = payload.get("payload") or {}
            ids = {int(i) for i in body.get("ids") or [] if str(i).isdigit()}
            self.arrivals.append((time.perf_counter(), str(body.get("kind")), ids))
        elif event in ("phx_error", "phx_close") and message.get("topic") == TOPIC:
            self.status = f"channel {event}"
            self.joined.set()
            return False
        return True

    async def run(self, url: str, token: str, attempts: int = 4, pause: float = 5.0) -> None:
        """Joins like the app, including its answer to a refused join: after
        "MissingPartition", join the public keep-alive channel, then retry."""
        import websockets

        from app.services.realtime_keepalive import join_message

        try:
            async with websockets.connect(url, open_timeout=15, max_size=2**20) as ws:
                async def join(ref: int) -> None:
                    self.join_ref = str(ref)
                    await ws.send(json.dumps({
                        "topic": TOPIC, "event": "phx_join", "ref": str(ref), "join_ref": str(ref),
                        "payload": {
                            "config": {"broadcast": {"self": False, "ack": False},
                                       "presence": {"key": ""}, "private": True},
                            "access_token": token,
                        },
                    }))

                async def retry_after_refusal() -> None:
                    for attempt in range(2, attempts + 1):
                        await self.refused.wait()
                        self.refused.clear()
                        self.refusals.append(self.last_refusal)
                        if "MissingPartition" in self.last_refusal:
                            await ws.send(join_message())
                        await asyncio.sleep(pause)
                        await join(100 + attempt)
                    await self.refused.wait()
                    self.refusals.append(self.last_refusal)
                    self.status = f"refused {attempts} times: {self.last_refusal}"
                    self.joined.set()

                await join(1)
                retrying = asyncio.create_task(retry_after_refusal())

                async def heartbeat() -> None:
                    ref = 1
                    while True:
                        await asyncio.sleep(25)
                        ref += 1
                        await ws.send(json.dumps({"topic": "phoenix", "event": "heartbeat",
                                                  "payload": {}, "ref": str(ref)}))

                beat = asyncio.create_task(heartbeat())
                try:
                    async for raw in ws:
                        if not self.handle(raw):
                            return
                finally:
                    beat.cancel()
                    retrying.cancel()
        except Exception as exc:  # noqa: BLE001 - reported, not raised
            self.status = f"connection failed: {type(exc).__name__}"
            self.joined.set()


async def run(db, base: str, anon: str, management_token: str, rows: list[str]) -> bool:
    publisher = str(uuid.uuid4())
    secret = secrets.token_hex(32)
    run_id = f"lat{secrets.token_hex(4)}"
    source = "publisher_" + publisher.replace("-", "")[:12]
    endpoint = f"{base}/functions/v1/publisher-webhook"
    ok = True
    user_id = None
    service_key = None

    def sql(query: str, params=()):
        cursor = db.execute(query, params)
        return cursor.fetchone() if cursor.description else None

    async def q(query: str, params=()):
        # In a thread: a blocking query must not delay when broadcasts are timed.
        return await asyncio.to_thread(sql, query, params)

    async with httpx.AsyncClient(timeout=30) as http:
        await q("insert into public.sp_publishers (id, name, website_url, verified_domains, signing_secret, "
                "verified_at, test_only) values (%s, 'StudentSphere staging test organizer', %s, %s, %s, now(), true)",
                (publisher, f"https://{TEST_DOMAIN}", [TEST_DOMAIN], secret))
        listener = Listener()
        listening = None
        try:
            # ---- Realtime's message partitions, before and after a keep-alive --
            from app.services.realtime_keepalive import socket_url, touch

            def partitions() -> str:
                try:
                    found = sql("select string_agg(c.relname, ', ' order by c.relname) from pg_inherits i "
                                "join pg_class c on c.oid = i.inhrelid "
                                "where i.inhparent = 'realtime.messages'::regclass")
                    return found[0] if found and found[0] else "none"
                except Exception as exc:  # noqa: BLE001
                    return f"not readable ({type(exc).__name__})"

            before = await asyncio.to_thread(partitions)
            warmed = await touch(base, anon)
            after = await asyncio.to_thread(partitions)
            rows.append(f"| setup | message partitions before: {before}; keep-alive join: {warmed}; "
                        f"after: {after} | | | |")

            # ---- a temporary signed-in student --------------------------------
            token = None
            try:
                listed = await with_retries(lambda: http.get(
                    f"{MANAGEMENT}/projects/{REF}/api-keys", params={"reveal": "true"},
                    headers={"Authorization": f"Bearer {management_token}"}))
                service_key = pick_service_key(listed.json())
                if service_key and os.environ.get("GITHUB_ACTIONS"):
                    print(f"::add-mask::{service_key}")
                if not service_key:
                    raise RuntimeError("no secret key in the Management API answer")
                email = f"studentsphere-latency-{run_id}@example.com"
                password = secrets.token_urlsafe(24)
                made = await with_retries(lambda: http.post(
                    f"{base}/auth/v1/admin/users", headers=key_headers(service_key),
                    json={"email": email, "password": password, "email_confirm": True,
                          "user_metadata": {"name": "Staging latency test"}}), attempts=2)
                user_id = made.json()["id"]
                session = await with_retries(lambda: http.post(
                    f"{base}/auth/v1/token", params={"grant_type": "password"},
                    headers={"apikey": anon}, json={"email": email, "password": password}))
                token = session.json()["access_token"]
            except Exception as exc:  # noqa: BLE001
                first_line = (str(exc).splitlines() or [""])[0][:120]
                rows.append(f"| setup | FAILED: test student not available ({type(exc).__name__}: "
                            f"{first_line}); broadcasts not measured | | | |")
                ok = False
            if token:
                listening = asyncio.create_task(listener.run(socket_url(base, anon), token))
                try:
                    await asyncio.wait_for(listener.joined.wait(), 40)
                except asyncio.TimeoutError:
                    listener.status = "no answer to join"
                if listener.refusals:
                    rows.append(f"| setup | private join refused {len(listener.refusals)} time(s) first: "
                                f"{listener.refusals[0][:160]} | | | |")
                if listener.status != "joined":
                    rows.append(f"| setup | FAILED: Realtime channel {listener.status} | | | |")
                    ok = False

            # ---- publish one item per category, then extend and cancel -------
            steps = []
            for category in CATEGORIES:
                item = {
                    "action": "publish", "external_id": f"{run_id}-{category}", "category": category,
                    "title": f"[TEST] StudentSphere latency check {run_id} {category}",
                    "url": f"https://{TEST_DOMAIN}/{category}", "domains": ["ai"], "mode": "online",
                    "summary": "Automated staging test item; removed within a minute.",
                }
                if category in OPPORTUNITIES:
                    item["deadline"] = "2030-01-10T12:00:00Z"
                steps.append((f"publish {category}", category, item))
            hackathon = {"external_id": f"{run_id}-hackathon", "category": "hackathon",
                         "title": f"[TEST] StudentSphere latency check {run_id} hackathon",
                         "url": f"https://{TEST_DOMAIN}/hackathon"}
            steps.append(("extend deadline", "hackathon",
                          {**hackathon, "action": "update", "deadline": "2030-02-10T12:00:00Z"}))
            steps.append(("cancel", "hackathon", {"action": "cancel", "external_id": f"{run_id}-hackathon"}))

            hackathon_ids = set()
            for label, category, payload in steps:
                payload = {"delivery_id": f"{run_id}-{label.replace(' ', '-')}", **payload}
                body = json.dumps(payload)
                headers = {"Content-Type": "application/json", "X-StudentSphere-Publisher": publisher,
                           "X-StudentSphere-Signature": sign(secret, body, int(time.time()))}
                started = time.perf_counter()
                try:
                    answer = await http.post(endpoint, content=body, headers=headers)
                    status, data = answer.status_code, (answer.json() if answer.content else {})
                except Exception as exc:  # noqa: BLE001
                    status, data = 0, {"error": type(exc).__name__}
                answered = (time.perf_counter() - started) * 1000
                if status != 200:
                    rows.append(f"| {label} | FAILED: HTTP {status} {str(data.get('error', ''))[:120]} | | | |")
                    ok = False
                    continue
                event_id = int(data.get("event_id") or 0)
                if category == "hackathon":
                    hackathon_ids.add(event_id)
                arrived = None
                if listener.status == "joined":
                    wait_until = time.perf_counter() + BROADCAST_WAIT
                    while arrived is None and time.perf_counter() < wait_until:
                        arrived = listener.first_after(event_id, started)
                        if arrived is None:
                            await asyncio.sleep(0.01)
                    if arrived is None:
                        ok = False
                rec = await q("select round(extract(epoch from committed_at - received_at) * 1000) "
                              "from public.sp_publisher_deliveries where publisher_id = %s and delivery_id = %s",
                              (publisher, payload["delivery_id"]))
                listed = "n/a"
                if token and label.startswith("publish"):
                    found = await http.post(f"{base}/rest/v1/rpc/sp_events",
                                            headers={"apikey": anon, "Authorization": f"Bearer {token}"},
                                            json={"p_q": run_id, "p_category": category, "p_page": 1,
                                                  "p_page_size": 20})
                    items = found.json().get("items", []) if found.status_code == 200 else []
                    listed = "yes" if any(int(i.get("id", 0)) == event_id for i in items) else "NO"
                    if listed == "NO":
                        ok = False
                broadcast = ("not received" if arrived is None and listener.status == "joined"
                             else "not measured" if arrived is None
                             else f"{round((arrived - started) * 1000)} ms")
                commit = f"{int(rec[0])} ms" if rec and rec[0] is not None else "n/a"
                rows.append(f"| {label} | {round(answered)} ms | {commit} | {broadcast} | {listed} |")
                if label == "cancel" and data.get("status") != "cancelled":
                    rows.append(f"| check | FAILED: status {data.get('status')} | | | |")
                    ok = False
            if listener.status == "joined" and not listener.arrivals:
                # Nothing arrived at all: did the database send anything?
                try:
                    sent = await q("select count(*) from realtime.messages where topic = 'opportunities' "
                                   "and inserted_at > now() - interval '10 minutes'")
                    rows.append(f"| diagnosis | broadcasts stored for the topic in 10 min: {sent[0]} | | | |")
                except Exception as exc:  # noqa: BLE001
                    rows.append(f"| diagnosis | realtime.messages not readable: {type(exc).__name__} | | | |")
            if len(hackathon_ids) == 1:
                rows.append("| check | the hackathon kept one row through update and cancel | | | |")
            else:
                rows.append(f"| check | FAILED: hackathon used {len(hackathon_ids)} rows, expected 1 | | | |")
                ok = False
        finally:
            # Hide first, so open apps drop the items, then delete everything.
            await q("update public.events set active = false where source = %s returning 1", (source,))
            await asyncio.sleep(1)
            await q("delete from public.events where source = %s returning 1", (source,))
            await q("delete from public.sp_publishers where id = %s returning 1", (publisher,))
            if user_id and service_key:
                try:
                    gone = await http.delete(f"{base}/auth/v1/admin/users/{user_id}",
                                             headers=key_headers(service_key))
                    if gone.status_code >= 300:
                        rows.append(f"| cleanup | test student not deleted: HTTP {gone.status_code} | | | |")
                except Exception as exc:  # noqa: BLE001
                    rows.append(f"| cleanup | test student not deleted: {type(exc).__name__} | | | |")
            if listening:
                listening.cancel()
    return ok


def main() -> int:
    import psycopg

    url = os.environ.get("DATABASE_URL", "")
    base = os.environ.get("STAGING_URL", "").rstrip("/")
    anon = os.environ.get("STAGING_KEY", "")
    management_token = os.environ.get("SUPABASE_ACCESS_TOKEN", "")
    if urlsplit(url).username != f"postgres.{REF}" or urlsplit(base).hostname != f"{REF}.supabase.co":
        print("Refusing: this test only runs against the staging project.")
        return 2
    rows: list[str] = []
    with psycopg.connect(url, sslmode="verify-full", sslrootcert=str(CA_FILE), autocommit=True) as db:
        ok = asyncio.run(run(db, base, anon, management_token, rows))

    report = [
        "### Live delivery on staging (organizer publishing, nine categories)",
        "",
        "| Step | Request to answer | Received to committed | Request to broadcast at a signed-in student | Listed in its category |",
        "|---|---|---|---|---|",
        *rows,
        "",
        "Broadcast times are measured by a student session subscribed exactly as the app is; "
        "drawing on a phone's screen comes after that and is not measured from CI.",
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
