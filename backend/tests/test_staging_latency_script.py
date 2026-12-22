"""The staging live-delivery test's own logic, offline (no staging access)."""
import asyncio
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "deploy"))

import staging_latency_test as lt  # noqa: E402


def test_the_secret_key_is_picked_and_masked_values_are_ignored():
    assert lt.pick_service_key([
        {"name": "anon", "type": "legacy", "api_key": "eyJ.anon"},
        {"name": "service_role", "type": "legacy", "api_key": "eyJ.service"},
    ]) == "eyJ.service"
    assert lt.pick_service_key([
        {"name": "default", "type": "publishable", "api_key": "sb_publishable_x"},
        {"name": "default", "type": "secret", "api_key": "sb_secret_abc"},
        {"name": "service_role", "type": "legacy", "api_key": "eyJ.service"},
    ]) == "sb_secret_abc"
    assert lt.pick_service_key([{"name": "default", "type": "secret", "api_key": "sb_secret_ab····"}]) is None
    assert lt.key_headers("sb_secret_abc") == {"apikey": "sb_secret_abc"}
    assert lt.key_headers("eyJ.service")["Authorization"] == "Bearer eyJ.service"


def test_the_listener_follows_the_app_protocol():
    async def scenario():
        listener = lt.Listener()
        assert listener.handle(json.dumps({"event": "phx_reply", "topic": lt.TOPIC,
                                           "payload": {"status": "ok", "response": {}}}))
        assert listener.status == "joined" and listener.joined.is_set()
        started = 0.0
        listener.handle(json.dumps({"event": "broadcast", "topic": lt.TOPIC, "payload": {
            "event": "opportunities_changed", "payload": {"kind": "insert", "ids": [41, 42], "categories": ["quiz"]}}}))
        listener.handle("not json")
        assert listener.first_after(42, started) is not None and listener.first_after(7, started) is None
        refused = lt.Listener()
        assert not refused.handle(json.dumps({"event": "phx_reply", "topic": lt.TOPIC,
                                              "payload": {"status": "error", "response": {"reason": "Unauthorized"}}}))
        assert refused.status.startswith("refused")

    asyncio.run(scenario())


def test_it_refuses_anything_but_staging(monkeypatch):
    monkeypatch.setenv("DATABASE_URL", "postgresql://postgres.someotherproject:x@host:5432/postgres")
    monkeypatch.setenv("STAGING_URL", f"https://{lt.REF}.supabase.co")
    assert lt.main() == 2
    monkeypatch.setenv("DATABASE_URL", f"postgresql://postgres.{lt.REF}:x@host:5432/postgres")
    monkeypatch.setenv("STAGING_URL", "https://production.supabase.co")
    assert lt.main() == 2
