import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync, statSync } from "node:fs";
import { createServer } from "node:net";
import { resolve } from "node:path";

interface VerifyRequest {
  benchAngleDeg: number;
  shoulderPlaneDeg: number;
  torsoAngleDeg: number;
  rawSfrBase10: number;
  rawSfrLong10: number;
  axialLoadPm: number;
  isSupported: boolean;
  isFreeHeavyLegs: boolean;
  isHighDrive: boolean;
  antagonistAPm: number;
  antagonistBPm: number;
  muscleScorePm: number;
  muscleRoleCode: number;
}

interface VerifyResponse {
  anglesValid: boolean;
  antagonistConflict: boolean;
  sfrBase10: number;
  sfrLong10: number;
  axialLoadPm: number;
  quantizedWeightPm: number;
  expectedRoleWeight: number;
  wireProtocolVersion: string;
  engine: string;
}

interface HealthResponse {
  ok: boolean;
  engine: string;
  binarySha256: string;
}

const EXPECTED_ENGINE = "rust-v1";
const SHA256_HEX = /^[0-9a-f]{64}$/;

// Mirrors INV-02, INV-09, INV-10, INV-11, INV-12, INV-13, INV-14 from BiomechanicalVerifier.ts
function tsOracle(r: VerifyRequest): Omit<VerifyResponse, "wireProtocolVersion" | "engine"> {
  const anglesValid =
    r.benchAngleDeg >= -30 &&
    r.benchAngleDeg <= 90 &&
    r.shoulderPlaneDeg >= 0 &&
    r.shoulderPlaneDeg <= 90 &&
    r.torsoAngleDeg >= 0 &&
    r.torsoAngleDeg <= 90;
  const antagonistConflict = r.antagonistAPm >= 700 && r.antagonistBPm >= 700;
  const sfrBase10 = Math.max(10, Math.min(100, r.rawSfrBase10));
  const sfrLong10 = Math.max(10, Math.min(sfrBase10, r.rawSfrLong10));
  let axialLoadPm = r.axialLoadPm;
  if (r.isFreeHeavyLegs && axialLoadPm < 1000) axialLoadPm = r.isHighDrive ? 1500 : 1000;
  if (r.isSupported && axialLoadPm > 500) axialLoadPm = 150;
  const quantizedWeightPm = r.muscleScorePm >= 750 ? 1000 : r.muscleScorePm >= 420 ? 500 : 0;
  const expectedRoleWeight = r.muscleRoleCode === 0 ? 1000 : r.muscleRoleCode === 1 ? 500 : 0;
  return {
    anglesValid,
    antagonistConflict,
    sfrBase10,
    sfrLong10,
    axialLoadPm,
    quantizedWeightPm,
    expectedRoleWeight,
  };
}

function lcg(seed: number): () => number {
  let state = seed >>> 0;
  return () => {
    state = (Math.imul(1664525, state) + 1013904223) >>> 0;
    return state;
  };
}

function sha256File(path: string): string {
  return createHash("sha256").update(readFileSync(path)).digest("hex");
}

async function pickFreePort(): Promise<number> {
  return await new Promise((resolvePort, reject) => {
    const server = createServer();
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => {
      const address = server.address();
      if (!address || typeof address === "string") {
        server.close(() => reject(new Error("failed to allocate ephemeral port")));
        return;
      }
      server.close((err) => (err ? reject(err) : resolvePort(address.port)));
    });
  });
}

async function waitForHealth(
  url: string,
  child: ReturnType<typeof spawn> | undefined,
  stderrChunks: string[],
  spawnError: { err?: Error },
  timeoutMs = 5000,
): Promise<HealthResponse> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (spawnError.err) {
      throw new Error(`shim spawn failed: ${spawnError.err.message}`);
    }
    if (child && child.exitCode !== null) {
      throw new Error(`shim exited early with code ${child.exitCode}: ${stderrChunks.join("")}`);
    }
    try {
      const res = await fetch(`${url}/healthz`);
      if (res.ok) {
        return (await res.json()) as HealthResponse;
      }
    } catch {
      // retry until server listens
    }
    await new Promise((r) => setTimeout(r, 50));
  }
  throw new Error(`shim did not become healthy within ${timeoutMs}ms: ${stderrChunks.join("")}`);
}

async function stopChild(child: ReturnType<typeof spawn> | undefined): Promise<void> {
  if (!child || child.exitCode !== null || child.signalCode !== null) return;
  await new Promise<void>((resolveStop) => {
    const onExit = () => {
      clearTimeout(timer);
      resolveStop();
    };
    const timer = setTimeout(() => {
      child.off("exit", onExit);
      child.kill("SIGKILL");
      resolveStop();
    }, 1500);
    child.once("exit", onExit);
    child.kill("SIGTERM");
  });
}

async function main() {
  const externalUrl = process.env.SHIM_URL;
  const port = externalUrl ? 0 : process.env.SHIM_PORT ? Number(process.env.SHIM_PORT) : await pickFreePort();
  const baseUrl = externalUrl ?? `http://127.0.0.1:${port}`;
  let child: ReturnType<typeof spawn> | undefined;
  const stderrChunks: string[] = [];
  const spawnError: { err?: Error } = {};
  let expectedDigest: string | undefined;

  if (process.env.VERIFIER_WORKER_BIN) {
    const workerBin = resolve(process.env.VERIFIER_WORKER_BIN);
    assert.ok(statSync(workerBin).isFile(), `VERIFIER_WORKER_BIN must be a file: ${workerBin}`);
    expectedDigest = sha256File(workerBin);
  }

  try {
    if (!externalUrl) {
      const shimBin = resolve(process.env.SHIM_BIN ?? "bin/tyaga-verifier-shim");
      const workerBin = resolve(
        process.env.VERIFIER_WORKER_BIN ?? "worker/target/release/tyaga-verifier-worker",
      );
      assert.ok(statSync(shimBin).isFile(), `shim binary not found: ${shimBin}`);
      assert.ok(
        statSync(workerBin).isFile(),
        `real Rust worker binary not found: ${workerBin} (build worker or set VERIFIER_WORKER_BIN)`,
      );
      expectedDigest ??= sha256File(workerBin);
      child = spawn(shimBin, [], {
        env: { ...process.env, PORT: String(port), VERIFIER_WORKER_BIN: workerBin },
        stdio: ["ignore", "ignore", "pipe"],
      });
      child.once("error", (err) => {
        spawnError.err = err;
      });
      child.stderr?.on("data", (chunk: Buffer) => {
        if (stderrChunks.length < 32) stderrChunks.push(chunk.toString("utf8"));
      });
    }

    const health = await waitForHealth(baseUrl, child, stderrChunks, spawnError);
    assert.equal(health.ok, true, "healthz ok must be true");
    assert.equal(health.engine, EXPECTED_ENGINE, `healthz engine must be ${EXPECTED_ENGINE}`);
    assert.match(health.binarySha256, SHA256_HEX, "healthz binarySha256 must be a 64-hex SHA-256 digest");
    if (expectedDigest) {
      assert.equal(
        health.binarySha256,
        expectedDigest,
        "healthz binarySha256 must match configured Rust worker binary",
      );
    }

    const next = lcg(0x7a6a4);
    const total = 1024;
    const boundaries: VerifyRequest[] = [
      { benchAngleDeg: -30, shoulderPlaneDeg: 0, torsoAngleDeg: 0, rawSfrBase10: 10, rawSfrLong10: 10, axialLoadPm: 150, isSupported: false, isFreeHeavyLegs: false, isHighDrive: false, antagonistAPm: 699, antagonistBPm: 700, muscleScorePm: 419, muscleRoleCode: 0 },
      { benchAngleDeg: -31, shoulderPlaneDeg: 90, torsoAngleDeg: 90, rawSfrBase10: 0, rawSfrLong10: 255, axialLoadPm: 1500, isSupported: true, isFreeHeavyLegs: true, isHighDrive: true, antagonistAPm: 700, antagonistBPm: 700, muscleScorePm: 420, muscleRoleCode: 1 },
      { benchAngleDeg: -180, shoulderPlaneDeg: 180, torsoAngleDeg: 180, rawSfrBase10: 9, rawSfrLong10: 9, axialLoadPm: 2000, isSupported: true, isFreeHeavyLegs: false, isHighDrive: false, antagonistAPm: 700, antagonistBPm: 699, muscleScorePm: 749, muscleRoleCode: 2 },
      { benchAngleDeg: 90, shoulderPlaneDeg: 90, torsoAngleDeg: 90, rawSfrBase10: 100, rawSfrLong10: 100, axialLoadPm: 500, isSupported: true, isFreeHeavyLegs: false, isHighDrive: false, antagonistAPm: 0, antagonistBPm: 0, muscleScorePm: 0, muscleRoleCode: 0 },
      { benchAngleDeg: 91, shoulderPlaneDeg: 91, torsoAngleDeg: 91, rawSfrBase10: 101, rawSfrLong10: 100, axialLoadPm: 999, isSupported: false, isFreeHeavyLegs: true, isHighDrive: false, antagonistAPm: 1000, antagonistBPm: 1000, muscleScorePm: 750, muscleRoleCode: 2 },
      { benchAngleDeg: 0, shoulderPlaneDeg: 45, torsoAngleDeg: 45, rawSfrBase10: 255, rawSfrLong10: 0, axialLoadPm: 0, isSupported: true, isFreeHeavyLegs: true, isHighDrive: true, antagonistAPm: 1000, antagonistBPm: 700, muscleScorePm: 1000, muscleRoleCode: 1 },
      { benchAngleDeg: 45, shoulderPlaneDeg: 45, torsoAngleDeg: 45, rawSfrBase10: 50, rawSfrLong10: 51, axialLoadPm: 501, isSupported: true, isFreeHeavyLegs: false, isHighDrive: false, antagonistAPm: 700, antagonistBPm: 700, muscleScorePm: 749, muscleRoleCode: 0 },
      { benchAngleDeg: 180, shoulderPlaneDeg: 0, torsoAngleDeg: 0, rawSfrBase10: 100, rawSfrLong10: 10, axialLoadPm: 1000, isSupported: false, isFreeHeavyLegs: true, isHighDrive: true, antagonistAPm: 699, antagonistBPm: 699, muscleScorePm: 420, muscleRoleCode: 2 },
    ];
    const samples: VerifyRequest[] = [...boundaries];
    while (samples.length < total) {
      samples.push({
        benchAngleDeg: (next() % 361) - 180,
        shoulderPlaneDeg: next() % 181,
        torsoAngleDeg: next() % 181,
        rawSfrBase10: next() % 256,
        rawSfrLong10: next() % 256,
        axialLoadPm: [0, 150, 500, 501, 999, 1000, 1500, 2000][next() % 8],
        isSupported: (next() & 1) === 1,
        isFreeHeavyLegs: (next() & 2) === 2,
        isHighDrive: (next() & 4) === 4,
        antagonistAPm: next() % 1001,
        antagonistBPm: next() % 1001,
        muscleScorePm: next() % 1001,
        muscleRoleCode: next() % 3,
      });
    }

    for (let i = 0; i < samples.length; i++) {
      const req = samples[i];
      const expected = tsOracle(req);
      const res = await fetch(`${baseUrl}/v1/verify`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(req),
      });
      assert.equal(res.status, 200, `case ${i} HTTP status`);
      assert.equal(res.headers.get("x-verifier-engine"), EXPECTED_ENGINE, `case ${i} engine header`);
      assert.equal(
        res.headers.get("x-verifier-binary-sha256"),
        health.binarySha256,
        `case ${i} binary digest header`,
      );
      const got = (await res.json()) as VerifyResponse;
      assert.equal(got.wireProtocolVersion, "v1", `case ${i} wireProtocolVersion`);
      assert.equal(got.engine, EXPECTED_ENGINE, `case ${i} body engine`);
      assert.deepEqual(
        {
          anglesValid: got.anglesValid,
          antagonistConflict: got.antagonistConflict,
          sfrBase10: got.sfrBase10,
          sfrLong10: got.sfrLong10,
          axialLoadPm: got.axialLoadPm,
          quantizedWeightPm: got.quantizedWeightPm,
          expectedRoleWeight: got.expectedRoleWeight,
        },
        expected,
        `case ${i} mismatch for ${JSON.stringify(req)}`,
      );
      assert.ok(got.sfrLong10 >= 10 && got.sfrLong10 <= got.sfrBase10 && got.sfrBase10 <= 100);
    }
    console.log(
      `Differential tests PASSED (${samples.length} cases, 0 mismatches, engine=${EXPECTED_ENGINE}, sha256=${health.binarySha256}).`,
    );
  } finally {
    await stopChild(child);
  }
}

await main();
