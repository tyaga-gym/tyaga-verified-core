# Rust Verifier Migration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the unbuilt verifier runtime with a tested Rust wire-v1 worker, retain the Go HTTP boundary, and keep the TypeScript verifier authoritative.

**Architecture:** A dependency-free Rust CLI handles one bounded tab-separated wire-v1 record per invocation. The Go shim requires that executable and fails closed; the API optionally observes it in shadow mode without changing domain results. Build, CI, orchestration and documentation invoke the real worker rather than a reference fallback.

**Tech Stack:** Rust std/Cargo, Go stdlib, TypeScript/Node 24, existing Cloudflare Workers adapter, Docker Compose and GitHub Actions.

**Spec:** [Approved migration design](../specs/2026-12-22-rust-verifier-migration.md)
**Research:** [Official Rust/Cargo memo](../../research/2026-12-22-rust-worker-sources.md)

## Global Constraints

- Production verifier runtime is Rust-only, behind the existing Go shim; no Lean or Go reference fallback.
- Preserve wire-v1: 13 request fields after `V1`, 7 response fields after `V1`.
- Engine is `rust-v1`; header is `X-Verifier-Binary-Sha256`; worker path is `VERIFIER_WORKER_BIN`.
- API configuration is `VERIFIER_URL` and `VERIFIER_MODE=off|shadow` only.
- TypeScript `BiomechanicalVerifier` remains authoritative. Never describe unit/differential checks as formal proofs.
- Shadow covers successful cached, LLM, Workers AI, and offline resolutions plus successful `clarify` calls whenever descriptor/raw/corrected values exist; use Cloudflare `ExecutionContext.waitUntil` so the observer does not block the response.
- Preserve the user's in-place checkout preference. No commit, push, publish, deployment, package publishing or destructive Git commands.
- Read and `deja_blame` each existing file before first edit/removal. Record rulings and actual check evidence in the Agent Note.
- Rust/Cargo are initially absent. The user has explicitly approved installing only the official rustup stable toolchain with the minimal profile and rustfmt; do not install other targets/packages. Do not invent Rust/differential success.

## Review Focus

1. Malformed framing, unsupported versions, extra/missing fields, invalid bits, overflow, trailing garbage and resource limits.
2. Rule boundaries: 10/100, 420/750, 700, axial 500/1000; floor before cap; invalid angle sentinel 255.
3. Missing/non-executable/crashing/hanging/malformed worker must never produce fabricated successful results.
4. Shadow errors, unavailable context and invalid JSON must not alter TypeScript output; account honestly for fixed-point/subset coverage.
5. Build/differential/CI must use the actual Rust worker and assert its engine, not a Go oracle or a fake successful worker.

## File Map

### Worker and adapter (`tyaga-verified-core`)
- Create `worker/Cargo.toml`, `worker/Cargo.lock`, `worker/src/main.rs`: dependency-free binary with parsing, bounded I/O, fixed-point rules and unit tests.
- Create `worker/tests/cli.rs`: process-level framing, malformed input and stdout/stderr tests.
- Modify `shim/main.go`, `shim/protocol.go`, `shim/main_test.go`: required worker, generic names, bounded subprocess output, strict wire parser and fail-closed HTTP tests.
- Modify `tests/diff/run.ts`: engine/hash assertions, actual worker configuration and safe subprocess cleanup.
- Modify `Dockerfile`, `.gitignore`, `README.md`, local CI workflow: build/test the worker and adapter.
- Remove obsolete `.bazelversion`, `BUILD.bazel`, `MODULE.bazel`, `crates/verifier/` and Rattle/AnTT-only skills after enumerating/reading their exact paths.

### API (`tyaga-api`)
- Rename `server/rattleVerifier.ts` to `server/verifier.ts`: `VerifierClient`, `VerifyPayload`, `VerifyResult`, payload projection, runtime response validation and complete shadow comparisons.
- Rename `tests/rattle-verifier.test.ts` to `tests/verifier.test.ts`: mode, transport, response validation, comparison, configuration and route coverage tests.
- Modify `server/env.ts`, `server/BiomechanicsAgentService.ts`, `server/index.ts`, `server/cloud.ts`, `package.json`, `README.md`, `openapi.yaml`: generic configuration/import/export and observation of successful cache/LLM/Workers AI/offline and clarify paths with available descriptor/raw/corrected context, scheduled through `ExecutionContext.waitUntil`.

### Orchestration (`tyaga-dev`, `.github`)
- Modify `docker-compose.yml`, `Makefile`, `scripts/verify-all.sh`, `README.md`, `repos.lock.json`.
- Rename/update reusable verifier workflow plus caller; update `.github/SECURITY.md`, `profile/README.md`, `ISSUE_TEMPLATE/bug.yml`.
- No changes to authoritative `tyaga-core` domain behavior or unrelated `tyaga-app` code.

## Task 1 — Real Rust worker

- [ ] Inspect protocol bounds and all eight existing fixed-point rules; record exact sentinel and axial ordering.
- [ ] Add Cargo manifest and failing tests with stub implementations: golden wire records, all threshold sides, angle validity, exhaustive SFR pairs and malformed inputs (tag/count/bit/sign/overflow/trailing bytes/oversize/UTF-8).
- [ ] Install the user-approved official rustup stable toolchain (minimal profile plus rustfmt), verify `rustc`, `cargo`, and `rustfmt`, then run Cargo tests and observe expected failures. If installation fails, stop before Rust implementation and report the concrete blocker; do not substitute another implementation or install anything else.
- [ ] Implement minimal parser/rules/serializer and bounded single-record CLI. Reject multiple records, oversized records and invalid UTF-8 with nonzero exit and no successful stdout record.
- [ ] Run `cargo fmt --all -- --check`, `cargo test --locked`, `cargo build --release --locked` and process-level tests. Expected: all pass with no third-party dependencies.
- [ ] Update Agent Note with exact commands/results, not a proof claim.

## Task 2 — Fail-closed Go adapter and actual differential check

- [ ] Add tests proving startup rejects empty/missing/non-executable worker configuration and preserves the configured binary digest.
- [ ] Add strict response-parser cases: wrong counts/version, invalid bits, numeric suffixes, out-of-range/nonmonotone outputs and multiple records. Add HTTP tests for invalid JSON, trailing JSON, worker error/timeout/output overflow, success headers and real-worker smoke coverage when its binary exists.
- [ ] Run targeted Go tests; confirm new behavior fails on existing fallback implementation.
- [ ] Require `VERIFIER_WORKER_BIN`, rename worker fields/methods, remove `ReferenceVerify`, bound stdout/stderr, validate response fields and JSON EOF; return 503 on worker failures.
- [ ] Run `go vet ./...` and `go test -race ./...`. Fake workers test adapter failure cases only, never stand in for the Rust differential gate.
- [ ] Add engine/hash checks and required real-worker setup to `tests/diff/run.ts`; clean up even when health startup fails.
- [ ] Build shim and Rust binary; run 1,000+ boundary/seeded differential cases through HTTP; assert engine `rust-v1` and binary digest on health/response. Expected: zero mismatches.
- [ ] Record gate evidence in Agent Note.

## Task 3 — Generic observational API client

- [ ] Load JavaScript testing guidance and add failing tests for `VERIFIER_URL`, accepted modes, generic exports/header, off mode, HTTP/network/timeout/invalid response isolation, all seven comparison fields, no-difference silence, successful resolution branches, and successful `clarify` observation.
- [ ] Run targeted tests; confirm expected feature failures before implementation.
- [ ] Rename module/types/client and environment references; validate untrusted sidecar JSON before comparing it; report observational unavailability without claiming a fallback selection.
- [ ] Compare wire-representable values against TypeScript results/expectations. Explicitly identify the three-angle, single-antagonist-pair and single-muscle projection; do not claim coverage of all 15 invariants. Skip unrepresentable input safely rather than silently clamping it to success.
- [ ] Thread `ExecutionContext` through Worker entry points and `handleApi`; schedule shadow via `waitUntil` for cache/LLM/AI/offline paths and successful `clarify` only when descriptor/raw/corrected values are present; preserve TypeScript result and request latency behavior. Context-less direct handler calls skip scheduling.
- [ ] Run `npm run check:deps`, `npm run lint`, `npm run typecheck`, `npm run typecheck:tests`, `npm test`, `npm run build`; run relevant `tyaga-app` checks for the renamed package export.
- [ ] Record exact results and compatibility change in Agent Note.

## Task 4 — Build, integration, retirement and final review

- [ ] Update Docker build to compile Rust and Go and bundle both with required worker path; update Compose profile/Make targets to `verifier` / `up-verifier`.
- [ ] Update local/reusable CI so formatting/tests/build run before the differential gate, and both toolchains are installed explicitly.
- [ ] Update docs/security/metadata to state tested subset and optional observational behavior without formal-proof claims.
- [ ] Search all tracked refs, read/blame exact obsolete paths and remove only retired verifier-specific source/build/skills.
- [ ] Run applicable Go/Rust/API checks, differential integration, shell syntax and diff whitespace checks; run Docker build/config only if Docker is available.
- [ ] Request a fresh-context whole-change review (no implementation delegation required), resolve major findings with regression tests and rerun affected checks.
- [ ] Search remaining legacy labels excluding provenance docs; inspect each touched repo's final status/diff; update Agent Note and checklist with pass/skip evidence.
- [ ] Report concise outcome, verification and environmental skips. Leave changes uncommitted, unpublished and undeployed.

## Execution Ledger

- Design approved by user on 2026-12-22. Research memo saved and read back.
- In-place preference is authoritative; prior speculative worktree announcement is superseded.
- Baselines collected: Go `go vet ./... && go test -race ./...` passed; API `npm run lint && npm run typecheck && npm run typecheck:tests && npm test` passed (200 tests).
- Host recheck: Go `go1.27.3 darwin/amd64`, Node `v24.24.0`; the approved official rustup stable installation is complete with minimal profile plus rustfmt (`rustc 1.100.1`, `cargo 1.100.1`, `rustfmt 1.11.0-stable`, host `x86_64-apple-darwin`). Docker remains unavailable. No other targets/components or packages were installed.
- User's prior instruction explicitly selects current checkouts and rejects branches/worktrees; continue uncommitted in-place despite the generic SDD branch guard. No commits are authorized.
- Ruling: include successful `clarify` operations in shadow coverage — the earlier explicit user request included `clarify`, the current `clarify` implementation has descriptor/raw/corrected values, and the approved spec omitted it; cost if wrong: extra optional sidecar observations and corresponding tests.
- Ruling: pass Cloudflare `ExecutionContext` from both Worker entry points and schedule through `waitUntil` — shadow work must survive the response without blocking latency; direct `handleApi` calls without context skip shadow; cost if wrong: extra entry-point plumbing and skipped observations in non-Worker callers.
