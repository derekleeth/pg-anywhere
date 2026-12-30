"""Checks SQLAlchemy with three drivers, and Alembic, against any endpoint:

    APP_PASSWORD=... DB_HOSTS=<server>[,<server>...] DB_NAME=<empty database> python compat.py

The role "app" must own the database. TLS follows PGSSLMODE and PGSSLROOTCERT. It removes its tables again.
"""
import asyncio, os, subprocess, sys

from sqlalchemy import create_engine, text
from sqlalchemy.exc import DBAPIError
from sqlalchemy.ext.asyncio import create_async_engine

from db import url

failures = 0


def check(what, ok, detail=""):
    global failures
    failures += not ok
    print(f"{'PASS' if ok else 'FAIL'}: {what}{'' if ok else ': ' + str(detail)[-300:]}", flush=True)


def refused(c, sql):
    try:
        c.execute(text(sql))
        return False
    except DBAPIError as e:
        return "read-only transaction" in str(e)


def steps(driver, connect):
    """connect(f, **options) calls f with a connection"""
    connect(lambda c: (c.execute(text("INSERT INTO compat (driver) VALUES (:d)"), {"d": driver}), c.commit()))
    n = connect(lambda c: c.scalar(text("SELECT count(*) FROM compat WHERE driver = :d"), {"d": driver}))
    check(f"{driver}: write, then read it", n == 1, n)
    check(f"{driver}: a read-only transaction reads", connect(lambda c: c.scalar(text("SELECT count(*) FROM compat")), postgresql_readonly=True) > 0)
    check(f"{driver}: a read-only transaction refuses to write", connect(lambda c: refused(c, "DELETE FROM compat"), postgresql_readonly=True))
    pid = connect(lambda c: c.scalar(text("SELECT pg_backend_pid()")))
    with admin.connect() as a:
        a.execute(text("SELECT pg_terminate_backend(:p, 5000)"), {"p": pid})
    try:
        new = connect(lambda c: c.scalar(text("SELECT pg_backend_pid()")))
        check(f"{driver}: pool_pre_ping replaces a connection that the server closed", new != pid, new)
    except DBAPIError as e:
        check(f"{driver}: pool_pre_ping replaces a connection that the server closed", False, e)


async def async_steps(driver):
    engine = create_async_engine(url(driver), pool_pre_ping=True, pool_size=1)

    async def run(f, **options):
        async with engine.connect() as c:
            if options:
                await c.execution_options(**options)
            return await c.run_sync(f)
    loop = asyncio.get_running_loop()
    await asyncio.to_thread(steps, driver, lambda f, **o: asyncio.run_coroutine_threadsafe(run(f, **o), loop).result())
    await engine.dispose()


def alembic(*args, **env):
    return subprocess.Popen(["alembic", *args], env={**os.environ, **env}, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)


def finish(p):
    out = p.communicate()[0]
    return p.returncode, out


admin = create_engine(url("psycopg"), isolation_level="AUTOCOMMIT")
one = lambda sql: admin.connect().scalar(text(sql))
print(one("SELECT version()").split(" on ")[0])
with admin.connect() as c:
    c.execute(text("CREATE TABLE compat (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, driver text)"))
try:
    for driver in ("psycopg", "psycopg2"):
        engine = create_engine(url(driver), pool_pre_ping=True, pool_size=1)

        def connect(f, **options):
            with engine.connect() as c:
                return f(c.execution_options(**options) if options else c)
        steps(driver, connect)
        engine.dispose()
    asyncio.run(async_steps("asyncpg"))
finally:
    with admin.connect() as c:
        c.execute(text("DROP TABLE compat"))

code, out = finish(alembic("upgrade", "0002"))
check("Alembic: tables and a filled column, each in a transaction", code == 0 and one("SELECT version_num FROM alembic_version") == "0002", out)
code, out = finish(alembic("upgrade", "0003"))
valid = one("SELECT indisvalid FROM pg_index WHERE indexrelid = to_regclass('orders_created')")
check("Alembic: CREATE INDEX CONCURRENTLY outside a transaction", code == 0 and valid is True, out)
code, out = finish(alembic("downgrade", "base"))
check("Alembic: downgrade to nothing", code == 0 and one("SELECT to_regclass('orders')") is None, out)
both = [finish(p) for p in [alembic("upgrade", "head", SLOW="1"), alembic("upgrade", "head", SLOW="1")]]
check("Alembic: two instances at once, with an advisory lock", [b[0] for b in both] == [0, 0], both)
finish(alembic("downgrade", "base"))
with admin.connect() as c:
    c.execute(text("DROP TABLE alembic_version"))
print("all passed" if not failures else f"{failures} failed")
sys.exit(bool(failures))
