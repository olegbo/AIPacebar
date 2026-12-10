from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from uuid import uuid4

from fastapi.testclient import TestClient
import psycopg
import pytest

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


def test_multiple_sources_migrate_reconnect_and_revoke_independently(config):
    device = str(uuid4())
    with TestClient(create_app(config)) as client:
        writer_a, writer_b = account(client), account(client)
        legacy, old_path = pair(client, writer_a)
        other_phone, _ = pair(client, writer_a)
        payload = {"device": device}
        migration = client.put("/v1/phone", headers=legacy, json=payload)
        assert migration.status_code == 200
        source, original = migration.json()["source"], migration.json()["installation"]
        assert old_path.endswith(original)
        assert client.put("/v1/phone", headers=legacy, json=payload).json() == migration.json()
        assert client.put("/v1/phone", headers=other_phone, json=payload).status_code == 409

        def connect(writer):
            result = client.post("/v1/pairing/redeem", json=payload | {"code": code(client, writer)})
            assert result.status_code == 201
            return result.json()

        renewed = connect(writer_a)
        second = connect(writer_b)
        assert renewed["installation"] == original
        assert renewed["source"] == source
        assert second["source"] != source and second["installation"] != original
        assert client.get("/v1/view", headers=legacy).status_code == 401

        reader_a, reader_b = auth(renewed["reader_key"]), auth(second["reader_key"])
        now = datetime.now(UTC)
        reading = {"provider": "claude", "used_percent": 29, "observed_at": now.isoformat(),
                   "reset_at": (now + timedelta(days=1)).isoformat()}
        assert client.put("/v1/snapshot", headers=writer_a, json=reading).status_code == 200
        assert client.put("/v1/snapshot", headers=writer_b, json=reading | {"used_percent": 78}).status_code == 200
        assert client.get("/v1/view", headers=reader_a).json()["readings"][0]["used_percent"] == 29
        assert client.get("/v1/view", headers=reader_b).json()["readings"][0]["used_percent"] == 78

        assert client.delete("/v1/phone", headers=legacy).status_code == 204
        assert client.get("/v1/view", headers=reader_a).status_code == 200
        assert client.delete("/v1/phone", headers=reader_a).status_code == 204
        assert client.delete("/v1/phone", headers=reader_a).status_code == 204
        assert client.get("/v1/view", headers=reader_a).status_code == 401
        assert client.get("/v1/view", headers=reader_b).status_code == 200
        assert client.get("/v1/view", headers=other_phone).json()["readings"][0]["used_percent"] == 29


def test_delayed_widget_registration_does_not_replace_newer_selection(config):
    with TestClient(create_app(config, Recorder())) as client:
        reader, device = pair(client, account(client))
        assert client.put(device, headers=reader, json={"token": TOKEN_A, "sequence": 1}).status_code == 204
        assert client.put(device, headers=reader, json={"token": None, "sequence": 2}).status_code == 204
        delayed = client.put(device, headers=reader, json={"token": TOKEN_A, "sequence": 1})
        assert delayed.status_code == 409
        assert delayed.json() == {"sequence": 2}
        with psycopg.connect(config.database_url) as conn:
            assert conn.execute("SELECT push_token,widget_sequence FROM cloud_phones").fetchone() == (None, 2)
        retry = {"token": TOKEN_B, "sequence": delayed.json()["sequence"] + 1}
        assert client.put(device, headers=reader, json=retry).status_code == 204
        assert client.put(device, headers=reader, json=retry).status_code == 204
        with psycopg.connect(config.database_url) as conn:
            assert conn.execute("SELECT push_token,widget_sequence FROM cloud_phones").fetchone() == (TOKEN_B, 3)


@pytest.mark.parametrize("bind_response_lost", [False, True])
def test_redeem_adopts_unmigrated_reader_without_duplicating_installation(config, bind_response_lost):
    with TestClient(create_app(config)) as client:
        original_writer, second_writer = account(client), account(client)
        original_reader, old_widget = pair(client, original_writer)
        device = str(uuid4())
        local_installation = str(uuid4())  # Manual reader entry on the old client used a local UUID.
        if bind_response_lost:
            assert client.put("/v1/phone", headers=original_reader, json={"device": device}).status_code == 200

        # The app could not call /v1/phone, but can still prove the old installation.
        first = client.post("/v1/pairing/redeem", headers=original_reader,
                            json={"device": device, "code": code(client, original_writer)})
        assert first.status_code == 201
        assert old_widget.endswith(first.json()["installation"])
        assert first.json()["installation"] != local_installation
        assert first.json()["reused_reader"] is True
        assert client.get("/v1/view", headers=original_reader).status_code == 401
        assert client.get("/v1/view", headers=auth(first.json()["reader_key"])).status_code == 200

        fresh = code(client, second_writer)
        second = client.post("/v1/pairing/redeem", headers=auth(first.json()["reader_key"]),
                             json={"device": device, "code": fresh, "expected_source": first.json()["source"]})
        assert second.status_code == 409
        # A wrong-source reconnect cannot consume the code. An unrelated reader hint
        # also cannot adopt the installation from a different cloud account.
        second = client.post("/v1/pairing/redeem", headers=auth(first.json()["reader_key"]),
                             json={"device": device, "code": fresh})
        assert second.status_code == 201
        assert second.json()["installation"] != first.json()["installation"]
        assert second.json()["reused_reader"] is False
        with psycopg.connect(config.database_url) as conn:
            assert conn.execute("SELECT count(*) FROM cloud_phones").fetchone() == (2,)


def test_explicit_legacy_reconnect_cannot_replace_another_source(config):
    with TestClient(create_app(config)) as client:
        writer_a, writer_b = account(client), account(client)
        reader, widget = pair(client, writer_a)
        device = str(uuid4())
        wrong = code(client, writer_b)
        body = {"device": device, "reconnect": True}
        assert client.post("/v1/pairing/redeem", headers=reader, json=body | {"code": wrong}).status_code == 409
        assert client.get("/v1/view", headers=reader).status_code == 200
        assert client.post("/v1/pairing/redeem", json=body | {"code": wrong}).status_code == 409
        wrong_as_new = client.post("/v1/pairing/redeem", json={"device": device, "code": wrong})
        assert wrong_as_new.status_code == 201

        correct = code(client, writer_a)
        reconnected = client.post("/v1/pairing/redeem", headers=reader, json=body | {"code": correct})
        assert reconnected.status_code == 201
        assert widget.endswith(reconnected.json()["installation"])
        assert reconnected.json()["reused_reader"] is True

        # A known source can still be reconnected with a new code after its reader is revoked.
        renewed = auth(reconnected.json()["reader_key"])
        assert client.delete("/v1/phone", headers=renewed).status_code == 204
        assert client.post("/v1/pairing/redeem", headers=renewed, json=body | {
            "code": code(client, writer_a), "expected_source": reconnected.json()["source"],
        }).status_code == 201


@pytest.mark.parametrize("reconnect", [False, True])
def test_pairing_recovers_after_redeem_response_was_lost(config, reconnect):
    with TestClient(create_app(config)) as client:
        writer, other_writer = account(client), account(client)
        old, widget = pair(client, writer)
        device = str(uuid4())
        body = {"device": device, "reconnect": True}
        first = client.post("/v1/pairing/redeem", headers=old, json=body | {"code": code(client, writer)})
        assert first.status_code == 201
        assert client.get("/v1/view", headers=old).status_code == 401

        # The phone did not receive the new reader, source ID, or server installation ID.
        wrong = code(client, other_writer)
        assert client.post("/v1/pairing/redeem", headers=old, json=body | {"code": wrong}).status_code == 409
        fresh = code(client, writer)
        assert client.post("/v1/pairing/redeem", headers=old, json={
            "device": str(uuid4()), "reconnect": True, "code": fresh,
        }).status_code == 409
        recovered = client.post("/v1/pairing/redeem", headers=old, json=body | {
            "reconnect": reconnect, "code": fresh,
        })
        assert recovered.status_code == 201
        assert recovered.json()["reused_reader"] is True
        assert widget.endswith(recovered.json()["installation"])
        assert client.get("/v1/view", headers=auth(recovered.json()["reader_key"])).status_code == 200
        with psycopg.connect(config.database_url) as conn:
            assert conn.execute("SELECT count(*) FROM cloud_phones").fetchone() == (1,)


def test_writer_can_delete_cloud_source_and_retry_after_lost_response(config):
    with TestClient(create_app(config)) as client:
        writer_a, writer_b = account(client), account(client)
        reader_a, _ = pair(client, writer_a)
        reader_b, _ = pair(client, writer_b)
        assert client.delete("/v1/cloud/account", headers=reader_a).status_code == 401
        assert client.delete("/v1/cloud/account", headers=writer_a).status_code == 204
        assert client.delete("/v1/cloud/account", headers=writer_a).status_code == 204
        assert client.get("/v1/view", headers=reader_a).status_code == 401
        assert client.get("/v1/view", headers=reader_b).status_code == 200
        assert client.post("/v1/pairing/start", headers=writer_a).status_code == 401
