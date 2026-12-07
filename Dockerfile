# syntax=docker/dockerfile:1

FROM ghcr.io/dojoengine/katana:v1.7.1 AS katana

FROM rust:1-bookworm AS server
WORKDIR /build
COPY client/vendor/size-of /build/client/vendor/size-of
COPY server /build/server
WORKDIR /build/server
RUN cargo build --release

# Sozo 1.8.7 and Katana 1.7.1 need glibc 2.39. Ubuntu 24.04 has it.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl tar \
    && rm -rf /var/lib/apt/lists/*

ARG SCARB_VERSION=2.13.1
RUN curl -fsSL -o /tmp/scarb.tar.gz \
      "https://github.com/software-mansion/scarb/releases/download/v${SCARB_VERSION}/scarb-v${SCARB_VERSION}-x86_64-unknown-linux-gnu.tar.gz" \
    && tar -xzf /tmp/scarb.tar.gz -C /tmp \
    && cp /tmp/scarb-v${SCARB_VERSION}-x86_64-unknown-linux-gnu/bin/* /usr/local/bin/ \
    && rm -rf /tmp/scarb.tar.gz /tmp/scarb-v${SCARB_VERSION}-x86_64-unknown-linux-gnu

ARG SOZO_VERSION=1.8.7
RUN curl -fsSL -o /tmp/sozo.tar.gz \
      "https://github.com/dojoengine/dojo/releases/download/sozo%2Fv${SOZO_VERSION}/sozo_v${SOZO_VERSION}_linux_amd64.tar.gz" \
    && tar -xzf /tmp/sozo.tar.gz -C /usr/local/bin \
    && chmod +x /usr/local/bin/sozo \
    && rm /tmp/sozo.tar.gz

COPY --from=katana /usr/local/bin/katana /usr/local/bin/katana
COPY --from=server /build/server/target/release/astral-web /usr/local/bin/astral-web

WORKDIR /opt/astral
COPY Scarb.toml Scarb.lock dojo_dev.toml ./
COPY src ./src
RUN sozo build

COPY docker-entrypoint.sh /docker-entrypoint.sh
RUN chmod +x /docker-entrypoint.sh

ENV PORT=8080
ENV ASTRAL_ROOT=/opt/astral
EXPOSE 8080
CMD ["/docker-entrypoint.sh"]
