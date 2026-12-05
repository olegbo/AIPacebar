from datetime import UTC, datetime, timedelta
from uuid import uuid4

from fastapi.testclient import TestClient
import httpx
import json

from mobile_gateway import create_gateway


def test_gateway_keeps_snapshot_writes_private_and_relays_only_widget_registration():
    public = "p" * 32
    internal = "i" * 32
    token = "ab" * 32
    reader = {"Authorization": f"Bearer {public}"}
    installation = uuid4()
    route = f"/v1/widgets/{installation}"
    calls = []
    now = datetime.now(UTC)
    sample = {"provider": "claude", "used_percent": 5,
              "observed_at": now.isoformat(), "reset_at": (now + timedelta(days=1)).isoformat()}

    def origin(request):
        assert request.headers["Authorization"] == f"Bearer {internal}"
        calls.append((request.method, request.url.path))
        if request.url.path == "/v1/snapshots":
            return httpx.Response(200, json=[sample])
        if request.url.path == "/v1/view":
            return httpx.Response(200, json={"readings": [sample], "display": {"updated_at": now.isoformat(),
                "settings": {"providers": [], "start_minute": 420, "end_minute": 1320,
                             "workdays": [2, 3, 4, 5, 6], "time_zone": "America/Sao_Paulo"}}})
        assert request.method == "PUT" and request.url.path == route
        assert json.loads(request.content) in ({"token": token}, {"token": None})
        return httpx.Response(204)

    with TestClient(create_gateway(public, internal, transport=httpx.MockTransport(origin))) as client:
        assert client.put(route, json={"token": token}).status_code == 401
        assert client.put(route, json={"token": token}, headers={"Authorization": f"Bearer {internal}"}).status_code == 401
        assert client.put(route, json={"token": "invalid"}, headers=reader).status_code == 422
        assert client.put(route, json={"token": "ab" * 600}, headers=reader).status_code == 413
        assert client.put("/v1/snapshot", json=sample, headers=reader).status_code == 405
        assert client.get("/healthz", headers=reader).status_code == 404
        assert client.put("/v1/display", json={}, headers=reader).status_code == 404
        assert client.get("/v1/view").status_code == 401
        assert not calls
        assert client.get("/v1/snapshots", headers=reader).json()[0]["provider"] == "claude"
        view = client.get("/v1/view", headers=reader)
        assert view.status_code == 200
        assert view.json()["display"]["settings"]["providers"] == []
        assert client.put(route, json={"token": token}, headers=reader).status_code == 204
        assert client.put(route, json={"token": None}, headers=reader).status_code == 204
        assert calls == [("GET", "/v1/snapshots"), ("GET", "/v1/view"), ("PUT", route), ("PUT", route)]
