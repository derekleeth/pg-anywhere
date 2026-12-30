"""The tables, and 500 products."""
import sqlalchemy as sa
from alembic import op

revision, down_revision = "0001", None


def upgrade():
    op.create_table("products", sa.Column("id", sa.Integer, primary_key=True), sa.Column("stock", sa.Integer, nullable=False))
    op.create_table("orders", sa.Column("id", sa.BigInteger, sa.Identity(), primary_key=True), sa.Column("ref", sa.Text, nullable=False),
                    sa.Column("idempotency_key", sa.Text, unique=True),
                    sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now()))
    op.create_table("order_items", sa.Column("id", sa.BigInteger, sa.Identity(), primary_key=True),
                    sa.Column("order_id", sa.BigInteger, sa.ForeignKey("orders.id"), nullable=False, index=True),
                    sa.Column("product_id", sa.Integer, sa.ForeignKey("products.id"), nullable=False),
                    sa.Column("quantity", sa.Integer, nullable=False))
    op.execute("INSERT INTO products SELECT i, 1000000 FROM generate_series(1, 500) i")


def downgrade():
    for t in ("order_items", "orders", "products"):
        op.drop_table(t)
