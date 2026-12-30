"""How the app connects. STYLE is the thing under test:

plain   only the connection string knows about the three servers, everything else is SQLAlchemy's default
tuned   the same, plus the settings that make an app notice a dead or silent server
"""
import asyncio, os
from urllib.parse import urlencode

import asyncpg
from sqlalchemy import create_engine
from sqlalchemy.ext.asyncio import create_async_engine

HOSTS = os.environ.get("DB_HOSTS", "10.77.100.11,10.77.100.12,10.77.100.13").split(",")  # the local server first
USER, PASSWORD, NAME = "app", os.environ["APP_PASSWORD"], os.environ.get("DB_NAME", "shop")
PORT = int(os.environ.get("DB_PORT", 5432))  # 6432 is the connection pool, which finds the leader itself
ATTRS = {"target_session_attrs": "read-write"} if PORT == 5432 else {}
GIVE_UP = float(os.environ.get("GIVE_UP", 10))  # seconds after which a tuned app stops waiting for an answer


def url(driver, **options):
    q = [("host", f"{h}:{PORT}") for h in HOSTS] + [*ATTRS.items(), *options.items()]
    return f"postgresql+{driver}://{USER}:{PASSWORD}@/{NAME}?{urlencode(q)}"


# libpq's settings: give up on a server that doesn't accept a connection, or that stops acknowledging what we send.
LIBPQ = {"connect_timeout": 2, "tcp_user_timeout": 5000, "keepalives_idle": 5, "keepalives_interval": 2, "keepalives_count": 3}


async def asyncpg_connect():
    """asyncpg's own timeout covers the whole list of servers, so a dead first one uses it up. This gives each its own."""
    error = None
    for host in HOSTS:
        try:
            return await asyncpg.connect(host=host, port=PORT, user=USER, password=PASSWORD, database=NAME, timeout=2,
                                         command_timeout=GIVE_UP, **ATTRS)
        except (OSError, asyncio.TimeoutError, asyncpg.PostgresError, asyncpg.InterfaceError, asyncpg.InternalClientError) as e:
            error = e
    raise ConnectionError(f"no server accepts writes: {type(error).__name__}: {error}")


def make_engine(driver, style):
    """driver: psycopg (sync), psycopg-async or asyncpg"""
    if style == "plain":
        return create_engine(url("psycopg")) if driver == "psycopg" else create_async_engine(url(driver.split("-")[0]))
    pool = {"pool_pre_ping": True, "pool_timeout": 5}
    if driver == "psycopg":
        return create_engine(url("psycopg", **LIBPQ), **pool)
    if driver == "psycopg-async":
        return create_async_engine(url("psycopg", **LIBPQ), **pool)
    return create_async_engine("postgresql+asyncpg://", async_creator=asyncpg_connect, **pool)
