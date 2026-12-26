# `tyaga-verified-core`

Sidecar-верификатор фиксированной точки и формальные доказательства Lean 4 для инвариантов биомеханики «Тяга v4»:

- **Формальные доказательства (`lean/`, Lean 4 `v4.37.1`, без внешних зависимостей):**
  - `lean/TyagaVerifier/Spec.lean` — точная исполнимая спецификация фиксированной точки `verify` для всех 15 инвариантов (`INV-01..INV-15`), замкнутого словаря 35 мышц `ANATOMICAL_MUSCLES_V4` и 6 пар антагонистов.
  - `lean/TyagaVerifier/Theorems.lean` — 16 универсально квантифицированных теорем корректности биомеханики (`∀ inp : VerifyInput, ...`) без `sorry`/`admit`, проверенных через `#print axioms` (только стандартные аксиомы `propext`, `Classical.choice`, `Quot.sound`).
  - `lean/TyagaVerifier/PeriodizationSpec.lean` — чистая целочисленная (`Nat`/`Int`, без `Int.ediv` и `Float`) спецификация DUP v2/v3, периодизации, авторегуляции и арбитража (`EquipmentStepPolicy`, `adaptAuxSetTarget`, `PW_45` `waveLoadSpec`, 5-состоячная `restAdvice`, `v2TmLiftDecisionSpec`, `evaluateTmUpdateSpec`, `evaluateDetrainingSpec`, `intraStatusAndStopSet`, `v3IntraAllows*`, `ConflictArbiter`).
  - `lean/TyagaVerifier/PeriodizationTheorems.lean` — 33 формальные теоремы безопасности и монотонности периодизации и v3-слоя (безусловная биекция `rawWeekStart`, физиологический потолок повторений `repCap`, двойственность `assisted_bodyweight`, тождество/отказ/ограничитель `PW_45`, 5-состоячная защита отдыха, вето ТМ, Stop-Set и дедзона без `Math.sqrt`, защита `evaluateV3` от короткого/холодного отдыха и боли, приоритет/гейтинг `ConflictArbiter`), без `sorry`/`admit`.
  - `lean/Main.lean` — исполнимый оракул `tyaga-lean-oracle` на протоколе wire-v2 (3-сторонняя дифференциальная проверка `Lean 4 ↔ Rust ↔ TypeScript`) и `P1` (DRT-проверка `Lean 4 ↔ TypeScript`).
- **Rust worker (`worker/`, dependency-free) + Go HTTP shim (`shim/`, stdlib-only):**
  - `POST /v1/verify` (`rust-v1`, wire-v1) — обратно совместимая проекция 7 правил (`INV-02`, `INV-09`, `INV-10`, `INV-11`, `INV-12`, `INV-13`, `INV-14`: 3 угла, 1 пара антагонистов, 1 мышца).
  - `POST /v2/verify` (`rust-v2`, wire-v2) — полное покрытие всех **15 инвариантов (`INV-01..INV-15`)**: все 6 углов, 20 суставных действий (все 6 пар антагонистов), флаги профиля, 4 региона гипертрофии и полный список мышц (до 64 записей, включая проверку неизвестных ID по словарю 35 `ANATOMICAL_MUSCLES_V4`).
  - Постоянный ограниченный пул воркеров (`VERIFIER_WORKERS`, режим `--daemon`): устраняет порождение ОС-процесса на каждый запрос и остаётся fail-closed при таймауте, сбое, битом ответе или переполнении stdout/stderr.

> Авторитетным runtime-верификатором в экосистеме остаётся TypeScript `BiomechanicalVerifier` в `tyaga-core`. Формальные теоремы Lean 4 доказывают свойства модели `TyagaVerifier.verify`, а 3-сторонняя дифференциальная проверка (`tests/diff/lean-oracle.ts` и `tests/diff/run.ts`) подтверждает совпадение реализаций Lean 4, Rust и TypeScript.

## Структура
- `lean/` — пакет Lean 4 (`lean-toolchain`, `lakefile.toml`, `TyagaVerifier.lean`, `TyagaVerifier/Spec.lean`, `TyagaVerifier/Theorems.lean`, `Main.lean`).
- `worker/` — dependency-free Rust binary (`Cargo.toml`, `Cargo.lock`, `src/main.rs`, `tests/cli.rs`):
  - Без флагов (single-shot): читает одну ограниченную запись wire-v1 (≤ 4 096 Б) или wire-v2 (≤ 16 384 Б), завершённую одним LF, и выводит один LF-ответ либо завершается с кодом 2 без stdout.
  - `--daemon` (persistent): в цикле читает LF-разделённые записи `V1\t...` / `V2\t...` с жёстким лимитом байт на строку, немедленно сбрасывает (`flush`) один ответ на stdout; при любой ошибке формата, переполнении или I/O-сбое пишет диагностику в stderr и завершается с кодом 2 (fail-closed).
- `shim/` — минимальный Go stdlib HTTP sidecar (`main.go`, `pool.go`, `protocol.go`, `main_test.go`):
  - `POST /v1/verify` (`X-Verifier-Engine: rust-v1`), `POST /v2/verify` (`X-Verifier-Engine: rust-v2`), `GET /healthz` (`ok`, `engine`, `protocols: ["v1","v2"]`, `binarySha256`, `poolSize`, `workerSpawns`).
  - Ленивый ограниченный пул persistent-воркеров (`VERIFIER_WORKERS`, по умолчанию `min(4, max(1, GOMAXPROCS))`, максимум `32`): не запускает воркеры на невалидном JSON, переиспользует живые `--daemon`-процессы между запросами, убивает процесс-группу и возвращает HTTP 503 без fallback при таймауте, ненулевом выходе, битом ответе или переполнении stdout/stderr.
- `tests/diff/run.ts` — 2 048 boundary/seeded differential-кейсов (1 024 wire-v1 + 1 024 wire-v2 по всем 15 инвариантам) через HTTP к реальному Rust worker с проверкой `rust-v1`/`rust-v2`, SHA-256 бинарника, покрытия всех 15 инвариантов и переиспользования пула (`workerSpawns <= poolSize`).
- `tests/diff/lean-oracle.ts` — 1 024 кейса 3-сторонней дифференциальной проверки биомеханики (`tyaga-lean-oracle` ↔ `tyaga-verifier-worker --daemon` ↔ `BiomechanicalVerifier.ts`) + 3 800+ DRT-проверок периодизации, v3-авторегуляции и арбитра `P1` (`Lean 4 ↔ TypeScript`, флаг `--require-ts` для строгого CI-режима без тихого standalone-фоллбэка).
- `Dockerfile` и `.dockerignore` — многоступенчатая сборка `linux/amd64` (Rust worker + Go shim) с `VERIFIER_WORKER_BIN=/usr/local/bin/tyaga-verifier-worker`, non-root UID `10001`, безопасно для read-only rootfs.

## Контракты протокола
- **wire-v1**:
  - Запрос: `V1` + 13 полей через `\t` + `\n` (`benchAngleDeg < -30` кодируется sentinel `255`).
  - Ответ: `V1` + 7 полей через `\t` + `\n` (`anglesValid`, `antagonistConflict`, `sfrBase10`, `sfrLong10`, `axialLoadPm`, `quantizedWeightPm`, `expectedRoleWeight`).
- **wire-v2**:
  - Запрос: `V2` + 6 углов + 3 enum профиля + 8 скаляров/регионов + 20 весов суставных действий (permille) + список мышц (`id:roleCode:weightPm:scorePm` через `,` или `-`) через `\t` + `\n`.
  - Ответ: `V2\t<passed>\t<status>\t<axialLoadPm>\t<stretchScore>\t<sfrBase10>\t<sfrLong10>\t<hasRectusFemorisRegion>\t<hasGastrocRegion>\t<hasSoleusRegion>\t<tricepsLongHeadRegionPm>\t<primaryCount>\t<violationCodesCsvOrDash>\t<correctedMusclesCsvOrDash>\n` (отсортированные по ID исправленные мышцы `id:roleCode:weightPm`).

## Статус и ограничения
- `tyaga-api` подключает sidecar только в опциональном наблюдательном режиме (`VERIFIER_MODE=off|shadow`, `VERIFIER_URL`). `compareShadow` использует `POST /v2/verify` (все 15 инвариантов); ошибки, таймауты и расхождения только логируются и никогда не меняют результат TypeScript `BiomechanicalVerifier`.
- `POST /v1/verify` и `VerifierClient.verify` сохранены для полной обратной совместимости.

## Локальные проверки (без Docker)
```bash
cargo fmt --manifest-path worker/Cargo.toml --all -- --check
cargo test --manifest-path worker/Cargo.toml --locked
cargo build --manifest-path worker/Cargo.toml --release --locked
(cd shim && go vet ./... && go test -race -v ./... && go build -o ../bin/tyaga-verifier-shim .)
node tests/diff/run.ts
(cd lean && lake build && lake env lean TyagaVerifier/Theorems.lean && lake env lean TyagaVerifier/PeriodizationTheorems.lean)
node tests/diff/lean-oracle.ts --require-ts
```

Запуск в составе экосистемы (Docker Compose, профиль `verifier`): см. `tyaga-dev/README.md` (`make up-verifier`).

## Лицензия
Распространяется по **MIT + NO CLAUDE License (`MITNC-1.0`)** — см. [`LICENSE`](LICENSE).
