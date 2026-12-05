"""Narrow HTTPS gateway upstream. Run on loopback behind the configured tunnel."""

from contextlib import asynccontextmanager
import os
import secrets
from typing import Annotated
from uuid import UUID

from fastapi import FastAPI, Header, HTTPException, Request, Response
from fastapi.responses import JSONResponse
import httpx
from pydantic import ValidationError

from pace_sync import PhoneView, Sample, WidgetRegistration


def create_gateway(mobile_key: str | None = None, upstream_reader: str | None = None, *, transport=None) -> FastAPI:
    @asynccontextmanager
    async def lifespan(app):
        public = mobile_key or os.environ["PACE_MOBILE_KEY"]
        upstream = upstream_reader or os.environ["PACE_READER_KEY"]
        if len(public) < 32 or len(upstream) < 32 or public == upstream:
            raise ValueError("Set a separate mobile reader key of at least 32 characters.")
        app.state.mobile_key = public
        async with httpx.AsyncClient(base_url="http://127.0.0.1:8766", timeout=4, transport=transport,
                                     trust_env=False, headers={"Authorization": f"Bearer {upstream}"}) as client:
            app.state.upstream = client
            yield

    app = FastAPI(lifespan=lifespan, openapi_url=None, docs_url=None, redoc_url=None, redirect_slashes=False)
    auth = Annotated[str | None, Header()]
    cache_headers = {"Cache-Control": "no-store"}

    def authorize(request, authorization):
        key = request.app.state.mobile_key
        if not secrets.compare_digest((authorization or "").encode(), f"Bearer {key}".encode()):
            raise HTTPException(401, "Unauthorized", headers={"WWW-Authenticate": "Bearer"})

    async def read(request, authorization, endpoint):
        authorize(request, authorization)
        try:
            result = await request.app.state.upstream.get(f"/v1/{endpoint}")
            if result.status_code == 404 and endpoint in {"snapshot", "view"}:
                raise HTTPException(404, "No reading yet")
            result.raise_for_status()
            data = result.json()
            if endpoint == "view":
                output = PhoneView.model_validate(data).model_dump(mode="json")
            elif endpoint == "snapshots":
                output = [Sample.model_validate(row).model_dump(mode="json") for row in data]
            else:
                output = Sample.model_validate(data).model_dump(mode="json")
        except (httpx.HTTPError, ValueError, TypeError):
            raise HTTPException(503, "Reading temporarily unavailable") from None
        return JSONResponse(output, headers=cache_headers)

    @app.get("/v1/snapshot")
    async def snapshot(request: Request, authorization: auth = None):
        return await read(request, authorization, "snapshot")

    @app.get("/v1/snapshots")
    async def snapshots(request: Request, authorization: auth = None):
        return await read(request, authorization, "snapshots")

    @app.get("/v1/view")
    async def phone_view(request: Request, authorization: auth = None):
        return await read(request, authorization, "view")

    @app.put("/v1/widgets/{installation}", status_code=204)
    async def register(installation: UUID, request: Request, authorization: auth = None):
        authorize(request, authorization)
        body = bytearray()
        async for chunk in request.stream():
            if len(body) + len(chunk) > 1024:
                raise HTTPException(413, "Registration too large")
            body.extend(chunk)
        try:
            registration = WidgetRegistration.model_validate_json(body)
        except ValidationError:
            raise HTTPException(422, "Invalid registration") from None
        try:
            result = await request.app.state.upstream.put(
                f"/v1/widgets/{installation}", json=registration.model_dump(mode="json")
            )
        except httpx.HTTPError:
            raise HTTPException(503, "Widget registration temporarily unavailable") from None
        if result.status_code != 204:
            raise HTTPException(503, "Widget registration temporarily unavailable")
        return Response(status_code=204, headers=cache_headers)

    return app


app = create_gateway()
