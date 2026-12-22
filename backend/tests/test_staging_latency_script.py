"""The staging live-delivery test's own logic, offline (no staging access)."""
import asyncio
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "deploy"))

import staging_latency_test as lt  # noqa: E402


def test_the_secret_key_is_picked_and_masked_values_are_ignored():
    jwt = "eyJhbGciOiJIUzI1NiJ9.sample-service.signature"
    secret = "sb_secret_SampleSampleSample123"
    assert lt.pick_service_key([
        {"name": "anon", "type": "legacy", "api_key": "eyJhbGciOiJIUzI1NiJ9.sample-anon.signature"},
        {"name": "service_role", "type": "legacy", "api_key": jwt},
    ]) == jwt
    assert lt.pick_service_key([
        {"name": "default", "type": "publishable", "api_key": "sb_publishable_SampleSample1"},
        {"name": "default", "type": "secret", "api_key": secret},
        {"name": "service_role", "type": "legacy", "api_key": jwt},
    ]) == secret
    for masked in ("sb_secret_Sample····", "sb_secret_Sample••••••••", "sb_secret_SampleSampleSample..."):
        assert lt.pick_service_key([{"name": "default", "type": "secret", "api_key": masked}]) is None
    assert lt.key_headers(secret) == {"apikey": secret}
    assert lt.key_headers(jwt)["Authorization"] == f"Bearer {jwt}"


def test_the_listener_follows_the_app_protocol():
    async def scenario():
        listener = lt.Listener()
        assert listener.handle(json.dumps({"event": "phx_reply", "topic": lt.TOPIC, "ref": "9",
                                           "payload": {"status": "ok", "response": {}}}))
        assert not listener.joined.is_set()  # an answer to something else
        assert listener.handle(json.dumps({"event": "phx_reply", "topic": lt.TOPIC, "ref": "1",
                                           "payload": {"status": "ok", "response": {}}}))
        assert listener.status == "joined" and listener.joined.is_set()
        started = 0.0
        listener.handle(json.dumps({"event": "broadcast", "topic": lt.TOPIC, "payload": {
            "event": "opportunities_changed", "payload": {"kind": "insert", "ids": [41, 42], "categories": ["quiz"]}}}))
        listener.handle("not json")
        assert listener.first_after(42, started) is not None and listener.first_after(7, started) is None
        refused = lt.Listener()
        assert refused.handle(json.dumps({"event": "phx_reply", "topic": lt.TOPIC, "ref": "1",
                                          "payload": {"status": "error", "response": {"reason": "MissingPartition: x"}}}))
        assert refused.refused.is_set() and "MissingPartition" in refused.last_refusal
        assert not refused.joined.is_set()  # the run loop warms up and joins again

    asyncio.run(scenario())


def test_it_refuses_anything_but_staging(monkeypatch):
    monkeypatch.setenv("DATABASE_URL", "postgresql://postgres.someotherproject:x@host:5432/postgres")
    monkeypatch.setenv("STAGING_URL", f"https://{lt.REF}.supabase.co")
    assert lt.main() == 2
    monkeypatch.setenv("DATABASE_URL", f"postgresql://postgres.{lt.REF}:x@host:5432/postgres")
    monkeypatch.setenv("STAGING_URL", "https://production.supabase.co")
    assert lt.main() == 2


def test_keepalive_messages():
    from app.services import realtime_keepalive as ka

    assert ka.socket_url("https://abc.supabase.co/", "sb_publishable_x") == (
        "wss://abc.supabase.co/realtime/v1/websocket?apikey=sb_publishable_x&vsn=1.0.0")
    join = json.loads(ka.join_message())
    assert join["topic"] == ka.KEEPALIVE_TOPIC and join["payload"]["config"]["private"] is False
    assert "access_token" not in join["payload"]
    ok = json.dumps({"event": "phx_reply", "topic": ka.KEEPALIVE_TOPIC, "payload": {"status": "ok"}})
    no = json.dumps({"event": "phx_reply", "topic": ka.KEEPALIVE_TOPIC,
                     "payload": {"status": "error", "response": {"reason": "PrivateOnly"}}})
    assert ka.read_reply(ok) == "ok" and ka.read_reply(no).startswith("refused")
    assert ka.read_reply("junk") is None and ka.read_reply(json.dumps({"event": "presence_state"})) is None
    assert asyncio.run(ka.touch("http://insecure", "k")).startswith("not configured")
    assert asyncio.run(ka.touch("https://abc.supabase.co", "")).startswith("not configured")


def test_keepalive_command_never_fails_collection(monkeypatch, capsys):
    from app import cli

    monkeypatch.delenv("SUPABASE_URL", raising=False)
    monkeypatch.delenv("SUPABASE_ANON_KEY", raising=False)
    assert cli.main(["realtime-keepalive"]) == 0
    assert "not configured" in capsys.readouterr().out


def test_listener_warms_up_and_joins_again_against_a_local_server():
    import websockets

    from app.services.realtime_keepalive import KEEPALIVE_TOPIC

    seen = []

    async def server(ws):
        private_joins = 0
        async for raw in ws:
            msg = json.loads(raw)
            seen.append((msg["topic"], msg["event"]))
            if msg["event"] != "phx_join":
                continue
            if msg["topic"] == KEEPALIVE_TOPIC:
                await ws.send(json.dumps({"topic": KEEPALIVE_TOPIC, "event": "phx_reply", "ref": msg["ref"],
                                          "payload": {"status": "ok", "response": {}}}))
                continue
            private_joins += 1
            if private_joins == 1:
                await ws.send(json.dumps({"topic": lt.TOPIC, "event": "phx_reply", "ref": msg["ref"], "payload": {
                    "status": "error", "response": {"reason": "MissingPartition: Realtime was unable to find it"}}}))
            else:
                await ws.send(json.dumps({"topic": lt.TOPIC, "event": "phx_reply", "ref": msg["ref"],
                                          "payload": {"status": "ok", "response": {}}}))
                await ws.send(json.dumps({"topic": lt.TOPIC, "event": "broadcast", "payload": {
                    "event": "opportunities_changed", "payload": {"kind": "insert", "ids": [5]}}}))

    async def scenario():
        async with websockets.serve(server, "127.0.0.1", 0) as srv:
            port = srv.sockets[0].getsockname()[1]
            listener = lt.Listener()
            task = asyncio.create_task(listener.run(f"ws://127.0.0.1:{port}", "jwt", pause=0.05))
            await asyncio.wait_for(listener.joined.wait(), 5)
            await asyncio.sleep(0.1)
            task.cancel()
            return listener

    listener = asyncio.run(scenario())
    assert listener.status == "joined" and len(listener.refusals) == 1
    assert listener.first_after(5, 0.0) is not None
    assert seen == [(lt.TOPIC, "phx_join"), (KEEPALIVE_TOPIC, "phx_join"), (lt.TOPIC, "phx_join")]


def test_requests_are_retried_on_server_errors_only():
    import httpx

    calls = []

    def responder(codes):
        async def send():
            code = codes[len(calls)]
            calls.append(code)
            return httpx.Response(code, request=httpx.Request("GET", "https://api.example/x"))
        return send

    assert asyncio.run(lt.with_retries(responder([502, 503, 200]), pause=0)).status_code == 200
    calls.clear()
    try:
        asyncio.run(lt.with_retries(responder([401, 200]), pause=0))
        raise AssertionError("a 401 must not be retried")
    except httpx.HTTPStatusError:
        assert calls == [401]
    calls.clear()
    try:
        asyncio.run(lt.with_retries(responder([502, 502]), attempts=2, pause=0))
        raise AssertionError("gives up after the last attempt")
    except httpx.HTTPStatusError:
        assert calls == [502, 502]
