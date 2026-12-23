# Rust verifier runtime migration design

**Date:** 2026-12-22
**Status:** Approved for implementation
**Research:** [`docs/research/2026-12-22-rust-worker-sources.md`](../research/2026-12-22-rust-worker-sources.md)

## Goal

Replace the non-built Rattle/AnTT production path with a real Rust verifier worker while preserving the existing wire-v1 HTTP contract and the TypeScript `BiomechanicalVerifier` as the application-level authority.

## Decisions

- **Runtime:** Rust-only verifier implementation in production. No Lean, Rattle, AnTT, Bazel, or Go reference fallback remains on the production request path.
- **Boundary:** Keep the existing Go HTTP shim as a thin adapter. It validates JSON, converts it to wire-v1, launches the Rust worker, parses wire-v1, and returns JSON.
- **Worker lifecycle:** One Rust process per HTTP request. The worker reads one bounded wire-v1 record from stdin and writes one response record to stdout; diagnostics go to stderr. *(Implementation note: Go shim default timeout is `1 s` with `WaitDelay=100 ms` to avoid spurious kills on cold macOS execs; the API shadow client keeps a `200 ms` request timeout.)*
- **Protocol:** Keep wire-v1 field order and response shape unchanged. The engine label becomes `rust-v1`.
- **Hashing:** Replace `X-Rattle-Binary-Sha256` with the generic `X-Verifier-Binary-Sha256`; health reports `engine: rust-v1` and the same digest under `binarySha256`.
- **API client:** Rename the adapter/client and environment variable to generic names (`VerifierClient`, `VERIFIER_URL`, `VERIFIER_MODE`). Modes are exactly `off` and `shadow`; remove `primary-with-fallback` and any automatic fallback behavior.
- **Shadow semantics:** The TypeScript verifier continues to produce the response used by the API. Shadow calls are observational only and compare every value the wire-v1 sidecar can calculate: angle validity, antagonist conflict, SFR base/long, axial load, quantized weight, and expected role weight. Differences are logged with structured context and never replace or reject the TypeScript result.
- **Scope of shadow:** Run the observer for successful cached, LLM, Workers AI, and offline resolutions, and successful clarify operations, whenever a descriptor, raw solver result, and TypeScript-corrected result are available; do not make sidecar availability a prerequisite for the API response.
- **Execution context:** Thread Cloudflare `ExecutionContext` to the biomechanics service and schedule shadow promises with `waitUntil`; do not await them on the response path or launch untracked background work. A context-less direct handler invocation skips shadow scheduling; production Worker entry points always pass their request context.
- **Verification language:** Rust tests and TypeScript differential tests are behavioral/differential checks, not formal verification claims.

## Wire-v1 contract

The request remains the existing 13-field tab-separated record:

```text
V1\tbench+30\tshoulderPlane\ttorso\trawSfrBase\trawSfrLong\taxialPm\tisSupported\tisFreeHeavyLegs\tisHighDrive\tantagonistAPm\tantagonistBPm\tmuscleScorePm\tmuscleRoleCode\n
```

The response remains:

```text
V1\tanglesValid\tantagonistConflict\tsfrBase10\tsfrLong10\taxialLoadPm\tquantizedWeightPm\texpectedRoleWeight\n
```

The worker rejects malformed tags, wrong field counts, non-numeric values, boolean values other than `0|1`, and values outside the ranges already enforced by the Go request validator. It exits non-zero with a stderr diagnostic; the Go shim returns `503` rather than inventing a result.

## Rust worker design

Create a dependency-free executable crate at `tyaga-verified-core/worker` with:

- `Cargo.toml` and committed `Cargo.lock`;
- `src/main.rs` containing framing, parsing, eight fixed-point rule functions, serialization, and unit tests;
- optional `rust-toolchain.toml` only if the research/build environment pins a compiler version.

The implementation mirrors the current fixed-point rules exactly:

1. angle bounds (`bench+30 <= 120`, shoulder and torso `<= 90`);
2. antagonist conflict (`A >= 700 && B >= 700`);
3. SFR base clamp `10..=100`;
4. SFR long clamp `10..=base`;
5. free-heavy-legs axial floor (`1000` or `1500` for high drive);
6. supported axial cap (`150` when above `500`);
7. muscle score quantization (`0|500|1000` at `420` and `750`);
8. role weight mapping (`0 -> 1000`, `1 -> 500`, otherwise `0`).

The worker uses a per-record size limit, preserves machine-readable stdout, flushes each response, and writes fatal diagnostics to stderr as recommended by the cited Rust standard-library documentation.

## Go shim changes

- Rename `Server` fields and methods from Rattle-specific names to worker/verifier names.
- Require `VERIFIER_WORKER_BIN` at startup; missing or unreadable configuration is a fatal startup error, not a fallback selection.
- Hash the configured worker once at startup.
- Execute only the configured Rust worker, parse with engine `rust-v1`, and return `503` on timeout, non-zero exit, malformed output, or missing worker.
- Remove `ReferenceVerify` from production code and replace its tests with worker-backed HTTP tests plus parser/validation tests.

## TypeScript API changes

- Rename `server/rattleVerifier.ts` to a generic verifier client module and update all imports/exports.
- Replace `RATTLE_VERIFIER_URL` with `VERIFIER_URL` in environment types, examples, and runtime configuration.
- Restrict mode resolution to `off|shadow`.
- Keep the existing request payload and JSON response shape, but use the generic binary hash header.
- Centralize a complete shadow projection so every available sidecar output is compared against deterministic TypeScript expectations and logged without affecting the returned result.

## Build, local orchestration, and documentation

- Rewrite `tyaga-verified-core/Dockerfile` as a pinned Rust build stage plus the Go shim runtime; copy the Rust worker into the runtime image and set `VERIFIER_WORKER_BIN`.
- Update `tyaga-dev/docker-compose.yml`, Makefile targets, verification scripts, and CI to build/test the Rust crate and run the Go shim against the real worker.
- Rename `rattle-verify.yml` to a generic verifier workflow or replace its contents, depending on repository conventions.
- Update READMEs and lock metadata to describe the Rust worker and Go HTTP shim.
- After references are updated, remove Rattle/AnTT/Bazel source, skills, bootstrap scripts, and labels. Do not remove unrelated domain code.

## Non-goals

- No full Rust rewrite of `tyaga-core` or `tyaga-api`.
- No change to the TypeScript domain result contract or solver precedence.
- No formal proof claim for the Rust implementation.
- No commit, push, publish, or deploy as part of this migration.

## Acceptance criteria

1. `cargo fmt --all -- --check`, `cargo test --locked`, and `cargo build --release --locked` pass in an available Rust/Linux environment.
2. Go shim tests, `go vet ./...`, and `go test -race ./...` pass with no `ReferenceVerify` production fallback.
3. The differential runner starts the real Rust worker through the shim and reports 1,000/1,000 matches against the TypeScript oracle.
4. API checks pass with `VERIFIER_MODE=off` and `VERIFIER_MODE=shadow`; no `primary-with-fallback` value is accepted.
5. Health and verify responses identify `rust-v1` and use `X-Verifier-Binary-Sha256`.
6. A repository search finds no production references to `Rattle`, `AnTT`, `Bazel`, `RATTLE_`, or `go-reference-fallback` outside historical notes explicitly retained for provenance.
7. The final report lists any checks skipped because this host lacks Rust, Docker, Lean, or other required tools.
