"""Single-owner AIPacebar sync service."""
import asyncio
from contextlib import asynccontextmanager, suppress
from dataclasses import dataclass
from datetime import UTC, datetime
import logging
import os
from pathlib import Path
import re
import secrets
import time
from typing import Annotated, Literal, Protocol
from uuid import UUID
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from fastapi import FastAPI, Header, HTTPException, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
import httpx
import jwt
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from psycopg_pool import AsyncConnectionPool
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, field_validator
from redis.asyncio import Redis
from redis.exceptions import RedisError

log = logging.getLogger("uvicorn.error")
SCHEMA = """
CREATE TABLE IF NOT EXISTS cx_snapshot (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    used_percent double precision,
    reset_at timestamptz,
    observed_at timestamptz,
    revision bigint NOT NULL DEFAULT 0
);
INSERT INTO cx_snapshot (singleton) VALUES (true) ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS provider_snapshots (
    provider text PRIMARY KEY CHECK (provider IN ('codex', 'claude')),
    used_percent double precision,
    reset_at timestamptz,
    observed_at timestamptz
);
INSERT INTO provider_snapshots (provider, used_percent, reset_at, observed_at)
    SELECT 'codex', used_percent, reset_at, observed_at FROM cx_snapshot
    ON CONFLICT DO NOTHING;
INSERT INTO provider_snapshots (provider) VALUES ('claude') ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS sync_revision (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    revision bigint NOT NULL
);
INSERT INTO sync_revision (singleton, revision)
    SELECT singleton, revision FROM cx_snapshot ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS widget_devices (
    installation uuid PRIMARY KEY,
    push_token text NOT NULL,
    delivered_revision bigint NOT NULL
);
CREATE TABLE IF NOT EXISTS mac_display (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    settings jsonb NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
"""


@dataclass(frozen=True)
class Settings:
    database_url: str
    redis_url: str
    writer_key: str
    reader_key: str
    push_channel: str
    apns_team_id: str | None = None
    apns_key_id: str | None = None
    apns_key_file: str | None = None
    apns_bundle_id: str = "dev.oleg.aipacebar.phone"
    apns_environment: str = "development"

    @classmethod
    def from_env(cls):
        config = cls(
            os.environ["DATABASE_URL"],
            os.getenv("REDIS_URL", "redis://127.0.0.1:6379/0"),
            os.environ["PACE_WRITER_KEY"],
            os.environ["PACE_READER_KEY"],
            os.getenv("PACE_REDIS_CHANNEL", "aipacebar:widget:ready"),
            os.getenv("APNS_TEAM_ID"),
            os.getenv("APNS_KEY_ID"),
            os.getenv("APNS_KEY_FILE"),
            os.getenv("APNS_BUNDLE_ID", "dev.oleg.aipacebar.phone"),
            os.getenv("APNS_ENVIRONMENT", "development"),
        )
        keys = (config.writer_key, config.reader_key)
        if (any(not re.fullmatch(r"[A-Za-z0-9_-]{32,}", key) or key.startswith("replace-with-") for key in keys)
                or config.writer_key == config.reader_key):
            raise ValueError("Set different PACE_WRITER_KEY and PACE_READER_KEY (at least 32 characters).")
        creds = (config.apns_team_id, config.apns_key_id, config.apns_key_file)
        if any(creds) and not all(creds):
            raise ValueError("Set all three APNS_TEAM_ID, APNS_KEY_ID, APNS_KEY_FILE, or none.")
        if config.apns_environment not in {"development", "production"}:
            raise ValueError("APNS_ENVIRONMENT must be development or production.")
        return config


Provider = Literal["codex", "claude"]


class Sample(BaseModel):
    model_config = ConfigDict(extra="forbid")
    provider: Provider = "codex"
    used_percent: Annotated[float, Field(ge=0, le=100, allow_inf_nan=False)]
    reset_at: AwareDatetime
    observed_at: AwareDatetime


class DisplaySettings(BaseModel):
    model_config = ConfigDict(extra="forbid")
    providers: Annotated[list[Provider], Field(max_length=2)]
    start_minute: Annotated[int, Field(ge=0, le=1440)]
    end_minute: Annotated[int, Field(ge=0, le=1440)]
    workdays: Annotated[list[Annotated[int, Field(ge=1, le=7)]], Field(max_length=7)]
    no_working_time: bool = False
    time_zone: Annotated[str, Field(min_length=1, max_length=100)]

    @field_validator("providers", "workdays")
    @classmethod
    def canonical_list(cls, items):
        if len(set(items)) != len(items):
            raise ValueError("Duplicate entry")
        return sorted(items)

    @field_validator("time_zone")
    @classmethod
    def valid_time_zone(cls, value):
        try:
            ZoneInfo(value)
        except (ValueError, ZoneInfoNotFoundError):
            raise ValueError("Invalid time zone") from None
        return value


class DisplayState(BaseModel):
    settings: DisplaySettings
    updated_at: AwareDatetime


class PhoneView(BaseModel):
    readings: list[Sample]
    display: DisplayState | None = None


class WidgetRegistration(BaseModel):
    model_config = ConfigDict(extra="forbid")
    token: str | None = None

    @field_validator("token")
    @classmethod
    def hex_token(cls, token):
        if token is not None and (not re.fullmatch(r"(?:[0-9a-f]{2}){16,256}", token)):
            raise ValueError("Invalid token format")
        return token


class PushSender(Protocol):
    async def send(self, token: str) -> Literal["accepted", "gone", "retry"]: ...


class APNs:
    def __init__(self, settings: Settings, client: httpx.AsyncClient):
        self.settings = settings
        self.client = client
        self.key = Path(settings.apns_key_file).expanduser().read_bytes()
        self.bearer = ""
        self.issued = 0

    async def send(self, token):
        now = int(time.time())
        if now - self.issued >= 50 * 60:
            self.bearer = jwt.encode(
                {"iss": self.settings.apns_team_id, "iat": now},
                self.key, algorithm="ES256", headers={"kid": self.settings.apns_key_id},
            )
            self.issued = now
        host = ("api.sandbox.push.apple.com" if self.settings.apns_environment == "development"
                else "api.push.apple.com")
        try:
            response = await self.client.post(
                f"https://{host}/3/device/{token}",
                headers={
                    "authorization": f"bearer {self.bearer}",
                    "apns-push-type": "widgets",
                    "apns-topic": f"{self.settings.apns_bundle_id}.push-type.widgets",
                    "apns-collapse-id": "aipacebar-cx",
                    "apns-expiration": str(now + 300),
                },
                json={"aps": {"content-changed": True}},
            )
        except httpx.HTTPError as error:
            log.warning("APNs request failed (%s)", type(error).__name__)
            return "retry"
        if response.status_code == 200:
            log.info("APNs accepted widget refresh")
            return "accepted"
        try:
            reason = response.json().get("reason")
        except ValueError:
            reason = None
        if reason in {"Unregistered", "ExpiredToken"} or response.status_code == 410:
            return "gone"
        log.warning("APNs rejected widget refresh (HTTP %s, reason %s)", response.status_code,
                    reason if isinstance(reason, str) and re.fullmatch("[A-Za-z]{1,64}", reason) else "-")
        return "retry"


async def drain(pool: AsyncConnectionPool, sender: PushSender):
    # The snapshot and revision are committed before dispatch. A crash won't lose the pending
    # refresh: the worker compares each registration against the persisted snapshot revision.
    async with pool.connection() as conn:
        jobs = await (await conn.execute("""
            SELECT installation, push_token, revision FROM widget_devices CROSS JOIN sync_revision
            WHERE delivered_revision < revision
        """)).fetchall()
    for job in jobs:
        outcome = await sender.send(job["push_token"])
        async with pool.connection() as conn:
            if outcome == "accepted":
                await conn.execute("""
                    UPDATE widget_devices SET delivered_revision = GREATEST(delivered_revision, %s)
                    WHERE installation = %s AND push_token = %s
                """, (job["revision"], job["installation"], job["push_token"]))
            elif outcome == "gone":
                await conn.execute(
                    "DELETE FROM widget_devices WHERE installation = %s AND push_token = %s",
                    (job["installation"], job["push_token"]),
                )


async def push_loop(pool, redis, channel, sender):
    while True:
        try:
            async with redis.pubsub() as inbox:
                await inbox.subscribe(channel)
                while True:
                    await drain(pool, sender)
                    # Also recover durable work if a publish was missed or a push failed.
                    while True:
                        message = await inbox.get_message(timeout=15)
                        if not message or message["type"] == "message":
                            break
        except asyncio.CancelledError:
            raise
        except Exception as error:
            log.warning("Widget worker will retry (%s)", type(error).__name__)
            await asyncio.sleep(15)


def create_app(config: Settings | None = None, sender: PushSender | None = None) -> FastAPI:
    @asynccontextmanager
    async def lifespan(app):
        settings = config or Settings.from_env()
        async with AsyncConnectionPool(
            settings.database_url, kwargs={"row_factory": dict_row}, min_size=1, max_size=4, open=False
        ) as pool, Redis.from_url(settings.redis_url, socket_timeout=20) as redis, httpx.AsyncClient(
            http2=True, timeout=8
        ) as client:
            await pool.wait(timeout=10)
            async with pool.connection() as conn:
                await conn.execute(SCHEMA)
            await redis.ping()
            app.state.pool = pool
            app.state.redis = redis
            app.state.settings = settings
            apns = sender or (APNs(settings, client) if settings.apns_key_file else None)
            worker = asyncio.create_task(push_loop(pool, redis, settings.push_channel, apns)) if apns else None
            app.state.push_enabled = apns is not None
            try:
                yield
            finally:
                if worker:
                    worker.cancel()
                    with suppress(asyncio.CancelledError):
                        await worker

    app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None, redirect_slashes=False)

    @app.exception_handler(RequestValidationError)
    async def invalid_request(_request, _error):
        return JSONResponse(status_code=422, content={"detail": "Invalid request"})

    def require(request, authorization, writer=False):
        settings = request.app.state.settings
        key = settings.writer_key if writer else settings.reader_key
        if not secrets.compare_digest((authorization or "").encode(), f"Bearer {key}".encode()):
            raise HTTPException(401, "Unauthorized", headers={"WWW-Authenticate": "Bearer"})

    async def wake(state):
        try:
            await state.redis.publish(state.settings.push_channel, "ready")
        except RedisError:
            log.warning("Redis wake-up failed; snapshot is saved")

    @app.get("/healthz")
    async def health(request: Request):
        try:
            async with request.app.state.pool.connection(timeout=1) as conn:
                await conn.execute("SELECT 1")
            await request.app.state.redis.ping()
        except Exception:
            raise HTTPException(503, "Dependencies unavailable") from None
        return {"status": "ok", "apns": request.app.state.push_enabled}

    @app.get("/v1/snapshot", response_model=Sample)
    async def read(request: Request, response: Response, authorization: Annotated[str | None, Header()] = None):
        # The original iOS beta still reads this endpoint without a provider parameter.
        require(request, authorization)
        async with request.app.state.pool.connection() as conn:
            row = await (await conn.execute("SELECT * FROM provider_snapshots WHERE provider = 'codex'")).fetchone()
        if row["observed_at"] is None:
            raise HTTPException(404, "No reading yet")
        response.headers["Cache-Control"] = "no-store"
        return Sample(**row)

    @app.get("/v1/snapshots", response_model=list[Sample])
    async def read_all(request: Request, response: Response, authorization: Annotated[str | None, Header()] = None):
        require(request, authorization)
        async with request.app.state.pool.connection() as conn:
            rows = await (await conn.execute("""
                SELECT * FROM provider_snapshots WHERE observed_at IS NOT NULL ORDER BY provider
            """)).fetchall()
        response.headers["Cache-Control"] = "no-store"
        return [Sample(**row) for row in rows]

    @app.get("/v1/view", response_model=PhoneView)
    async def phone_view(request: Request, response: Response, authorization: Annotated[str | None, Header()] = None):
        require(request, authorization)
        async with request.app.state.pool.connection() as conn:
            rows = await (await conn.execute("""
                SELECT p.provider, p.used_percent, p.reset_at, p.observed_at, d.settings, d.updated_at
                FROM sync_revision
                LEFT JOIN mac_display d ON TRUE
                LEFT JOIN provider_snapshots p ON p.observed_at IS NOT NULL
                ORDER BY p.provider
            """)).fetchall()
        first = rows[0]
        display = (DisplayState(settings=first["settings"], updated_at=first["updated_at"])
                   if first["settings"] is not None else None)
        readings = [Sample(provider=row["provider"], used_percent=row["used_percent"],
                           reset_at=row["reset_at"], observed_at=row["observed_at"])
                    for row in rows if row["provider"] is not None]
        response.headers["Cache-Control"] = "no-store"
        return PhoneView(readings=readings, display=display)

    @app.put("/v1/display")
    async def write_display(settings: DisplaySettings, request: Request,
                            authorization: Annotated[str | None, Header()] = None):
        require(request, authorization, writer=True)
        state = request.app.state
        async with state.pool.connection() as conn:
            changed = await (await conn.execute("""
                INSERT INTO mac_display (singleton, settings) VALUES (TRUE, %s)
                ON CONFLICT (singleton) DO UPDATE
                SET settings = EXCLUDED.settings, updated_at = clock_timestamp()
                WHERE mac_display.settings IS DISTINCT FROM EXCLUDED.settings
                RETURNING singleton
            """, (Jsonb(settings.model_dump(mode="json")),))).fetchone() is not None
            if changed:
                await conn.execute("UPDATE sync_revision SET revision = revision + 1")
        if changed:
            await wake(state)
        return {"changed": changed}

    @app.put("/v1/snapshot")
    async def write(sample: Sample, request: Request, authorization: Annotated[str | None, Header()] = None):
        require(request, authorization, writer=True)
        if sample.observed_at.timestamp() > datetime.now(UTC).timestamp() + 60:
            raise HTTPException(422, "Reading is in the future")
        if sample.reset_at <= sample.observed_at:
            raise HTTPException(422, "Reading is not in an active window")
        state = request.app.state
        async with state.pool.connection() as conn:
            row = await (await conn.execute(
                "SELECT * FROM provider_snapshots WHERE provider = %s FOR UPDATE", (sample.provider,)
            )).fetchone()
            if row["observed_at"] is not None and sample.observed_at <= row["observed_at"]:
                return {"stored": False, "changed": False}
            changed = row["used_percent"] != sample.used_percent or row["reset_at"] != sample.reset_at
            await conn.execute("""
                UPDATE provider_snapshots SET used_percent = %s, reset_at = %s, observed_at = %s
                WHERE provider = %s
            """, (sample.used_percent, sample.reset_at, sample.observed_at, sample.provider))
            if changed:
                await conn.execute("UPDATE sync_revision SET revision = revision + 1")
        if changed:
            await wake(state)
        return {"stored": True, "changed": changed}

    @app.put("/v1/widgets/{installation}", status_code=204)
    async def register(
        installation: UUID, body: WidgetRegistration, request: Request,
        authorization: Annotated[str | None, Header()] = None,
    ):
        require(request, authorization)
        state = request.app.state
        async with state.pool.connection() as conn:
            if body.token is None:
                await conn.execute("DELETE FROM widget_devices WHERE installation = %s", (installation,))
            else:
                await conn.execute("""
                    INSERT INTO widget_devices (installation, push_token, delivered_revision)
                    SELECT %s, %s, GREATEST(revision - 1, 0) FROM sync_revision
                    ON CONFLICT (installation) DO UPDATE
                    SET push_token = EXCLUDED.push_token, delivered_revision = EXCLUDED.delivered_revision
                    WHERE widget_devices.push_token <> EXCLUDED.push_token
                """, (installation, body.token))
        if body.token is not None:
            await wake(state)
        return Response(status_code=204)

    return app


app = create_app()
