"""LOCK=try makes a second app instance wait until the first has finished migrating. LOCK=wait does it in the obvious way,
which deadlocks with CREATE INDEX CONCURRENTLY: that waits for all open transactions, and so for the one that waits for the
lock. LOCK=no doesn't lock.
"""
import os, time

from alembic import context
from sqlalchemy import create_engine, pool, text

from db import LIBPQ, url
from models import Base

engine = create_engine(os.environ.get("ALEMBIC_URL") or url("psycopg", **LIBPQ), poolclass=pool.NullPool)
with engine.connect() as connection:
    lock = os.environ.get("LOCK", "try")
    if lock == "wait":
        connection.execute(text("SELECT pg_advisory_lock(727274)"))
        connection.commit()
    elif lock == "try":
        while not connection.scalar(text("SELECT pg_try_advisory_lock(727274)")):
            connection.commit()  # no transaction stays open while waiting
            time.sleep(0.5)
        connection.commit()  # ends the transaction, not the lock, so that Alembic can manage its own
    context.configure(connection=connection, target_metadata=Base.metadata, transaction_per_migration=True)
    with context.begin_transaction():
        context.run_migrations()
