"""Writes rows through a multi-host connection string and logs what the app was told about each one.

    writer.py <seconds> <log.csv> [--drivers a,b] [--workers 2] [--hosts 1,2,3] [--statement-timeout ms]
                                 [--give-up 5] [--port 6432]

Each row has an ID made here, so afterwards `check.py` can look for every acknowledged one.
Outcomes: ack (COMMIT succeeded), unknown (COMMIT was sent and failed), fail (failed before COMMIT).
Nothing is retried. After an error the raw drivers reconnect; with SQLAlchemy that is left to its pool, as in an app.
"""
import argparse, asyncio, os, threading, time, uuid

ap = argparse.ArgumentParser()
ap.add_argument("seconds", type=float)
ap.add_argument("log")
ap.add_argument("--drivers", default="psycopg,psycopg2,asyncpg,sa-psycopg,sa-asyncpg")
ap.add_argument("--workers", type=int, default=2)
ap.add_argument("--hosts", default="1,2,3")
ap.add_argument("--statement-timeout", type=int, default=0)
ap.add_argument("--give-up", type=int, default=0, help="seconds after which the app stops waiting for a silent server")
ap.add_argument("--port", type=int, default=5432, help="6432 is the connection pool of the Patroni bundle")
a = ap.parse_args()

HOSTS = [f"10.77.100.1{n}" for n in a.hosts.split(",")]
PW = os.environ["APP_PASSWORD"]
SQL = "INSERT INTO writes (id, driver) VALUES ('{}', '{}')"
END = time.time() + a.seconds
# The pool finds the leader itself. It can also call itself read-only for long after a failover, so don't ask for that there.
ATTRS = "target_session_attrs=read-write" if a.port == 5432 else ""
OPTS = f"-c statement_timeout={a.statement_timeout}" if a.statement_timeout else ""
DSN = (f"host={','.join(HOSTS)} port={a.port} user=app password={PW} dbname=postgres "
       f"{ATTRS} connect_timeout=2 options='{OPTS}'"
       + (f" tcp_user_timeout={a.give_up * 1000}" if a.give_up else ""))
log = open(a.log, "w", buffering=1)
log.write("start,end,driver,worker,id,outcome,error\n")
lock = threading.Lock()


def record(t0, driver, worker, rid, outcome, err=None):
    msg = f"{type(err).__name__}: {err}".split("\n")[0].replace(",", ";")[:160] if err else ""
    with lock:
        log.write(f"{t0:.4f},{time.time():.4f},{driver},{worker},{rid},{outcome},{msg}\n")


def raw_sync(driver, worker):
    if driver == "psycopg":
        import psycopg as mod
    else:
        import psycopg2 as mod
    conn = None
    while time.time() < END:
        rid, t0, stage = uuid.uuid4().hex, time.time(), "fail"
        try:
            if conn is None:
                conn = mod.connect(DSN)
            cur = conn.cursor()
            cur.execute(SQL.format(rid, driver))
            stage = "unknown"
            conn.commit()
            record(t0, driver, worker, rid, "ack")
        except Exception as e:
            record(t0, driver, worker, rid, stage, e)
            try:
                conn and conn.close()
            except Exception:
                pass
            conn = None
            time.sleep(0.1)


def sa_sync(engine, driver, worker):
    from sqlalchemy import text
    while time.time() < END:
        rid, t0, stage = uuid.uuid4().hex, time.time(), "fail"
        try:
            with engine.connect() as c:
                c.execute(text(SQL.format(rid, driver)))
                stage = "unknown"
                c.commit()
            record(t0, driver, worker, rid, "ack")
        except Exception as e:
            record(t0, driver, worker, rid, stage, e)
            time.sleep(0.1)


async def raw_asyncpg(driver, worker):
    import asyncpg
    conn = None
    while time.time() < END:
        rid, t0, stage = uuid.uuid4().hex, time.time(), "fail"
        try:
            if conn is None:
                settings = {"statement_timeout": str(a.statement_timeout)} if a.statement_timeout else None
                conn = await asyncpg.connect(host=HOSTS, port=[a.port] * len(HOSTS), user="app", password=PW,
                                             database="postgres", target_session_attrs="read-write" if ATTRS else "any", timeout=2,
                                             command_timeout=a.give_up or None,
                                             server_settings=settings)
            tx = conn.transaction()
            await tx.start()
            await conn.execute(SQL.format(rid, driver))
            stage = "unknown"
            await tx.commit()
            record(t0, driver, worker, rid, "ack")
        except Exception as e:
            record(t0, driver, worker, rid, stage, e)
            if conn:
                conn.terminate()
            conn = None
            await asyncio.sleep(0.1)


async def sa_async(engine, driver, worker):
    from sqlalchemy import text
    while time.time() < END:
        rid, t0, stage = uuid.uuid4().hex, time.time(), "fail"
        try:
            async with engine.connect() as c:
                await c.execute(text(SQL.format(rid, driver)))
                stage = "unknown"
                await c.commit()
            record(t0, driver, worker, rid, "ack")
        except Exception as e:
            record(t0, driver, worker, rid, stage, e)
            await asyncio.sleep(0.1)


async def run_async(driver):
    if driver == "asyncpg":
        await asyncio.gather(*(raw_asyncpg(driver, w) for w in range(a.workers)))
        return
    from sqlalchemy.ext.asyncio import create_async_engine
    q = "&".join(f"host={h}:{a.port}" for h in HOSTS)
    engine = create_async_engine(f"postgresql+asyncpg://app:{PW}@/postgres?{q}{"&" + ATTRS if ATTRS else ""}",
                                 pool_pre_ping=True, pool_size=a.workers, connect_args={"timeout": 2, "command_timeout": a.give_up or None})
    await asyncio.gather(*(sa_async(engine, driver, w) for w in range(a.workers)))


threads = []
for d in a.drivers.split(","):
    if d in ("psycopg", "psycopg2"):
        threads += [threading.Thread(target=raw_sync, args=(d, w), daemon=True) for w in range(a.workers)]
    elif d == "sa-psycopg":
        from sqlalchemy import create_engine
        q = "&".join(f"host={h}:{a.port}" for h in HOSTS)
        eng = create_engine(f"postgresql+psycopg://app:{PW}@/postgres?{q}{"&" + ATTRS if ATTRS else ""}&connect_timeout=2"
                            + (f"&tcp_user_timeout={a.give_up * 1000}" if a.give_up else ""),
                            pool_pre_ping=True, pool_size=a.workers)
        threads += [threading.Thread(target=sa_sync, args=(eng, d, w), daemon=True) for w in range(a.workers)]
    else:
        threads.append(threading.Thread(target=lambda d=d: asyncio.run(run_async(d)), daemon=True))
for t in threads:
    t.start()
for t in threads:
    t.join(max(0, END - time.time()) + 45)
log.flush()
os._exit(0)
