# A small web shop with the usual parts: FastAPI, SQLAlchemy and Alembic. Versions are pinned, so that a rerun tests the same.
FROM python:3.13-slim-trixie
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iputils-ping postgresql-client && rm -rf /var/lib/apt/lists/* && \
  pip install --no-cache-dir fastapi==0.170.6 uvicorn==0.58.0 httpx==0.29.0 "sqlalchemy[asyncio]==2.1.10" alembic==1.20.1 \
    "psycopg[binary]==3.3.11" psycopg2-binary==2.9.13 asyncpg==0.32.0
WORKDIR /shop
CMD ["sh", "-c", "[ -z \"$DELAYS\" ] || bash /net.sh sites $DELAYS || exit 1; exec python serve.py"]
