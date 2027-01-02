FROM cgr.dev/chainguard/wolfi-base:latest@sha256:08fde33c72c0d405d41a7176291e445d12572ce9adc8fe494aa0be6e92f826a5 AS tools

USER 0:0

SHELL ["/bin/ash", "-eo", "pipefail", "-c"]

RUN apk add --no-cache \
    curl=8.24.0-r0 \
    ca-certificates-bundle=20261020-r1 \
    shadow=4.20.5-r0

RUN mkdir -p /usr/local/bin /home/node \
    && groupadd -g 1000 node \
    && useradd -u 1000 -g 1000 -d /home/node node \
    && chown -R 1000:1000 /home/node

ENV MISE_VERSION=2026.12.23

RUN curl -fsSL https://mise.run | MISE_VERSION="v${MISE_VERSION}" MISE_INSTALL_PATH=/usr/local/bin/mise sh \
    && test -x /usr/local/bin/mise

COPY --chown=1000:1000 .miserc.toml /app/.miserc.toml
COPY --chown=1000:1000 .mise/config.toml .mise/config.proton-pass.toml .mise/config.fnox.toml .mise/config.app.toml .mise/mise*.lock /app/.mise/

ENV HOME=/home/node
ENV MISE_TRUSTED_CONFIG_PATHS=/app
ENV MISE_ENV=app
ENV PATH=/home/node/.local/share/mise/shims:${PATH}

USER 1000:1000
WORKDIR /app
RUN --mount=type=cache,target=/home/node/.cache/mise,uid=1000,gid=1000 \
    mise install && mise reshim

# Stock volume and archive helper only; build with agy/build.nu.
# FROM docker.io/cheaperinference/omniroute:3.8.57@sha256:ea0f21b9a1b5f2daa29cb7676fa22a5abb9dc467574f5cfb5238132ad33c56e5
FROM localhost/omniroute-acp-base:local

USER 0:0
RUN apk add --no-cache eudev-libs=3.2.14-r51
RUN --mount=type=bind,source=noauth.ts,target=/tmp/noauth.ts \
    node --input-type=module -e 'import { NOAUTH_PROVIDERS } from "file:///tmp/noauth.ts"; \
      const ids = Object.keys(NOAUTH_PROVIDERS); if (!ids.length) throw Error("Empty No Auth registry"); \
      console.log(JSON.stringify(ids))' > /opt/noauth-providers.json

LABEL org.opencontainers.image.title="omniroute" \
    org.opencontainers.image.description="Omniroute service" \
    org.opencontainers.image.source=https://github.com/aguimbao/omniroute \
    org.opencontainers.image.licenses=MIT

COPY --from=tools /usr/local/bin/mise /usr/local/bin/mise
COPY --from=tools --chown=1000:1000 /home/node/.local/share/mise /home/node/.local/share/mise

COPY --chown=1000:1000 .miserc.toml /app/.miserc.toml
COPY --chown=1000:1000 .mise/config.toml .mise/config.proton-pass.toml .mise/config.fnox.toml .mise/config.app.toml .mise/mise*.lock /app/.mise/
COPY --chmod=0555 setup-agy /usr/local/bin/setup-agy
COPY --chmod=0444 catalog.toml /opt/catalog.toml
COPY --chmod=0444 catalog.nu /app/catalog.nu
COPY --chmod=755 entrypoint.nu /app/entrypoint.nu

ENV OMNIROUTE_EMERGENCY_FALLBACK=false
ENV MODELS_CATALOG_PREFIX_MODE=canonical
ENV OMNIROUTE_DISABLE_THINKING_LEVEL_VARIANTS=true

ENV MISE_TRUSTED_CONFIG_PATHS=/app
ENV MISE_ENV=app
ENV PATH=/home/node/.local/share/mise/shims:${PATH}

USER 1000:1000
WORKDIR /app

ENTRYPOINT ["/app/entrypoint.nu"]
CMD ["node", "dev/run-standalone.mjs"]
