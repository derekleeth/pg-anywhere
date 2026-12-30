# The bundle: stock Postgres 18, Patroni, etcd and pgBackRest, and Garage with Caddy for the backup storage, and
# PgDog for connection pooling. pgha starts and watches them. Versions are pinned together.
FROM dxflrs/garage:v2.6.0@sha256:4b5a318fc9fe2fbec5d3af590eeafe05d83492e6411266fa0b9e215c20264013 AS garage
FROM caddy:2.11.9-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0 AS caddy
FROM postgres:18
ARG PATRONI=5.0.0-1.pgdg13+1
ARG PGBACKREST=2.60.2-1.pgdg13+1
ARG ETCD=v3.7.5
ARG ETCD_SHA256=c94423a71b2fd7ce4f291968ae7d7bc76194ee16b99d2d8a83001f25f64712b4
ADD --checksum=sha256:${ETCD_SHA256} \
  https://github.com/etcd-io/etcd/releases/download/${ETCD}/etcd-${ETCD}-linux-amd64.tar.gz /tmp/etcd.tgz
ARG PGDOG=v0.1.69
ARG PGDOG_SHA256=607a44d0a78a97ef84aaa2a36b12403fd5de53d2b93bde0dcdaf1b242b6efdf8
ADD --checksum=sha256:${PGDOG_SHA256} \
  https://github.com/pgdogdev/pgdog/releases/download/${PGDOG}/pgdog-${PGDOG}-x86_64-unknown-linux-gnu.tar.gz /tmp/pgdog.tgz
RUN apt-get update && \
  apt-get install -y --no-install-recommends patroni=${PATRONI} pgbackrest=${PGBACKREST} python3-etcd python3-psycopg2 ca-certificates iproute2 iputils-ping procps && \
  tar -xzf /tmp/etcd.tgz -C /usr/local/bin --strip-components=1 --no-same-owner --wildcards '*/etcd' '*/etcdctl' && \
  tar -xzf /tmp/pgdog.tgz -C /usr/local/bin --strip-components=1 --no-same-owner --wildcards '*/pgdog' && \
  rm -rf /var/lib/apt/lists/* /tmp/etcd.tgz /tmp/pgdog.tgz
COPY --from=garage /garage /usr/local/bin/garage
COPY --from=caddy /usr/bin/caddy /usr/local/bin/caddy
COPY pgha /usr/local/bin/pgha
RUN sed -i 's/\r$//' /usr/local/bin/pgha && chmod +x /usr/local/bin/pgha
# DELAYS is only for the simulation.
ENTRYPOINT ["sh", "-c", "[ -z \"$DELAYS\" ] || bash /net.sh sites $DELAYS || exit 1; exec pgha run"]
