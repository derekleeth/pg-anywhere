"""A slow migration in one transaction: a new column, filled for every order."""
import os

import sqlalchemy as sa
from alembic import op

revision, down_revision = "0002", "0001"


def upgrade():
    op.add_column("orders", sa.Column("note", sa.Text))
    op.execute("UPDATE orders SET note = 'ref ' || ref")
    op.execute(f"SELECT pg_sleep({float(os.environ.get('SLOW', 0))})")  # so that a test can hit the middle of it


def downgrade():
    op.drop_column("orders", "note")
