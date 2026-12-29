# Stock Postgres 18 plus the pg_replica package from its own apt repository, pinned by checksum.
# pg_replica 0.7.7 is only published for Postgres 18.
FROM postgres:18
ARG PGR_VERSION=0.7.7
ARG PGR_SHA256=e5c3713a83bc8b127a8ea505f0c003e83f9f0b1d28d0094cbea7e3538d4fb95e
ADD --checksum=sha256:${PGR_SHA256} \
  https://hyperiondb.github.io/hyperiondb/pool/main/postgresql-18-pg-replica_${PGR_VERSION}_amd64.deb /tmp/pgr/pgr.deb
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iputils-ping procps /tmp/pgr/pgr.deb && \
  rm -rf /var/lib/apt/lists/* /tmp/pgr
COPY node.sh /usr/local/bin/node.sh
RUN chmod +x /usr/local/bin/node.sh
ENTRYPOINT ["node.sh"]
