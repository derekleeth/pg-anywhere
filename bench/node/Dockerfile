# The official Postgres image, unmodified, plus tc and ping. pgbench is already in it.
ARG BASE_IMAGE=postgres:19
FROM ${BASE_IMAGE}
RUN command -v tc >/dev/null && command -v ping >/dev/null || \
  { apt-get update && apt-get install -y --no-install-recommends iproute2 iputils-ping && rm -rf /var/lib/apt/lists/*; }
COPY node.sh net.sh case.sh lag.sh /usr/local/bin/
COPY init-leader.sh /docker-entrypoint-initdb.d/10-bench.sh
RUN chmod +x /usr/local/bin/node.sh /usr/local/bin/net.sh /usr/local/bin/case.sh /usr/local/bin/lag.sh
ENTRYPOINT ["node.sh"]
