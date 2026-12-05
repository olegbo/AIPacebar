import asyncio
from datetime import UTC, datetime, timedelta
import os
import time
from uuid import uuid4

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient
import httpx
import jwt
import psycopg
from psycopg import sql
from psycopg.conninfo import make_conninfo
import pytest

from pace_sync import APNs, Settings, create_app

WRITER = {"Authorization": "Bearer " + "w" * 32}
READER = {"Authorization": "Bearer " + "r" * 32}
TOKEN = "ab" * 32


@pytest.fixture
def config():
    dsn = os.getenv("PACE_TEST_DATABASE_URL")
    if not dsn:
        pytest.skip("Set PACE_TEST_DATABASE_URL to run the PostgreSQL/Redis integration test")
    schema = "test_" + uuid4().hex
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute(sql.SQL("CREATE SCHEMA {}").format(sql.Identifier(schema)))
        try:
            yield Settings(
                make_conninfo(dsn, options=f"-csearch_path={schema}"),
                os.getenv("PACE_TEST_REDIS_URL", "redis://127.0.0.1:6379/0"),
                "w" * 32, "r" * 32, schema,
            )
        finally:
            conn.execute(sql.SQL("DROP SCHEMA {} CASCADE").format(sql.Identifier(schema)))


class Recorder:
    def __init__(self):
        self.tokens = []

    async def send(self, token):
        self.tokens.append(token)
        return "accepted"

    def wait_for(self, n):
        deadline = time.monotonic() + 3
        while len(self.tokens) < n and time.monotonic() < deadline:
            time.sleep(0.02)
        assert len(self.tokens) == n


def test_snapshot_order_freshness_and_push(config):
    recorder = Recorder()
    now = datetime.now(UTC)
    sample = {
        "used_percent": 61,
        "observed_at": (now - timedelta(minutes=3)).isoformat(),
        "reset_at": (now + timedelta(days=2)).isoformat(),
    }
    with TestClient(create_app(config, recorder)) as client:
        assert client.get("/healthz").json() == {"status": "ok", "apns": True}
        assert client.get("/v1/snapshot").status_code == 401
        assert client.get("/v1/snapshot", headers=WRITER).status_code == 401
        assert client.get("/v1/snapshot", headers=READER).status_code == 404
        assert client.put("/v1/snapshot", json=sample, headers=READER).status_code == 401
        device = f"/v1/widgets/{uuid4()}"
        assert client.put(device, json={"token": TOKEN}, headers=WRITER).status_code == 401
        assert client.put(device, json={"token": "not a token"}, headers=READER).status_code == 422
        assert client.put(device, json={"token": TOKEN}, headers=READER).status_code == 204

        first = client.put("/v1/snapshot", json=sample, headers=WRITER)
        assert first.json() == {"stored": True, "changed": True}
        recorder.wait_for(1)
        assert client.put("/v1/snapshot", json=sample, headers=WRITER).json()["stored"] is False
        second = sample | {"observed_at": (now - timedelta(minutes=2)).isoformat()}
        assert client.put("/v1/snapshot", json=second, headers=WRITER).json() == {
            "stored": True, "changed": False,
        }
        stale = sample | {"used_percent": 18}
        assert client.put("/v1/snapshot", json=stale, headers=WRITER).json()["stored"] is False
        check = client.get("/v1/snapshot", headers=READER)
        assert check.headers["Cache-Control"] == "no-store"
        assert check.json()["used_percent"] == 61
        assert datetime.fromisoformat(check.json()["observed_at"]) == datetime.fromisoformat(second["observed_at"])
        assert client.put(device, json={"token": TOKEN}, headers=READER).status_code == 204
        changed = sample | {"used_percent": 63, "observed_at": now.isoformat()}
        assert client.put("/v1/snapshot", json=changed, headers=WRITER).json()["changed"] is True
        recorder.wait_for(2)
        assert recorder.tokens == [TOKEN, TOKEN]
        wrong_window = changed | {"reset_at": (now - timedelta(minutes=1)).isoformat()}
        assert client.put("/v1/snapshot", json=wrong_window, headers=WRITER).status_code == 422
        assert client.put(device, json={}, headers=READER).status_code == 204


def test_apns_widget_request(tmp_path):
    private_key = ec.generate_private_key(ec.SECP256R1())
    pem = tmp_path / "test-key.pem"
    pem.write_bytes(private_key.private_bytes(serialization.Encoding.PEM,
                                              serialization.PrivateFormat.PKCS8,
                                              serialization.NoEncryption()))
    config = Settings("", "", "", "", "", "TESTTEAM", "TESTKEY", str(pem))
    results = iter([(200, {}), (410, {"reason": "Unregistered"}), (429, {"reason": "TooManyRequests"})])

    def transport(request):
        assert request.url.host == "api.sandbox.push.apple.com"
        assert request.url.path == "/3/device/" + TOKEN
        assert request.headers["apns-push-type"] == "widgets"
        assert request.headers["apns-topic"] == "dev.oleg.aipacebar.phone.push-type.widgets"
        assert request.content == b'{"aps":{"content-changed":true}}'
        assert jwt.decode(request.headers["authorization"].split()[1], private_key.public_key(),
                          algorithms=["ES256"])["iss"] == "TESTTEAM"
        status, content = next(results)
        return httpx.Response(status, json=content)

    async def exercise():
        async with httpx.AsyncClient(transport=httpx.MockTransport(transport)) as client:
            sender = APNs(config, client)
            assert await sender.send(TOKEN) == "accepted"
            assert await sender.send(TOKEN) == "gone"
            assert await sender.send(TOKEN) == "retry"

    asyncio.run(exercise())


def test_preserves_old_codex_and_tracks_provider_freshness_independently(config):
    now = datetime.now(UTC)
    reset = now + timedelta(days=2)
    with psycopg.connect(config.database_url) as conn:
        conn.execute("""
            CREATE TABLE cx_snapshot (
                singleton boolean PRIMARY KEY, used_percent double precision,
                reset_at timestamptz, observed_at timestamptz, revision bigint
            )
        """)
        conn.execute("INSERT INTO cx_snapshot VALUES (true, 46, %s, %s, 3)", (reset, now))
    recorder = Recorder()
    with TestClient(create_app(config, recorder)) as client:
        assert client.get("/v1/snapshots").status_code == 401
        initial = client.get("/v1/snapshots", headers=READER).json()
        assert [(row["provider"], row["used_percent"]) for row in initial] == [("codex", 46)]
        reading = {
            "provider": "claude", "used_percent": 18, "reset_at": reset.isoformat(),
            "observed_at": (now - timedelta(hours=1)).isoformat(),
        }
        assert client.put("/v1/snapshot", json=reading, headers=WRITER).json()["changed"]
        old_claude = reading | {"used_percent": 1, "observed_at": (now - timedelta(hours=2)).isoformat()}
        assert not client.put("/v1/snapshot", json=old_claude, headers=WRITER).json()["stored"]
        result = client.get("/v1/snapshots", headers=READER)
        assert result.headers["Cache-Control"] == "no-store"
        assert [(row["provider"], row["used_percent"]) for row in result.json()] == [("claude", 18), ("codex", 46)]
        assert client.get("/v1/snapshot", headers=READER).json()["used_percent"] == 46
    with TestClient(create_app(config)) as client:
        assert len(client.get("/v1/snapshots", headers=READER).json()) == 2


def test_mac_display_defaults_privacy_persistence_and_push(config):
    settings = {"providers": ["claude"], "start_minute": 420, "end_minute": 1320,
                "workdays": [2, 3, 4, 5, 6], "no_working_time": False, "time_zone": "America/Sao_Paulo"}
    recorder = Recorder()
    device = f"/v1/widgets/{uuid4()}"
    with TestClient(create_app(config, recorder)) as client:
        assert client.get("/v1/view").status_code == 401
        assert client.get("/v1/view", headers=READER).json() == {"readings": [], "display": None}
        assert client.put("/v1/display", headers=READER, json=settings).status_code == 401
        assert client.put("/v1/display", headers=WRITER, json=settings | {"time_zone": "bad/zone"}).status_code == 422
        assert client.put(device, json={"token": TOKEN}, headers=READER).status_code == 204
        assert client.put("/v1/display", headers=WRITER, json=settings).json() == {"changed": True}
        recorder.wait_for(1)
        result = client.get("/v1/view", headers=READER)
        assert result.headers["Cache-Control"] == "no-store"
        assert result.json()["display"]["settings"] == settings
        assert client.put("/v1/display", headers=WRITER, json=settings).json() == {"changed": False}
        assert client.get("/v1/view", headers=READER).json() == result.json()
        assert client.put("/v1/display", headers=WRITER, json=settings | {"providers": []}).json() == {"changed": True}
        recorder.wait_for(2)
    with TestClient(create_app(config)) as client:
        assert client.get("/v1/view", headers=READER).json()["display"]["settings"]["providers"] == []
