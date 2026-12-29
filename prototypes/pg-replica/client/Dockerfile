FROM python:3.13-slim-trixie
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iputils-ping postgresql-client && rm -rf /var/lib/apt/lists/* && \
  pip install --no-cache-dir "psycopg[binary]" psycopg2-binary asyncpg "sqlalchemy[asyncio]"
CMD ["sh", "-c", "bash /net.sh sites $DELAYS && exec sleep infinity"]
