"""Keep Supabase Realtime ready for database broadcasts.

Supabase stores broadcasts in realtime.messages, partitioned by day. Realtime
creates those partitions only for projects whose WebSocket clients join
channels: on the first join after its start-up, then from a janitor every
few hours for projects connected since its previous run. realtime.send
never creates them. A project nobody connected to (staging, or production
on a quiet night) therefore drops every database broadcast, and private
joins fail with "MissingPartition", because their permission check writes
to the same table. Seen on staging on 2026-12-22.

touch() joins a public, empty channel once with the project's public key:
no data, nothing about any student, just a connection. Run with every
collection, it keeps the partitions in place for the app.
"""
from __future__ import annotations

import asyncio
import json

KEEPALIVE_TOPIC = "realtime:studentsphere-keepalive"


def socket_url(base_url: str, api_key: str) -> str:
    base = base_url.strip().rstrip("/")
    if not base.startswith("https://") or not api_key:
        raise ValueError("needs https://<project>.supabase.co and the project's public key")
    return "wss://" + base[len("https://"):] + f"/realtime/v1/websocket?apikey={api_key}&vsn=1.0.0"


def join_message() -> str:
    return json.dumps({
        "topic": KEEPALIVE_TOPIC, "event": "phx_join", "ref": "1", "join_ref": "1",
        "payload": {"config": {"broadcast": {"self": False, "ack": False},
                               "presence": {"key": ""}, "private": False}},
    })


def read_reply(raw: str) -> str | None:
    """'ok' / 'refused: ...' for the keep-alive join's answer, else None."""
    try:
        message = json.loads(raw)
    except ValueError:
        return None
    if message.get("event") != "phx_reply" or message.get("topic") != KEEPALIVE_TOPIC:
        return None
    payload = message.get("payload") or {}
    return "ok" if payload.get("status") == "ok" else f"refused: {payload.get('response')}"


async def touch(base_url: str, api_key: str, timeout: float = 15.0, settle: float = 3.0) -> str:
    """Join the public channel once. Returns "ok" or why it did not work."""
    import websockets

    try:
        url = socket_url(base_url, api_key)
    except ValueError as exc:
        return f"not configured: {exc}"
    try:
        async with websockets.connect(url, open_timeout=timeout, max_size=2**20) as ws:
            await ws.send(join_message())

            async def answer() -> str:
                async for raw in ws:
                    result = read_reply(raw)
                    if result:
                        return result
                return "closed before answering"

            result = await asyncio.wait_for(answer(), timeout)
            if result == "ok":
                # Stay a moment: Realtime finishes its start-up (migrations,
                # partitions) right after the first join.
                await asyncio.sleep(settle)
            return result
    except asyncio.TimeoutError:
        return "no answer in time"
    except Exception as exc:  # noqa: BLE001 - reported, never raised
        return f"connection failed: {type(exc).__name__}"


def keep_ready(base_url: str, api_key: str) -> str:
    return asyncio.run(touch(base_url, api_key))
