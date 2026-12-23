# Rust CLI worker: primary-source research memo

**Date:** 2026-12-22  
**Scope:** Practical guidance for a small Rust command-line worker that processes wire-v1 newline-delimited requests on stdin and emits responses on stdout, including validation and Linux builds. This memo does not define wire-v1 semantics; those must come from the protocol specification.

## Findings and implementation guidance

### 1. Framing stdin safely

- Rust’s standard input handle is a `Stdin`, and a locked stdin handle implements `BufRead`; the standard library shows line iteration using `io::stdin().lock().lines()`. ([`BufRead`](https://doc.rust-lang.org/std/io/trait.BufRead.html), [`Stdin`](https://doc.rust-lang.org/std/io/struct.Stdin.html))
- `BufRead::lines()` yields `io::Result<String>` values and removes a trailing LF or CRLF. `read_line` instead appends the delimiter when present, returns `Ok(0)` at EOF, and errors if read input is not valid UTF-8. These semantics make `lines()` convenient for ordinary text NDJSON-style framing, while `read_line` is useful when explicit byte counts or delimiter handling matter. ([`BufRead::lines` and `read_line`](https://doc.rust-lang.org/std/io/trait.BufRead.html))
- Do not treat unbounded `read_line` as safe for untrusted records: its documentation explicitly warns that a peer can continuously send bytes without a newline or EOF, and notes that `take` can limit bytes read. Use a documented per-record size limit and enforce it during framing; do not mistake a whole-stream byte cap for a per-record cap. ([`BufRead::read_line`](https://doc.rust-lang.org/std/io/trait.BufRead.html), [`Read::take`](https://doc.rust-lang.org/std/io/trait.Read.html#method.take))
- Handle input I/O errors distinctly from protocol-invalid requests. The standard APIs return `io::Result`, and each `lines()` item can fail. Decide from the wire-v1 contract whether a malformed record produces a structured error response and processing continues, or terminates the process; EOF is a normal end of the request stream. ([`BufRead`](https://doc.rust-lang.org/std/io/trait.BufRead.html))

### 2. Validate before executing

- Make the worker’s validation a protocol boundary: for each complete framed record, validate the wire-v1 envelope, version/tag, required fields, field types, value ranges, and any cross-field invariants before invoking verifier logic. The Rust standard-library sources cited here establish text and I/O behavior, not wire-v1’s JSON grammar or business rules; those rules must be taken from the project’s protocol specification.
- Define behavior for blank lines, trailing whitespace, CRLF, invalid UTF-8, oversized records, malformed JSON, unsupported versions, missing/unknown fields, and semantic-invalid values. `lines()` removes LF and CRLF but does not establish whether blank lines or whitespace are valid protocol records. ([`BufRead::lines`](https://doc.rust-lang.org/std/io/trait.BufRead.html))
- Keep parsing and schema validation separate from the core verifier so the worker can reject invalid requests before any computation or side effects. If JSON parsing is required, use a small, explicit dependency set or a deliberately specified parser; the Rust/Cargo references here do not define JSON parsing behavior.

### 3. Keep stdout machine-readable

- Treat stdout as the protocol channel: serialize exactly one response record per accepted request (and per rejected request only if wire-v1 specifies an error response), append one LF, and keep diagnostics off stdout. This is a protocol design recommendation; the cited std docs establish that stdout is a writable stream, not a wire-v1 policy. ([`Stdout`](https://doc.rust-lang.org/std/io/struct.Stdout.html))
- Lock stdout once around the processing loop and use `Write::write_all` for each fully serialized response plus newline. `Stdout::lock` returns a guard implementing `Write`; `write_all` retries interrupted writes and returns an error if it cannot write the full buffer. Explicit flushes are available when the consumer needs immediate delivery rather than buffering. ([`Stdout::lock`](https://doc.rust-lang.org/std/io/struct.Stdout.html), [`Write::write_all` and `flush`](https://doc.rust-lang.org/std/io/trait.Write.html))
- Surface fatal input/output failures as process errors and send human-readable diagnostics to stderr, not stdout, so a downstream process does not mistake diagnostics for protocol records. Rust exposes stderr separately as a standard stream. ([`std::io::stderr`](https://doc.rust-lang.org/std/io/fn.stderr.html))

### 4. Dependency and lockfile strategy

- A dependency-light worker can use `std::io` for stdin/stdout framing and writing. If JSON support is needed, keep that dependency choice explicit and small; Cargo dependencies are version requirements, and a requirement can allow multiple compatible versions. ([`BufRead`](https://doc.rust-lang.org/std/io/trait.BufRead.html), [Cargo dependency version requirements](https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html))
- Commit `Cargo.lock` for this executable worker. Cargo explains that the lockfile records the resolved dependency state and is used to select the same versions across builds; its FAQ notes the lockfile does not constrain consumers of a published library in the same way. ([Cargo FAQ: `Cargo.lock`](https://doc.rust-lang.org/cargo/faq.html#why-have-cargolock-in-version-control))
- Run CI/build commands with `--locked`: Cargo promises to fail if the lockfile is missing or resolution would change it, and specifically describes its use where deterministic builds are desired. `--frozen` combines `--locked` and `--offline`, but `--offline` can lead to different resolution if the local cache is incomplete or stale, so use it only with a prepared dependency cache. ([`cargo build` options](https://doc.rust-lang.org/cargo/commands/cargo-build.html), [Cargo offline-mode caveat](https://doc.rust-lang.org/cargo/reference/config.html#netoffline))
- Pin and record the Rust toolchain for repeatable compiler/formatter behavior. `rust-toolchain.toml` can specify a channel, components, and targets, can be checked into source control, and rustup selects it for commands run in that directory. ([rustup toolchain overrides](https://rust-lang.github.io/rustup/overrides.html))
- Important limit: Cargo’s lockfile and `--locked` stabilize dependency resolution; they do not by themselves promise bit-for-bit identical binaries across differing compilers, linkers, OS images, or build environments. For stronger artifact reproducibility, hold the Linux image/toolchain/linker and build inputs constant. Rustc offers `--remap-path-prefix` to normalize embedded paths on a best-effort basis and documents its caveats. ([Cargo `--locked`](https://doc.rust-lang.org/cargo/commands/cargo-build.html), [rustc source-path remapping](https://doc.rust-lang.org/rustc/remap-source-paths.html))

### 5. Cross-compiling and building on Linux

- Rustc is a cross-compiler: select a target triple with `--target`; Cargo accepts supported target triples and provides target-specific linker configuration through `.cargo/config.toml` or environment variables. ([rustc targets](https://doc.rust-lang.org/rustc/targets/index.html), [Cargo build target and linker configuration](https://doc.rust-lang.org/cargo/reference/config.html#buildtarget))
- For a native Linux build, build in a pinned Linux environment for that environment’s target triple. For a cross-build, install the Rust standard-library component for the intended target with rustup and provide the matching target linker/toolchain where required; the official `aarch64-unknown-linux-gnu` support page says that target is distributed via rustup and can be cross-compiled from any host. ([`aarch64-unknown-linux-gnu` support](https://doc.rust-lang.org/stable/rustc/platform-support/aarch64-unknown-linux-gnu.html), [Cargo linker configuration](https://doc.rust-lang.org/cargo/reference/config.html#targettriplelinker))
- A cross-compiled executable should be run and tested on a compatible target runtime (or emulator/runner); a successful cross-build alone does not validate runtime behavior. Cargo supports target-specific `runner` configuration for executing target artifacts through a runner. ([Cargo target configuration](https://doc.rust-lang.org/cargo/reference/config.html#targettriple))

## Recommended verification commands

Run these in the worker crate’s Linux environment, with the committed lockfile and pinned Rust toolchain:

```sh
cargo fmt --all -- --check
cargo test --locked
cargo build --release --locked
```

- `cargo fmt` formats all crate targets and supports passing `rustfmt` options after `--`; `--check` checks formatting without applying changes. ([`cargo fmt`](https://doc.rust-lang.org/cargo/commands/cargo-fmt.html))
- `cargo test` compiles and executes unit, integration, and documentation tests selected by Cargo; `--locked` preserves lockfile resolution. ([`cargo test`](https://doc.rust-lang.org/cargo/commands/cargo-test.html), [`--locked`](https://doc.rust-lang.org/cargo/commands/cargo-test.html))
- `cargo build --release` builds with Cargo’s optimized release profile; `--locked` makes resolution fail rather than updating or creating a different lockfile. ([`cargo build`](https://doc.rust-lang.org/cargo/commands/cargo-build.html))
- If producing a non-host artifact, add the intended target explicitly, e.g. `cargo build --release --locked --target aarch64-unknown-linux-gnu`, after installing/configuring that target’s toolchain/linker. ([`cargo build --target`](https://doc.rust-lang.org/cargo/commands/cargo-build.html), [target support](https://doc.rust-lang.org/stable/rustc/platform-support/aarch64-unknown-linux-gnu.html))

## Source index

- Rust standard library: [`BufRead`](https://doc.rust-lang.org/std/io/trait.BufRead.html), [`Read`](https://doc.rust-lang.org/std/io/trait.Read.html), [`Write`](https://doc.rust-lang.org/std/io/trait.Write.html), [`Stdout`](https://doc.rust-lang.org/std/io/struct.Stdout.html), [`stderr`](https://doc.rust-lang.org/std/io/fn.stderr.html).
- Cargo: [`cargo fmt`](https://doc.rust-lang.org/cargo/commands/cargo-fmt.html), [`cargo test`](https://doc.rust-lang.org/cargo/commands/cargo-test.html), [`cargo build`](https://doc.rust-lang.org/cargo/commands/cargo-build.html), [dependency specification](https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html), [Cargo FAQ](https://doc.rust-lang.org/cargo/faq.html), [configuration](https://doc.rust-lang.org/cargo/reference/config.html).
- Rust toolchain and target docs: [rustup overrides](https://rust-lang.github.io/rustup/overrides.html), [rustc targets](https://doc.rust-lang.org/rustc/targets/index.html), [aarch64 GNU/Linux target](https://doc.rust-lang.org/stable/rustc/platform-support/aarch64-unknown-linux-gnu.html), [source-path remapping](https://doc.rust-lang.org/rustc/remap-source-paths.html).
