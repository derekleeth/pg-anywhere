"""An index built without blocking writes, which can't run in a transaction. SAFE=1 first removes what a broken try left."""
import os

from alembic import op

revision, down_revision = "0003", "0002"


def upgrade():
    with op.get_context().autocommit_block():
        if os.environ.get("SAFE", "1") == "1":
            op.execute("DROP INDEX CONCURRENTLY IF EXISTS orders_created")
        op.execute("CREATE INDEX CONCURRENTLY orders_created ON orders (created_at)")


def downgrade():
    op.drop_index("orders_created")
