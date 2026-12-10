"""Multi-tenant production API. The single-owner local API remains pace_sync:app."""

import asyncio
from contextlib import asynccontextmanager, suppress
from datetime import UTC, datetime
import hashlib
import logging
import os
from pathlib import Path
import re
import secrets
from typing import Annotated
from uuid import UUID, uuid4

from fastapi import FastAPI, Header, HTTPException, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import FileResponse, JSONResponse
import httpx
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from psycopg_pool import AsyncConnectionPool
from pydantic import BaseModel, ConfigDict, Field
from redis.asyncio import Redis
from redis.exceptions import RedisError

from pace_sync import APNs, DisplaySettings, DisplayState, PhoneView, Sample, Settings, WidgetRegistration

log = logging.getLogger("uvicorn.error")
AUTH = Annotated[str | None, Header()]
SCHEMA = """
CREATE TABLE IF NOT EXISTS cloud_accounts (
 id uuid PRIMARY KEY,
 writer_digest bytea UNIQUE NOT NULL,
 revision bigint NOT NULL DEFAULT 0,
 display jsonb,
 display_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS cloud_samples (
 account uuid REFERENCES cloud_accounts(id) ON DELETE CASCADE,
 provider text CHECK (provider IN ('claude', 'codex')),
 used_percent double precision NOT NULL,
 reset_at timestamptz NOT NULL,
 observed_at timestamptz NOT NULL,
 PRIMARY KEY (account, provider)
);
CREATE TABLE IF NOT EXISTS cloud_pairs (
 account uuid PRIMARY KEY REFERENCES cloud_accounts(id) ON DELETE CASCADE,
 code_digest bytea UNIQUE NOT NULL,
 expires_at timestamptz NOT NULL
);
CREATE TABLE IF NOT EXISTS cloud_phones (
 account uuid REFERENCES cloud_accounts(id) ON DELETE CASCADE,
 id uuid PRIMARY KEY,
 reader_digest bytea UNIQUE NOT NULL,
 push_token text,
 delivered_revision bigint NOT NULL DEFAULT 0,
 retry_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS cloud_phones_account ON cloud_phones(account);
ALTER TABLE cloud_phones ADD COLUMN IF NOT EXISTS device uuid;
ALTER TABLE cloud_phones ADD COLUMN IF NOT EXISTS widget_sequence bigint;
ALTER TABLE cloud_phones ADD COLUMN IF NOT EXISTS recovery_digest bytea;
CREATE UNIQUE INDEX IF NOT EXISTS cloud_phones_device ON cloud_phones(account, device);
"""


class Redeem(BaseModel):
    model_config = ConfigDict(extra="forbid")
    code: Annotated[str, Field(min_length=20, max_length=80)]
    installation: UUID | None = None
    device: UUID | None = None
    expected_source: UUID | None = None
    reconnect: bool = False


class BindPhone(BaseModel):
    model_config = ConfigDict(extra="forbid")
    device: UUID


class CloudWidgetRegistration(WidgetRegistration):
    sequence: Annotated[int, Field(ge=0, le=253402300799000000)] | None = None


def digest(value: str) -> bytes:
    return hashlib.sha256(value.encode()).digest()


def token(prefix: str) -> str:
    return prefix + secrets.token_urlsafe(32)


def from_env() -> Settings:
    creds = [os.getenv(key) for key in ("APNS_TEAM_ID", "APNS_KEY_ID", "APNS_KEY_FILE")]
    if any(creds) and not all(creds):
        raise ValueError("Set all three APNs credential settings")
    environment = os.getenv("APNS_ENVIRONMENT", "production")
    if environment not in {"development", "production"}:
        raise ValueError("Invalid APNS_ENVIRONMENT")
    return Settings(os.environ["DATABASE_URL"], os.getenv("REDIS_URL", "redis://127.0.0.1:6379/0"),
                    "", "", os.getenv("PACE_REDIS_CHANNEL", "aipacebar:cloud:ready"), *creds,
                    apns_bundle_id=os.getenv("APNS_BUNDLE_ID", "dev.oleg.aipacebar.phone"),
                    apns_environment=environment)


async def push_pending(pool, sender):
    async with pool.connection() as conn:
        jobs = await (await conn.execute("""
            SELECT p.id, p.push_token, a.revision FROM cloud_phones p
            JOIN cloud_accounts a ON a.id = p.account
            WHERE p.push_token IS NOT NULL AND p.delivered_revision < a.revision AND p.retry_at <= now()
            ORDER BY p.retry_at, p.id LIMIT 100
        """)).fetchall()
    for job in jobs:
        status = await sender.send(job["push_token"])
        async with pool.connection() as conn:
            args = (job["id"], job["push_token"])
            if status == "accepted":
                await conn.execute("""UPDATE cloud_phones SET delivered_revision=GREATEST(delivered_revision,%s)
                    WHERE id=%s AND push_token=%s""", (job["revision"], *args))
            elif status == "gone":
                await conn.execute("UPDATE cloud_phones SET push_token=NULL WHERE id=%s AND push_token=%s", args)
            else:
                await conn.execute("""UPDATE cloud_phones SET retry_at=now()+interval '1 minute'
                    WHERE id=%s AND push_token=%s""", args)


async def worker(pool, redis, channel, sender):
    while True:
        try:
            async with redis.pubsub() as inbox:
                await inbox.subscribe(channel)
                while True:
                    await push_pending(pool, sender)
                    await inbox.get_message(ignore_subscribe_messages=True, timeout=15)
        except asyncio.CancelledError:
            raise
        except Exception as error:
            log.warning("Cloud push worker retry (%s)", type(error).__name__)
            try:
                await push_pending(pool, sender)
            except Exception as push_error:
                log.warning("Cloud push retry failed (%s)", type(push_error).__name__)
            await asyncio.sleep(15)


def create_app(settings: Settings | None = None, sender=None, *, enrollment_key: str | None = None):
    @asynccontextmanager
    async def lifespan(app):
        config = settings or from_env()
        enrollment = enrollment_key if enrollment_key is not None else os.getenv("PACE_ENROLLMENT_KEY")
        async with AsyncConnectionPool(config.database_url, kwargs={"row_factory": dict_row},
                                       min_size=1, max_size=5, open=False) as pool, \
                Redis.from_url(config.redis_url, socket_timeout=20) as redis, \
                httpx.AsyncClient(http2=True, timeout=8) as client:
            await pool.wait(timeout=10)
            async with pool.connection() as conn:
                await conn.execute(SCHEMA)
            await redis.ping()
            push = sender or (APNs(config, client) if config.apns_key_file else None)
            app.state.pool, app.state.redis = pool, redis
            app.state.channel, app.state.enrollment = config.push_channel, enrollment
            app.state.apns = push is not None
            task = asyncio.create_task(worker(pool, redis, config.push_channel, push)) if push else None
            try:
                yield
            finally:
                if task:
                    task.cancel()
                    with suppress(asyncio.CancelledError):
                        await task

    app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None, redirect_slashes=False)

    @app.middleware("http")
    async def no_cache(request, call_next):
        response = await call_next(request)
        response.headers["Cache-Control"] = "no-store"
        return response

    @app.exception_handler(RequestValidationError)
    async def invalid_request(_request, _error):
        return JSONResponse(status_code=422, content={"detail": "Invalid request"})

    def credential(authorization, prefix):
        # An operator can import a pre-cloud reader digest for one known installation.
        # Accept its old format only for readers, and only if a stored digest matches.
        format_prefix = r"(?:r_)?" if prefix == "r_" else prefix
        match = re.fullmatch(r"Bearer (" + format_prefix + r"[A-Za-z0-9_-]{43})", authorization or "")
        if not match:
            raise HTTPException(401, "Unauthorized")
        return digest(match[1])

    async def owner(conn, authorization):
        row = await (await conn.execute("SELECT id FROM cloud_accounts WHERE writer_digest=%s FOR UPDATE",
                                        (credential(authorization, "w_"),))).fetchone()
        if row is None:
            raise HTTPException(401, "Unauthorized")
        return row["id"]

    async def phone(conn, authorization):
        row = await (await conn.execute("SELECT account,id FROM cloud_phones WHERE reader_digest=%s",
                                        (credential(authorization, "r_"),))).fetchone()
        if row is None:
            raise HTTPException(401, "Unauthorized")
        return row["account"], row["id"]

    async def wake(state):
        try:
            await state.redis.publish(state.channel, "ready")
        except RedisError:
            log.warning("Cloud push wake-up failed; revision was saved")

    @app.get("/healthz")
    async def health(request: Request):
        try:
            state = request.app.state
            async with state.pool.connection(timeout=1) as conn:
                await conn.execute("SELECT 1")
            await state.redis.ping()
        except Exception:
            raise HTTPException(503, "Dependencies unavailable") from None
        return {"status": "ok", "apns": state.apns, "mode": "cloud"}

    @app.get("/privacy", include_in_schema=False)
    async def privacy():
        return FileResponse(Path(__file__).with_name("privacy.html"), media_type="text/html",
                            headers={"Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'",
                                     "X-Content-Type-Options": "nosniff"})

    @app.post("/v1/cloud/accounts", status_code=201)
    async def create_account(request: Request, authorization: AUTH = None):
        state = request.app.state
        # An operator may require a separate onboarding key during a limited rollout.
        if state.enrollment and not secrets.compare_digest(
            (authorization or "").encode(), f"Bearer {state.enrollment}".encode()
        ):
            raise HTTPException(401, "Enrollment key required")
        key = token("w_")
        async with state.pool.connection() as conn:
            await conn.execute("INSERT INTO cloud_accounts (id,writer_digest) VALUES (%s,%s)", (uuid4(), digest(key)))
        return {"writer_key": key}

    @app.post("/v1/pairing/start", status_code=201)
    async def start_pairing(request: Request, authorization: AUTH = None):
        code = token("p_")
        async with request.app.state.pool.connection() as conn:
            account = await owner(conn, authorization)
            await conn.execute("""
                INSERT INTO cloud_pairs (account,code_digest,expires_at) VALUES (%s,%s,now()+interval '5 minutes')
                ON CONFLICT (account) DO UPDATE SET code_digest=EXCLUDED.code_digest, expires_at=EXCLUDED.expires_at
            """, (account, digest(code)))
        return {"code": code, "expires_in": 300}

    @app.post("/v1/pairing/redeem", status_code=201)
    async def redeem(body: Redeem, request: Request, authorization: AUTH = None):
        if body.installation is not None and body.device is not None:
            raise HTTPException(422, "Specify one installation identifier")
        if body.reconnect and body.device is None:
            raise HTTPException(422, "A reconnect requires a device")
        if not re.fullmatch(r"p_[A-Za-z0-9_-]{43}", body.code):
            raise HTTPException(401, "Invalid or expired pairing code")
        key, ident = token("r_"), body.installation or uuid4()
        reused_reader = False
        recovery_digest = None
        async with request.app.state.pool.connection() as conn:
            pair = await (await conn.execute("""
                SELECT a.id FROM cloud_accounts a JOIN cloud_pairs p ON p.account=a.id
                WHERE p.code_digest=%s AND p.expires_at>now() FOR UPDATE OF a
            """, (digest(body.code),))).fetchone()
            if pair is None:
                raise HTTPException(401, "Invalid or expired pairing code")
            account = pair["id"]
            if body.expected_source is not None and body.expected_source != account:
                raise HTTPException(409, "Pairing code belongs to another source")
            bound = None
            if body.device is not None:
                bound = await (await conn.execute("""
                    SELECT id,recovery_digest FROM cloud_phones WHERE account=%s AND device=%s
                """, (account, body.device))).fetchone()
                if bound:
                    ident = bound["id"]
            previous = None
            reader = None
            if body.device is not None and authorization is not None:
                reader = credential(authorization, "r_")
                previous = await (await conn.execute("""
                    SELECT id,account,device FROM cloud_phones WHERE reader_digest=%s
                """, (reader,))).fetchone()
            # The old key can prove which row to recover only with a fresh code for
            # the same account and device. None of the reader routes accept it.
            recovering = (
                bound is not None and reader is not None and bound["recovery_digest"] is not None
                and secrets.compare_digest(reader, bound["recovery_digest"])
            )
            if body.reconnect and body.expected_source is None and (
                not recovering and (previous is None or previous["account"] != account)
            ):
                raise HTTPException(409, "Cannot verify the previous source")
            reused_reader = recovering
            if body.device is not None:
                if previous and previous["account"] == account:
                    # Report the matching reader even if a separate migration reached the
                    # server but the client never received its real installation ID.
                    previous = await (await conn.execute("""
                        SELECT id,device FROM cloud_phones WHERE account=%s AND reader_digest=%s
                        FOR UPDATE
                    """, (account, reader))).fetchone()
                    if previous and (previous["id"] == ident or (not bound and previous["device"] is None)):
                        ident = previous["id"]
                        reused_reader = True
                        recovery_digest = reader
            removed = await (await conn.execute("""
                DELETE FROM cloud_pairs WHERE account=%s AND code_digest=%s AND expires_at>now() RETURNING account
            """, (account, digest(body.code)))).fetchone()
            if removed is None:
                raise HTTPException(401, "Invalid or expired pairing code")
            existing = await (await conn.execute("SELECT account FROM cloud_phones WHERE id=%s", (ident,))).fetchone()
            if existing and existing["account"] != account:
                raise HTTPException(409, "Installation belongs to another account")
            count = await (await conn.execute("SELECT count(*) AS n FROM cloud_phones WHERE account=%s", (account,))).fetchone()
            if existing is None and count["n"] >= 10:
                raise HTTPException(409, "Too many paired devices")
            added = await (await conn.execute("""
                INSERT INTO cloud_phones (account,id,reader_digest,device,recovery_digest) VALUES (%s,%s,%s,%s,%s)
                ON CONFLICT (id) DO UPDATE SET reader_digest=EXCLUDED.reader_digest,
                    device=COALESCE(EXCLUDED.device,cloud_phones.device),
                    recovery_digest=COALESCE(EXCLUDED.recovery_digest,cloud_phones.recovery_digest)
                    WHERE cloud_phones.account=EXCLUDED.account RETURNING id
            """, (account, ident, digest(key), body.device, recovery_digest))).fetchone()
            if added is None:
                raise HTTPException(409, "Installation belongs to another account")
        return {"reader_key": key, "installation": ident, "source": account, "reused_reader": reused_reader}

    @app.put("/v1/phone")
    async def bind_phone(body: BindPhone, request: Request, authorization: AUTH = None):
        async with request.app.state.pool.connection() as conn:
            account, ident = await phone(conn, authorization)
            await conn.execute("SELECT id FROM cloud_accounts WHERE id=%s FOR UPDATE", (account,))
            changed = await (await conn.execute("""
                UPDATE cloud_phones SET device=%s WHERE account=%s AND id=%s AND reader_digest=%s
                AND (device IS NULL OR device=%s)
                AND NOT EXISTS (
                    SELECT 1 FROM cloud_phones WHERE account=%s AND device=%s AND id<>%s
                ) RETURNING id
            """, (body.device, account, ident, credential(authorization, "r_"), body.device,
                  account, body.device, ident))).fetchone()
            if changed is None:
                raise HTTPException(409, "Phone already bound")
        return {"installation": ident, "source": account}

    @app.delete("/v1/phone", status_code=204)
    async def disconnect_phone(request: Request, authorization: AUTH = None):
        async with request.app.state.pool.connection() as conn:
            await conn.execute("DELETE FROM cloud_phones WHERE reader_digest=%s",
                               (credential(authorization, "r_"),))
        return Response(status_code=204)

    @app.delete("/v1/pairing/phones", status_code=204)
    async def revoke_phones(request: Request, authorization: AUTH = None):
        async with request.app.state.pool.connection() as conn:
            account = await owner(conn, authorization)
            await conn.execute("DELETE FROM cloud_phones WHERE account=%s", (account,))
            await conn.execute("DELETE FROM cloud_pairs WHERE account=%s", (account,))
        return Response(status_code=204)

    @app.delete("/v1/cloud/account", status_code=204)
    async def delete_account(request: Request, authorization: AUTH = None):
        async with request.app.state.pool.connection() as conn:
            await conn.execute("DELETE FROM cloud_accounts WHERE writer_digest=%s",
                               (credential(authorization, "w_"),))
        return Response(status_code=204)

    @app.get("/v1/view", response_model=PhoneView)
    async def read(request: Request, authorization: AUTH = None):
        async with request.app.state.pool.connection() as conn:
            account, _ = await phone(conn, authorization)
            rows = await (await conn.execute("""
                SELECT a.display,a.display_at,s.provider,s.used_percent,s.reset_at,s.observed_at
                FROM cloud_accounts a JOIN cloud_phones p ON p.account=a.id AND p.reader_digest=%s
                LEFT JOIN cloud_samples s ON s.account=a.id
                WHERE a.id=%s ORDER BY s.provider
            """, (credential(authorization, "r_"), account))).fetchall()
        if not rows:
            raise HTTPException(401, "Unauthorized")
        first = rows[0]
        display = DisplayState(settings=first["display"], updated_at=first["display_at"]) if first["display"] else None
        return PhoneView(display=display, readings=[
            Sample(provider=r["provider"], used_percent=r["used_percent"],
                   reset_at=r["reset_at"], observed_at=r["observed_at"]) for r in rows if r["provider"] is not None
        ])

    @app.put("/v1/display")
    async def write_display(body: DisplaySettings, request: Request, authorization: AUTH = None):
        state = request.app.state
        async with state.pool.connection() as conn:
            account = await owner(conn, authorization)
            value = Jsonb(body.model_dump(mode="json"))
            changed = await (await conn.execute("""
                UPDATE cloud_accounts SET display=%s,display_at=clock_timestamp(),revision=revision+1
                WHERE id=%s AND display IS DISTINCT FROM %s RETURNING id
            """, (value, account, value))).fetchone() is not None
        if changed:
            await wake(state)
        return {"changed": changed}

    @app.put("/v1/snapshot")
    async def write_sample(body: Sample, request: Request, authorization: AUTH = None):
        if body.observed_at.timestamp() > datetime.now(UTC).timestamp() + 60 or body.reset_at <= body.observed_at:
            raise HTTPException(422, "Invalid observation window")
        state = request.app.state
        async with state.pool.connection() as conn:
            account = await owner(conn, authorization)
            existing = await (await conn.execute("SELECT used_percent,reset_at,observed_at FROM cloud_samples "
                                                 "WHERE account=%s AND provider=%s", (account, body.provider))).fetchone()
            if existing and existing["observed_at"] >= body.observed_at:
                return {"stored": False, "changed": False}
            changed = not existing or existing["used_percent"] != body.used_percent or existing["reset_at"] != body.reset_at
            await conn.execute("""
                INSERT INTO cloud_samples (account,provider,used_percent,reset_at,observed_at) VALUES (%s,%s,%s,%s,%s)
                ON CONFLICT (account,provider) DO UPDATE SET used_percent=EXCLUDED.used_percent,
                reset_at=EXCLUDED.reset_at,observed_at=EXCLUDED.observed_at
            """, (account, body.provider, body.used_percent, body.reset_at, body.observed_at))
            if changed:
                await conn.execute("UPDATE cloud_accounts SET revision=revision+1 WHERE id=%s", (account,))
        if changed:
            await wake(state)
        return {"stored": True, "changed": changed}

    @app.put("/v1/widgets/{installation}", status_code=204)
    async def register(installation: UUID, body: CloudWidgetRegistration, request: Request, authorization: AUTH = None):
        state = request.app.state
        async with state.pool.connection() as conn:
            account, ident = await phone(conn, authorization)
            if ident != installation:
                raise HTTPException(404, "Unknown device")
            reader = credential(authorization, "r_")
            previous = await (await conn.execute("""
                SELECT push_token,widget_sequence FROM cloud_phones
                WHERE id=%s AND reader_digest=%s FOR UPDATE
            """, (ident, reader))).fetchone()
            if previous is None:
                raise HTTPException(401, "Unauthorized")
            sequence = previous["widget_sequence"] or 0
            if body.sequence is not None:
                if body.sequence == sequence and body.token == previous["push_token"]:
                    return Response(status_code=204)
                if body.sequence != sequence + 1:
                    return JSONResponse(status_code=409, content={"sequence": sequence})
            await conn.execute("""
                UPDATE cloud_phones p SET push_token=%s, widget_sequence=%s,
                delivered_revision=CASE WHEN p.push_token IS DISTINCT FROM %s
                    THEN GREATEST(a.revision-1,0) ELSE p.delivered_revision END,
                retry_at=CASE WHEN p.push_token IS DISTINCT FROM %s THEN now() ELSE p.retry_at END
                FROM cloud_accounts a WHERE p.account=a.id AND a.id=%s AND p.id=%s
                AND p.reader_digest=%s
            """, (body.token, sequence + 1, body.token, body.token, account, ident, reader))
        if body.token:
            await wake(state)
        return Response(status_code=204)

    return app


app = create_app()
