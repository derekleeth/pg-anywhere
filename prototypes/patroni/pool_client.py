"""The app side of pool.sh. pool_client.py <test> [arguments]"""
import asyncio, os, sys, threading, time, uuid

PW = os.environ["APP_PASSWORD"]
HOST = "10.77.100.11"
dsn = lambda port=6432, host=HOST, user="app", pw=PW, db="postgres", more="": f"host={host} port={port} user={user} password={pw} dbname={db} connect_timeout=5 {more}"
failed = 0


def check(ok, what, detail=""):
    global failed
    failed += not ok
    print(("PASS" if ok else "FAIL") + f": {what}" + (f" ({detail})" if detail != "" else ""), flush=True)


def many(port, clients=500, seconds=15):
    """That many apps connect and stay connected, each with a short write now and then."""
    import asyncpg
    ok, errors, lat = 0, {}, []

    async def one(i):
        nonlocal ok
        try:
            async with sem:  # 50 log in at a time
                c = await asyncpg.connect(host=HOST, port=port, user="app", password=PW, database="postgres", timeout=30, ssl=ctx)
        except Exception as e:
            errors[str(e)[:80] or type(e).__name__] = errors.get(str(e)[:80] or type(e).__name__, 0) + 1
            return
        end = time.time() + seconds
        await asyncio.sleep(i / clients)
        while time.time() < end:
            t = time.time()
            try:
                async with c.transaction():
                    await c.execute("INSERT INTO writes (id, driver) VALUES ($1, 'many')", uuid.uuid4().hex)
                ok += 1
                lat.append(time.time() - t)
            except Exception as e:
                errors[str(e)[:80] or type(e).__name__] = errors.get(str(e)[:80] or type(e).__name__, 0) + 1
                break
            await asyncio.sleep(1)
        await c.close()

    async def go():
        await asyncio.gather(*(one(i) for i in range(clients)))
    import ssl
    sem = asyncio.Semaphore(50)
    ctx = ssl.create_default_context(cafile="/public/ca.crt")
    asyncio.run(go())
    lat.sort()
    print(f"port {port}: {clients} connections wanted, {clients - sum(errors.values())} worked, {ok} commits, "
          f"p50 {lat[len(lat) // 2] * 1000:.0f} ms, p99 {lat[len(lat) * 99 // 100] * 1000:.0f} ms; errors: {errors or 'none'}")
    return errors


def compat():
    import psycopg
    from sqlalchemy import create_engine, text, Column, Integer, String
    from sqlalchemy.ext.asyncio import create_async_engine
    from sqlalchemy.orm import declarative_base, Session
    where = "SELECT host(inet_server_addr()), pg_is_in_recovery()"
    for name, url in (("psycopg", "postgresql+psycopg"), ("psycopg2", "postgresql+psycopg2")):
        e = create_engine(f"{url}://app:{PW}@{HOST}:6432/postgres", pool_pre_ping=True, pool_size=10)
        ro = e.execution_options(postgresql_readonly=True)
        with e.connect() as c:
            check(not c.execute(text(where)).one()[1], f"SQLAlchemy with {name}: a normal read goes to the leader")
        with ro.connect() as c:
            check(c.execute(text(where)).one()[1], f"SQLAlchemy with {name}: a read on the read-only engine goes to a standby")
            try:
                c.execute(text("INSERT INTO writes (id, driver) VALUES ('x', 'x')"))
                check(False, "a write on the read-only engine is refused")
            except Exception as x:
                check("read-only" in str(x), f"SQLAlchemy with {name}: a write on the read-only engine is refused")
        # The same statement often, from several threads: prepared statements that move between server connections.
        errs = []

        def loop(n):
            try:
                for i in range(200):
                    with (ro if i % 2 else e).connect() as c:
                        r = c.execute(text("SELECT :a + :b, :c"), {"a": i, "b": n, "c": f"{n}-{i}"}).one()
                        assert r == (i + n, f"{n}-{i}"), r
            except Exception as x:
                errs.append(repr(x)[:200])
        ts = [threading.Thread(target=loop, args=(n,)) for n in range(10)]
        [t.start() for t in ts], [t.join() for t in ts]
        check(not errs, f"SQLAlchemy with {name}: 2,000 repeated statements in 10 threads, on both engines", errs[:1] or "")

    async def a():
        from sqlalchemy.ext.asyncio import AsyncSession
        e = create_async_engine(f"postgresql+asyncpg://app:{PW}@{HOST}:6432/postgres", pool_pre_ping=True, pool_size=10, connect_args={"ssl": "require"})
        ro = e.execution_options(postgresql_readonly=True)
        async with e.connect() as c:
            check(not (await c.execute(text(where))).one()[1], "SQLAlchemy with asyncpg: a normal read goes to the leader")
        async with ro.connect() as c:
            check((await c.execute(text(where))).one()[1], "SQLAlchemy with asyncpg: a read on the read-only engine goes to a standby")
        errs = []

        async def loop(n):
            try:
                for i in range(200):
                    async with (ro if i % 2 else e).connect() as c:
                        r = (await c.execute(text("SELECT CAST(:a AS int) + CAST(:b AS int), CAST(:c AS text)"), {"a": i, "b": n, "c": f"{n}-{i}"})).one()
                        assert r == (i + n, f"{n}-{i}"), r
            except Exception as x:
                errs.append(repr(x)[:200])
        await asyncio.gather(*(loop(n) for n in range(10)))
        check(not errs, "SQLAlchemy with asyncpg: 2,000 repeated statements in 10 tasks, on both engines", errs[:1] or "")
    asyncio.run(a())

    # What one app leaves behind must not reach another one. 60 connections share 25 database connections.
    cs = [psycopg.connect(dsn(), autocommit=True) for _ in range(60)]
    cs[0].execute("SET statement_timeout = '1234ms'")
    cs[0].execute("SET search_path = pg_catalog")
    seen = {c.execute("SHOW statement_timeout").fetchone()[0] for c in cs[1:]}
    check(seen == {"0"}, "a SET by one app doesn't reach the others", seen)
    check(cs[0].execute("SHOW statement_timeout").fetchone()[0] == "1234ms", "and stays with the app that did it")
    cs[1].execute("BEGIN"), cs[1].execute("SET LOCAL work_mem = '5MB'"), cs[1].execute("COMMIT")
    check(len({c.execute("SHOW work_mem").fetchone()[0] for c in cs}) == 1, "a SET LOCAL ends with its transaction")
    # Losing an app in the middle of a transaction
    c = cs[2]
    c.execute("BEGIN"), c.execute("INSERT INTO writes (id, driver) VALUES ('half', 'half')")
    os.close(c.fileno())
    time.sleep(1)
    check(cs[3].execute("SELECT count(*) FROM writes WHERE id = 'half'").fetchone()[0] == 0, "an app that dies in a transaction leaves nothing behind")
    for c in cs[4:30]:  # a session lock that is left behind would block the others
        assert c.execute("SELECT 1").fetchone() == (1,)
    # A migration lock, as in app/migrations/env.py
    cs[5].execute("SELECT pg_advisory_lock(42)")
    got = [c.execute("SELECT pg_try_advisory_lock(42)").fetchone()[0] for c in cs[6:30]]
    check(not any(got), "a session advisory lock of one app keeps 24 others out")
    cs[5].execute("SELECT pg_advisory_unlock(42)")
    check(cs[7].execute("SELECT pg_try_advisory_lock(42)").fetchone()[0], "and is free again once it's unlocked")
    cs[7].close()
    time.sleep(1)
    check(cs[8].execute("SELECT pg_try_advisory_lock(42)").fetchone()[0], "or once its holder is gone")


def alembic():
    import subprocess
    d = f"/tmp/al-{os.getpid()}"
    subprocess.run(["rm", "-f", "/tmp/alembic.ini"])
    subprocess.run(["alembic", "init", d + "/m"], cwd="/tmp", capture_output=True, check=True)
    ini = "/tmp/alembic.ini"
    s = open(ini).read()
    s = "\n".join(l if not l.startswith("sqlalchemy.url") else f"sqlalchemy.url = postgresql+psycopg://owner1:{PW}@{HOST}:6432/shop" for l in s.splitlines())
    open(ini, "w").write(s)
    ids = ["a1", "b2"]
    body = ["op.create_table('t', sa.Column('id', sa.Integer, primary_key=True), sa.Column('v', sa.String))",
            "with op.get_context().autocommit_block():\n        op.create_index('t_v', 't', ['v'], postgresql_concurrently=True)"]
    for i, (r, b) in enumerate(zip(ids, body)):
        open(f"{d}/m/versions/{r}.py", "w").write(
            f"import sqlalchemy as sa\nfrom alembic import op\nrevision = '{r}'\ndown_revision = {repr(ids[i - 1]) if i else None}\n\ndef upgrade():\n    {b}\n\ndef downgrade():\n    pass\n")
    p = subprocess.run(["alembic", "-c", ini, "upgrade", "head"], cwd="/tmp", capture_output=True, text=True)
    import psycopg
    with psycopg.connect(dsn(user="owner1", db="shop"), autocommit=True) as c:
        v = c.execute("SELECT version_num FROM alembic_version").fetchone()
        ix = c.execute("SELECT indisvalid FROM pg_index WHERE indexrelid = 't_v'::regclass").fetchone()
    check(p.returncode == 0 and v == ("b2",) and ix == (True,), "Alembic creates a table and an index CONCURRENTLY through the pool", p.stderr[-200:] if p.returncode else "")


def cancel(seconds=20):
    """Apps that cancel all the time, beside others that commit while no standby confirms anything. A commit that
    is waiting for a standby must never be told that it is done because of somebody else's cancel."""
    import psycopg
    end, acks, warned, cancels, stop = time.time() + seconds, [], [], [0], threading.Event()

    def committer(n):
        while time.time() < end:
            rid = uuid.uuid4().hex
            try:
                with psycopg.connect(dsn(), autocommit=True) as c:
                    c.add_notice_handler(lambda d: warned.append(d.message_primary))
                    c.execute(f"INSERT INTO writes (id, driver) VALUES ('{rid}', 'cancel')")
                    acks.append((time.time(), rid))
            except Exception:
                time.sleep(0.2)

    def canceller(n):
        c = None
        while time.time() < end:
            try:
                c = c if c and not c.closed else psycopg.connect(dsn(), autocommit=True)
                t = threading.Timer(0.012 + 0.001 * (n % 7), quiet, [c.cancel])  # just before, or just too late
                t.start()
                try:
                    c.execute("SELECT pg_sleep(0.02)")
                except psycopg.errors.QueryCanceled:
                    cancels[0] += 1
                t.join()
            except Exception:
                c = None
                time.sleep(0.05)
    ts = [threading.Thread(target=committer, args=(n,), daemon=True) for n in range(5)] + [threading.Thread(target=canceller, args=(n,), daemon=True) for n in range(12)]
    [t.start() for t in ts], time.sleep(seconds + 1)
    print(f"{cancels[0]} statements were cancelled")
    open("/tmp/acks", "w").write("\n".join(f"{t} {r}" for t, r in acks))
    print(f"commits acknowledged: {len(acks)}; warnings about a cancelled wait: {len([w for w in warned if 'cancel' in w])}")
    sys.stdout.flush()
    os._exit(0)


def leave():
    """While no standby confirms anything: an app that gives up on its COMMIT and disconnects."""
    import psycopg
    look = psycopg.connect(dsn(port=5432), autocommit=True)
    for port, name in ((5432, "directly"), (6432, "through the pool")):
        rid = uuid.uuid4().hex
        c = psycopg.connect(dsn(port=port))
        c.execute(f"INSERT INTO writes (id, driver) VALUES ('{rid}', 'leave')")
        threading.Thread(target=lambda: [None for _ in [0] if not quiet(c.commit)], daemon=True).start()
        time.sleep(1)
        os.dup2(os.open("/dev/null", os.O_RDWR), c.fileno())  # the connection ends without a word
        time.sleep(4)
        n = look.execute(f"SELECT count(*) FROM writes WHERE id = '{rid}'").fetchone()[0]
        check(n == 0, f"connected {name}: the row stays invisible until a standby has it")
    sys.stdout.flush()
    os._exit(bool(failed))


def quiet(f):
    try:
        f()
    except Exception:
        pass


def login(user, pw, db):
    import psycopg
    try:
        with psycopg.connect(dsn(user=user, pw=pw, db=db)) as c:
            c.execute("SELECT 1")
        print("ok")
    except Exception as e:
        print("refused:", str(e).strip().splitlines()[-1][:150])


t, args = sys.argv[1], sys.argv[2:]
globals()[t](*(int(a) if a.isdigit() else a for a in args))
sys.exit(bool(failed))
