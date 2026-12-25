# Multi-stage reproducible linux/amd64 build for tyaga-verified-core (persistent Rust wire-v1/v2 worker pool + Go HTTP shim).
# Covers wire-v1 (7-rule subset) and wire-v2 (all 15 invariants INV-01..INV-15); unit and differential checks are NOT formal proofs.

FROM rust:1-bookworm AS worker-builder
WORKDIR /src/worker
COPY worker/Cargo.toml worker/Cargo.lock ./
COPY worker/src ./src
COPY worker/tests ./tests
RUN cargo test --locked && cargo build --release --locked

FROM golang:1.24-bookworm AS shim-builder
WORKDIR /src/shim
COPY shim/go.mod shim/*.go ./
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o /out/tyaga-verifier-shim .

FROM debian:bookworm-slim AS runtime
LABEL org.opencontainers.image.licenses="LicenseRef-MITNC-1.0"
RUN useradd --system --uid 10001 --create-home --shell /usr/sbin/nologin verifier
COPY --from=worker-builder /src/worker/target/release/tyaga-verifier-worker /usr/local/bin/tyaga-verifier-worker
COPY --from=shim-builder /out/tyaga-verifier-shim /usr/local/bin/tyaga-verifier-shim
RUN chmod 0555 /usr/local/bin/tyaga-verifier-worker /usr/local/bin/tyaga-verifier-shim
USER 10001:10001
ENV PORT=8788
ENV VERIFIER_WORKER_BIN=/usr/local/bin/tyaga-verifier-worker
EXPOSE 8788
HEALTHCHECK --interval=15s --timeout=2s --retries=3 CMD ["/usr/local/bin/tyaga-verifier-shim", "-healthcheck"]
ENTRYPOINT ["/usr/local/bin/tyaga-verifier-shim"]
