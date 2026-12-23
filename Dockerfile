# Multi-stage reproducible linux/amd64 build for tyaga-verified-core (Rust wire-v1 worker + Go HTTP shim).
# Unit and differential checks cover the bounded fixed-point subset only and are NOT formal proofs.

FROM --platform=linux/amd64 rust:1-bookworm AS worker-builder
WORKDIR /src/worker
COPY worker/Cargo.toml worker/Cargo.lock ./
COPY worker/src ./src
COPY worker/tests ./tests
RUN cargo test --locked && cargo build --release --locked

FROM --platform=linux/amd64 golang:1.24-bookworm AS shim-builder
WORKDIR /src/shim
COPY shim/go.mod shim/*.go ./
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o /out/tyaga-verifier-shim .

FROM --platform=linux/amd64 debian:bookworm-slim AS runtime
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
