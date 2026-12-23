# `tyaga-verified-core`

Sidecar-верификатор фиксированной точки для ограниченного подмножества правил биомеханики (`INV-02`, `INV-09`, `INV-10`, `INV-11`, `INV-12`, `INV-13`, `INV-14` в проекции: 3 угла, 1 пара антагонистов, 1 мышца): Rust CLI worker (`rust-v1`, wire-v1) за fail-closed Go HTTP-shim.

> Авторитетным верификатором в экосистеме остаётся TypeScript `BiomechanicalVerifier` в `tyaga-core` (все 15 инвариантов). Модульные и differential-тесты проверяют поведение указанного подмножества и **не являются формальным доказательством**.

## Структура
- `worker/` — dependency-free Rust CLI (`Cargo.toml`, `Cargo.lock`, `src/main.rs`, `tests/cli.rs`), читает одну ограниченную запись wire-v1 (4 096 байт, `V1` + 13 полей, завершённую одним LF) и выводит `V1` + 7 полей либо завершается с ненулевым кодом без stdout.
- `shim/` — минимальный Go stdlib HTTP sidecar (`POST /v1/verify`, `GET /healthz`, обязательный `VERIFIER_WORKER_BIN` с `filepath.Abs`, заголовок `X-Verifier-Engine: rust-v1`, заголовок `X-Verifier-Binary-Sha256`, ограниченные stdout/stderr по 4 096 байт с отменой при переполнении, таймаут 1 с, `WaitDelay=100ms`, строгий JSON EOF с отказом на `null`, HTTP 503 без fallback при любом сбое worker).
- `tests/diff/run.ts` — 1 024 boundary/seeded differential-кейсов через HTTP к реальному Rust worker на ephemeral-порту с проверкой `rust-v1`, SHA-256 бинарника и всех 7 полей ответа.
- `Dockerfile` и `.dockerignore` — многоступенчатая сборка `linux/amd64` (Rust worker + Go shim) с `VERIFIER_WORKER_BIN=/usr/local/bin/tyaga-verifier-worker`, non-root UID `10001`.
- `.github/workflows/ci.yml` — вызывает reusable workflow `tyaga-gym/.github/.github/workflows/verifier-verify.yml@main` (включая hardened Linux Docker smoke test).

## Контракт wire-v1
- Запрос: `V1` + 13 полей через `\t` + `\n` (`benchAngleDeg < -30` кодируется sentinel `255`).
- Ответ: `V1` + 7 полей через `\t` + `\n` (`anglesValid`, `antagonistConflict`, `sfrBase10`, `sfrLong10`, `axialLoadPm`, `quantizedWeightPm`, `expectedRoleWeight`).
- JSON-обёртка Go shim возвращает те же 7 полей плюс `wireProtocolVersion: "v1"` и `engine: "rust-v1"`.

## Статус и ограничения
- `tyaga-api` подключает sidecar только в опциональном наблюдательном режиме (`VERIFIER_MODE=off|shadow`, `VERIFIER_URL`). Ошибки, таймауты и расхождения логируются и никогда не меняют результат TypeScript `BiomechanicalVerifier`.
- Формальных доказательств нет; покрытие ограничено фиксированной wire-v1 проекцией (3 угла, 1 пара антагонистов `elbow_flexion`/`elbow_extension`, 1 мышца).
- Локальная проверка выполнялась на macOS (`darwin/amd64`); сборка и запуск Linux-контейнера требуют Docker и не подтверждены локально при его отсутствии.

## Локальные проверки (без Docker)
```bash
cargo fmt --manifest-path worker/Cargo.toml --all -- --check
cargo test --manifest-path worker/Cargo.toml --locked
cargo build --manifest-path worker/Cargo.toml --release --locked
(cd shim && go vet ./... && go test -race -v ./... && go build -o ../bin/tyaga-verifier-shim .)
node tests/diff/run.ts
```

Запуск в составе экосистемы (Docker Compose, профиль `verifier`): см. `tyaga-dev/README.md` (`make up-verifier`).
