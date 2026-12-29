# pgBattery at a pinned commit (it has no releases), on stock Postgres 18. The build takes several minutes.
FROM rust:1.100 AS build
ARG COMMIT=318eedf1a874a4aeba3f08a371f50efb1c44efbe
RUN apt-get update && apt-get install -y --no-install-recommends libclang-dev clang && rm -rf /var/lib/apt/lists/*
RUN git init -q /src && cd /src && git fetch -q --depth 1 https://github.com/electricapp/pgbattery ${COMMIT} && git checkout -q FETCH_HEAD
WORKDIR /src
RUN cargo build --profile ci --locked -j 6 && cp target/ci/pgbattery /pgbattery

FROM postgres:18
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iputils-ping procps curl && rm -rf /var/lib/apt/lists/*
COPY --from=build /pgbattery /usr/local/bin/pgbattery
COPY node.sh /usr/local/bin/node.sh
RUN sed -i 's/\r$//' /usr/local/bin/node.sh && chmod +x /usr/local/bin/node.sh
ENTRYPOINT ["node.sh"]
