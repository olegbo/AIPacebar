from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta

from fastapi.testclient import TestClient
import psycopg

from cloud import create_app, digest
from test_sync import Recorder, config

TOKEN_A = "ab" * 32
TOKEN_B = "cd" * 32


def auth(key):
    return {"Authorization": f"Bearer {key}"}


def account(client):
    result = client.post("/v1/cloud/accounts")
    assert result.status_code == 201
    assert result.headers["Cache-Control"] == "no-store"
    return auth(result.json()["writer_key"])


def code(client, writer):
    result = client.post("/v1/pairing/start", headers=writer)
    assert result.status_code == 201
    assert result.json()["expires_in"] == 300
    return result.json()["code"]


def pair(client, writer):
    issued = code(client, writer)
    result = client.post("/v1/pairing/redeem", json={"code": issued})
    assert result.status_code == 201
    assert client.post("/v1/pairing/redeem", json={"code": issued}).status_code == 401
    return auth(result.json()["reader_key"]), f"/v1/widgets/{result.json()['installation']}"


def test_cloud_isolates_readings_settings_and_push(config):
    now = datetime.now(UTC)
    sample = {"provider": "claude", "used_percent": 31, "observed_at": now.isoformat(),
              "reset_at": (now + timedelta(days=2)).isoformat()}
    settings = {"providers": ["claude"], "workdays": [2, 3], "start_minute": 480, "end_minute": 960,
                "time_zone": "America/Sao_Paulo"}
    recorder = Recorder()
    with TestClient(create_app(config, recorder)) as client:
        assert client.get("/healthz").json() == {"status": "ok", "apns": True, "mode": "cloud"}
        assert client.get("/openapi.json").status_code == 404
        a, b = account(client), account(client)
        ar, adev = pair(client, a)
        br, bdev = pair(client, b)
        assert client.get("/v1/view").status_code == 401
        assert client.get("/v1/view", headers=a).status_code == 401
        assert client.put("/v1/snapshot", headers=ar, json=sample).status_code == 401
        assert client.put(adev, headers=b, json={"token": TOKEN_B}).status_code == 401
        assert client.put(adev, headers=br, json={"token": TOKEN_B}).status_code == 404
        assert client.put(adev, headers=ar, json={"token": TOKEN_A}).status_code == 204
        assert client.put(bdev, headers=br, json={"token": TOKEN_B}).status_code == 204
        assert client.put("/v1/snapshot", headers=a, json=sample).json() == {"stored": True, "changed": True}
        recorder.wait_for(1)
        assert recorder.tokens == [TOKEN_A]
        assert client.put("/v1/snapshot", headers=a, json=sample).json() == {"stored": False, "changed": False}
        assert client.put("/v1/display", headers=a, json=settings).json() == {"changed": True}
        recorder.wait_for(2)
        assert recorder.tokens == [TOKEN_A, TOKEN_A]
        assert client.put("/v1/snapshot", headers=b, json=sample | {"used_percent": 67}).status_code == 200
        recorder.wait_for(3)
        assert recorder.tokens == [TOKEN_A, TOKEN_A, TOKEN_B]
        ar_data = client.get("/v1/view", headers=ar).json()
        br_data = client.get("/v1/view", headers=br).json()
        assert ar_data["display"]["settings"]["workdays"] == [2, 3]
        assert br_data["display"] is None
        assert ar_data["readings"][0]["used_percent"] == 31
        assert br_data["readings"][0]["used_percent"] == 67
        assert client.delete("/v1/cloud/account", headers=ar).status_code == 401
        assert client.delete("/v1/pairing/phones", headers=a).status_code == 204
        assert client.get("/v1/view", headers=ar).status_code == 401
        assert client.get("/v1/view", headers=br).status_code == 200
        assert client.delete("/v1/cloud/account", headers=b).status_code == 204
        assert client.get("/v1/view", headers=br).status_code == 401
        assert client.post("/v1/pairing/start", headers=b).status_code == 401


def test_pairing_replacement_expiry_race_and_closed_enrollment(config):
    with TestClient(create_app(config, enrollment_key="invite-only")) as client:
        assert client.post("/v1/cloud/accounts").status_code == 401
        first = client.post("/v1/cloud/accounts", headers=auth("invite-only"))
        assert first.status_code == 201
        writer = auth(first.json()["writer_key"])
        old, fresh = code(client, writer), code(client, writer)
        assert client.post("/v1/pairing/redeem", json={"code": old}).status_code == 401
        with psycopg.connect(config.database_url) as conn:
            conn.execute("UPDATE cloud_pairs SET expires_at=now()-interval '1 second'")
        assert client.post("/v1/pairing/redeem", json={"code": fresh}).status_code == 401
        fresh = code(client, writer)
        with ThreadPoolExecutor(max_workers=2) as threads:
            results = threads.map(lambda _: client.post("/v1/pairing/redeem", json={"code": fresh}).status_code, range(2))
            assert sorted(results) == [201, 401]


def test_imported_legacy_reader_is_read_only_and_device_bound(config):
    legacy = auth("l" * 43)
    with TestClient(create_app(config)) as client:
        writer = account(client)
        current, device = pair(client, writer)
        _, other_device = pair(client, account(client))
        assert client.get("/v1/view", headers=legacy).status_code == 401
        with psycopg.connect(config.database_url) as conn:
            conn.execute("UPDATE cloud_phones SET reader_digest=%s WHERE id=%s",
                         (digest("l" * 43), device.rsplit("/", 1)[1]))
        assert client.get("/v1/view", headers=legacy).status_code == 200
        assert client.get("/v1/view", headers=current).status_code == 401
        assert client.post("/v1/pairing/start", headers=legacy).status_code == 401
        assert client.put(other_device, headers=legacy, json={"token": TOKEN_A}).status_code == 404
        assert client.put(device, headers=legacy, json={"token": TOKEN_A}).status_code == 204
