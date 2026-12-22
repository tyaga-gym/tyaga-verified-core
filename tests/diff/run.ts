import assert from "node:assert/strict";
import { spawn } from "node:child_process";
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

async function waitForHealth(url: string, timeoutMs = 5000): Promise<void> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    try {
      const res = await fetch(`${url}/healthz`);
      if (res.ok) return;
    } catch {
      // retry until server listens
    }
    await new Promise((r) => setTimeout(r, 50));
  }
  throw new Error(`shim did not become healthy within ${timeoutMs}ms`);
}

async function main() {
  const externalUrl = process.env.SHIM_URL;
  const port = 18788;
  const baseUrl = externalUrl ?? `http://127.0.0.1:${port}`;
  let child: ReturnType<typeof spawn> | undefined;

  if (!externalUrl) {
    const bin = resolve(process.cwd(), "bin/tyaga-verifier-shim");
    child = spawn(bin, [], { env: { ...process.env, PORT: String(port) }, stdio: "pipe" });
    await waitForHealth(baseUrl);
  }

  try {
    const next = lcg(0x7a6a4);
    const total = 1000;
    const boundaries: VerifyRequest[] = [
      { benchAngleDeg: -30, shoulderPlaneDeg: 0, torsoAngleDeg: 0, rawSfrBase10: 10, rawSfrLong10: 10, axialLoadPm: 150, isSupported: false, isFreeHeavyLegs: false, isHighDrive: false, antagonistAPm: 699, antagonistBPm: 700, muscleScorePm: 419, muscleRoleCode: 0 },
      { benchAngleDeg: -31, shoulderPlaneDeg: 90, torsoAngleDeg: 90, rawSfrBase10: 0, rawSfrLong10: 255, axialLoadPm: 1500, isSupported: true, isFreeHeavyLegs: true, isHighDrive: true, antagonistAPm: 700, antagonistBPm: 700, muscleScorePm: 420, muscleRoleCode: 1 },
      { benchAngleDeg: 91, shoulderPlaneDeg: 91, torsoAngleDeg: 91, rawSfrBase10: 101, rawSfrLong10: 100, axialLoadPm: 999, isSupported: false, isFreeHeavyLegs: true, isHighDrive: false, antagonistAPm: 1000, antagonistBPm: 1000, muscleScorePm: 750, muscleRoleCode: 2 },
    ];
    const samples: VerifyRequest[] = [...boundaries];
    while (samples.length < total) {
      samples.push({
        benchAngleDeg: (next() % 161) - 50,
        shoulderPlaneDeg: next() % 120,
        torsoAngleDeg: next() % 120,
        rawSfrBase10: next() % 140,
        rawSfrLong10: next() % 140,
        axialLoadPm: [150, 500, 501, 999, 1000, 1500][next() % 6],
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
      const got = (await res.json()) as VerifyResponse;
      assert.equal(got.wireProtocolVersion, "v1");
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
    console.log(`Differential tests PASSED (${samples.length} cases, 0 mismatches).`);
  } finally {
    child?.kill("SIGTERM");
  }
}

await main();
