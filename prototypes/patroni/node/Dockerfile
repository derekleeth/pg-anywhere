# The bundle: stock Postgres 18, Patroni, etcd and pgBackRest, started and watched by pgha. Versions are pinned together.
FROM postgres:18
ARG PATRONI=5.0.0-1.pgdg13+1
ARG PGBACKREST=2.60.2-1.pgdg13+1
ARG ETCD=v3.7.5
ARG ETCD_SHA256=c94423a71b2fd7ce4f291968ae7d7bc76194ee16b99d2d8a83001f25f64712b4
ADD --checksum=sha256:${ETCD_SHA256} \
  https://github.com/etcd-io/etcd/releases/download/${ETCD}/etcd-${ETCD}-linux-amd64.tar.gz /tmp/etcd.tgz
RUN apt-get update && \
  apt-get install -y --no-install-recommends patroni=${PATRONI} pgbackrest=${PGBACKREST} python3-etcd python3-psycopg2 iproute2 iputils-ping procps && \
  tar -xzf /tmp/etcd.tgz -C /usr/local/bin --strip-components=1 --no-same-owner --wildcards '*/etcd' '*/etcdctl' && \
  rm -rf /var/lib/apt/lists/* /tmp/etcd.tgz
COPY pgha /usr/local/bin/pgha
RUN sed -i 's/\r$//' /usr/local/bin/pgha && chmod +x /usr/local/bin/pgha
# DELAYS is only for the simulation.
ENTRYPOINT ["sh", "-c", "[ -z \"$DELAYS\" ] || bash /net.sh sites $DELAYS || exit 1; exec pgha run"]
