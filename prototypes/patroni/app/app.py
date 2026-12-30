"""The app: takes orders and shows them. DRIVER and STYLE choose how it connects (db.py).

LOOKUP is what it does when an order with the same idempotency key has been saved before:
write   touches that order and commits, so that the answer waits for a second site, like that of a new order
read    only reads it. That is what one would write first, and it can confirm an order that is lost later: the order may
        be saved on the leader alone, if the first try was given up while its commit waited for a second site

READS=standby shows orders from a standby, through the connection pool. That is the only change that an app needs for it.
"""
import asyncio, os

from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel
from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Session

from db import GIVE_UP, make_engine
from models import Item, Order, Product

DRIVER, STYLE, LOOKUP = os.environ["DRIVER"], os.environ["STYLE"], os.environ.get("LOOKUP", "write")
engine = make_engine(DRIVER, STYLE)
for_reading = engine.execution_options(postgresql_readonly=True) if os.environ.get("READS") == "standby" else engine
app = FastAPI()


class NewOrder(BaseModel):
    ref: str
    product_id: int
    quantity: int = 1


def create_order(s: Session, body: NewOrder, key: str | None):
    order = Order(ref=body.ref, idempotency_key=key)
    s.add(order)
    try:
        s.flush()
    except IntegrityError:  # this click has been saved before: answer with that order instead of making a second one
        s.rollback()
        if LOOKUP == "read":
            return s.scalars(select(Order.id).where(Order.idempotency_key == key)).one()
        order_id = s.scalars(update(Order).where(Order.idempotency_key == key).values(idempotency_key=key).returning(Order.id)).one()
        s.commit()
        return order_id
    s.add(Item(order_id=order.id, product_id=body.product_id, quantity=body.quantity))
    s.execute(update(Product).where(Product.id == body.product_id).values(stock=Product.stock - body.quantity))
    order_id = order.id
    s.commit()
    return order_id


def read_order(s: Session, order_id: int):
    return s.scalars(select(Order.ref).where(Order.id == order_id)).one_or_none()


if DRIVER == "psycopg":
    def call(f, *args, engine=engine):
        with Session(engine) as s:
            return f(s, *args)

    @app.post("/orders")
    def post_order(body: NewOrder, idempotency_key: str | None = Header(None)):
        return {"id": call(create_order, body, idempotency_key)}

    @app.get("/orders/{order_id}")
    def get_order(order_id: int):
        return found(call(read_order, order_id, engine=for_reading))
else:
    async def call(f, *args, engine=engine):
        async with asyncio.timeout(GIVE_UP if STYLE == "tuned" else None):
            async with AsyncSession(engine) as s:
                return await s.run_sync(f, *args)

    @app.post("/orders")
    async def post_order(body: NewOrder, idempotency_key: str | None = Header(None)):
        return {"id": await call(create_order, body, idempotency_key)}

    @app.get("/orders/{order_id}")
    async def get_order(order_id: int):
        return found(await call(read_order, order_id, engine=for_reading))


def found(ref):
    if ref is None:
        raise HTTPException(404)
    return {"ref": ref}


@app.exception_handler(Exception)
async def failed(request: Request, e: Exception):  # what an app would answer with a plain 500; the test wants the reason
    return JSONResponse({"error": f"{type(e).__name__}: {e}"[:300]}, status_code=500)
