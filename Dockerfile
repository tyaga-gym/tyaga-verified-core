# Multi-stage reproducible linux/amd64 build for tyaga-verified-core (Rattle + AnTT + Go shim).
# NOTE: Cold bootstrap.sh of anthropics/rattle requires x86-64 Linux with AVX2, 12 cores, 32 GiB RAM (~4-6 h).
# Pass RATTLE_PREBUILT_PATH (or mount prebuilt build/rattle) for CI builds on 16 GiB RAM runners.

FROM --platform=linux/amd64 golang:1.24-bookworm AS shim-builder
WORKDIR /src/shim
COPY shim/go.mod shim/*.go ./
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o /out/tyaga-verifier-shim .

FROM --platform=linux/amd64 debian:bookworm-slim AS rattle-builder
ARG RATTLE_REPO=https://github.com/anthropics/rattle.git
ARG RATTLE_COMMIT=main
ARG BAZELISK_VERSION=v1.25.0

RUN apt-get update && apt-get install -y --no-install-recommends \
      bash ca-certificates coreutils curl gcc g++ git libc6-dev make python3 xz-utils \
    && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL "https://github.com/bazelbuild/bazelisk/releases/download/${BAZELISK_VERSION}/bazelisk-linux-amd64" \
      -o /usr/local/bin/bazel && chmod +x /usr/local/bin/bazel

WORKDIR /opt/rattle
RUN git clone --depth 1 "${RATTLE_REPO}" /opt/rattle \
    && if [ "${RATTLE_COMMIT}" != "main" ]; then git fetch --depth 1 origin "${RATTLE_COMMIT}" && git checkout "${RATTLE_COMMIT}"; fi

# To bootstrap from source (requires >=32 GiB RAM, 12 cores, 4-6 h), install rustup + x86_64-unknown-linux-musl
# and run: (cd /opt/rattle/antt && rustup target add x86_64-unknown-linux-musl) && /opt/rattle/rattle/bootstrap.sh
WORKDIR /app
COPY .bazelversion MODULE.bazel BUILD.bazel ./
COPY crates/ ./crates/

FROM --platform=linux/amd64 debian:bookworm-slim AS runtime
RUN useradd --system --uid 10001 --create-home --shell /usr/sbin/nologin verifier
COPY --from=shim-builder /out/tyaga-verifier-shim /usr/local/bin/tyaga-verifier-shim
USER 10001:10001
ENV PORT=8788
EXPOSE 8788
HEALTHCHECK --interval=15s --timeout=2s --retries=3 CMD ["/usr/local/bin/tyaga-verifier-shim", "-healthcheck"]
ENTRYPOINT ["/usr/local/bin/tyaga-verifier-shim"]
