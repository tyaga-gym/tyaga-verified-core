# `tyaga-verified-core`

Формально верифицируемый модуль инвариантов биомеханики (`BiomechanicalVerifier`: `INV-02`, `INV-09`, `INV-10`, `INV-11`, `INV-12`, `INV-13`, `INV-14`) на языке [Rattle](https://github.com/anthropics/rattle) с контрактами AnTT и изолированным Go HTTP-shim sidecar.

## Структура
- `.agents/skills/{rattle,antt}` — официальные Agent Skills из `anthropics/rattle/skills/`.
- `crates/verifier/` — Rattle-библиотека (`#![targets("x86_64-linux")]`, `#![total]`), спецификации в `specs/Lib.antt` и доказательства в `proofs/Lib.antt`.
- `shim/` — минимальный Go stdlib HTTP sidecar (`POST /v1/verify`, `GET /healthz`, ASCII wire protocol `v1`, SHA-256 заголовок бинарника, лимит тела 64 КБ, таймаут 200 мс).
- `tests/diff/run.ts` — differential-проверка 1 000+ входов (JS/TS `BiomechanicalVerifier` логика vs sidecar).
- `Dockerfile` — воспроизводимая сборка `linux/amd64` (Bazelisk `9.3.1`).

## Статус и ограничения
- Rattle — **research preview без аудита безопасности**. Бинарник изолируется как отдельный процесс; при недоступности/таймауте `tyaga-api` откатывается на TS `BiomechanicalVerifier`.
- Целевая платформа Rattle: **только x86-64 Linux без glibc** (без FFI-аксиом).
- Для холодного `bootstrap.sh` компилятора требуется **x86-64 Linux с AVX2, 12 ядер, 32 GiB RAM (~4–6 ч)**; для обычной сборки крейтов — **16 GiB RAM**.

## Локальные проверки (без Docker/Bazel)
```bash
(cd shim && go vet ./... && go test -race -v ./...)
node --experimental-strip-types tests/diff/run.ts
```

## Верификация Rattle (в linux/amd64 контейнере с компилятором)
```bash
bazel run //crates/verifier:tyaga_verifier.dev
bazel build //crates/verifier:tyaga_verifier
test -f bazel-bin/crates/verifier/tyaga_verifier.verdict.axioms && ! test -s bazel-bin/crates/verifier/tyaga_verifier.verdict.axioms
```
