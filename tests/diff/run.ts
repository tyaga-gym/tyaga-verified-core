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

interface VerifyV2MuscleInput {
  id: string;
  roleCode: number;
  weightPm: number;
  scorePm: number;
}

interface VerifyV2Request {
  benchAngleDeg: number;
  shoulderPlaneDeg: number;
  torsoAngleDeg: number;
  shoulderFlexionDeg: number;
  hipFlexionDeg: number;
  kneeFlexionDeg: number;
  supportTypeCode: number;
  implementCode: number;
  romCode: number;
  axialLoadPm: number;
  stretchScore: number;
  rawSfrBase10: number;
  rawSfrLong10: number;
  hasRectusFemorisRegion: boolean;
  hasGastrocRegion: boolean;
  hasSoleusRegion: boolean;
  tricepsLongHeadRegionPm: number;
  actionsPm: number[];
  muscles: VerifyV2MuscleInput[];
}

interface VerifyV2CorrectedMuscle {
  id: string;
  roleCode: number;
  weightPm: number;
}

interface VerifyV2Response {
  passed: boolean;
  status: "valid" | "auto_corrected" | "hard_reject_retry";
  axialLoadPm: number;
  stretchScore: number;
  sfrBase10: number;
  sfrLong10: number;
  hasRectusFemorisRegion: boolean;
  hasGastrocRegion: boolean;
  hasSoleusRegion: boolean;
  tricepsLongHeadRegionPm: number;
  primaryCount: number;
  violationCodes: string[];
  correctedMuscles: VerifyV2CorrectedMuscle[];
  wireProtocolVersion: string;
  engine: string;
}

interface HealthResponse {
  ok: boolean;
  engine: string;
  protocols?: string[];
  binarySha256: string;
  poolSize?: number;
  workerSpawns?: number;
}

const EXPECTED_ENGINE_V1 = "rust-v1";
const EXPECTED_ENGINE_V2 = "rust-v2";
const SHA256_HEX = /^[0-9a-f]{64}$/;

const ANATOMICAL_MUSCLES_V4 = [
  "pectoralis-clavicular",
  "pectoralis-sternal",
  "pectoralis-abdominal",
  "deltoid-anterior",
  "deltoid-middle",
  "deltoid-posterior",
  "latissimus-dorsi",
  "teres-major",
  "trapezius-upper",
  "trapezius-middle",
  "trapezius-lower",
  "rhomboids",
  "serratus-anterior",
  "infraspinatus",
  "teres-minor",
  "supraspinatus",
  "biceps-brachii",
  "brachialis",
  "brachioradialis",
  "triceps-brachii",
  "quadriceps-vasti",
  "rectus-femoris",
  "gluteus-maximus",
  "gluteus-medius",
  "adductor-magnus",
  "biceps-femoris-long",
  "biceps-femoris-short",
  "semitendinosus",
  "semimembranosus",
  "gastrocnemius",
  "soleus",
  "tibialis-anterior",
  "rectus-abdominis",
  "obliques",
  "erector-spinae",
] as const;

const ANATOMICAL_MUSCLE_SET_V4 = new Set<string>(ANATOMICAL_MUSCLES_V4);

const ANTAGONIST_PAIRS: ReadonlyArray<readonly [number, number]> = [
  [9, 10], // elbow_flexion, elbow_extension
  [13, 14], // knee_extension, knee_flexion
  [0, 5], // shoulder_horizontal_adduction, shoulder_horizontal_abduction
  [1, 2], // shoulder_flexion, shoulder_extension_sagittal
  [4, 3], // shoulder_abduction, shoulder_adduction_frontal
  [16, 19], // trunk_flexion, spinal_isometric_extension
];

const ALL_15_INVARIANT_CODES = [
  "INV-01_UNKNOWN_MUSCLE_ID",
  "INV-02_ANTAGONIST_CONFLICT",
  "INV-03_EMPTY_KINEMATICS",
  "INV-04_BIARTICULAR_RF_INHIBITION",
  "INV-05_GASTROC_ACTIVE_INSUFFICIENCY",
  "INV-06_SEATED_HAM_STRETCH",
  "INV-07_TRICEPS_OVERHEAD_LONG_HEAD",
  "INV-08_SPINAL_STABILIZATION_REQUIRED",
  "INV-09_FREE_AXIAL_FLOOR",
  "INV-10_SUPPORTED_AXIAL_CAP",
  "INV-11_IMPOSSIBLE_ANGLES",
  "INV-12_WEIGHT_QUANTIZATION",
  "INV-13_ROLE_WEIGHT_MISMATCH",
  "INV-14_SFR_BOUNDS",
  "INV-15_NO_PRIMARY_MUSCLE",
] as const;

// Mirrors INV-02, INV-09, INV-10, INV-11, INV-12, INV-13, INV-14 from BiomechanicalVerifier.ts
function tsOracleV1(r: VerifyRequest): Omit<VerifyResponse, "wireProtocolVersion" | "engine"> {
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

// Mirrors all 15 invariants (INV-01..INV-15) from tyaga-core/src/domain/BiomechanicalVerifier.ts
function tsOracleV2(r: VerifyV2Request): Omit<VerifyV2Response, "wireProtocolVersion" | "engine"> {
  const violations: string[] = [];
  const pushUnique = (code: string) => {
    if (!violations.includes(code)) violations.push(code);
  };
  let hasHardReject = false;

  const muscles = new Map<string, { roleCode: number; weightPm: number; scorePm: number }>();
  let axialLoadPm = r.axialLoadPm;
  let stretchScore = r.stretchScore;
  let sfrBase10 = r.rawSfrBase10;
  let sfrLong10 = r.rawSfrLong10;
  let hasRectusFemorisRegion = r.hasRectusFemorisRegion;
  let hasGastrocRegion = r.hasGastrocRegion;
  let hasSoleusRegion = r.hasSoleusRegion;
  let tricepsLongHeadRegionPm = r.tricepsLongHeadRegionPm;

  // INV-01
  for (const m of r.muscles) {
    if (!ANATOMICAL_MUSCLE_SET_V4.has(m.id)) {
      pushUnique("INV-01_UNKNOWN_MUSCLE_ID");
      continue;
    }
    muscles.set(m.id, { roleCode: m.roleCode, weightPm: m.weightPm, scorePm: m.scorePm });
  }

  // INV-02
  for (const [a, b] of ANTAGONIST_PAIRS) {
    if (r.actionsPm[a] >= 700 && r.actionsPm[b] >= 700) {
      pushUnique("INV-02_ANTAGONIST_CONFLICT");
      hasHardReject = true;
    }
  }

  // INV-03
  let maxAction = 0;
  for (const w of r.actionsPm) {
    if (w > maxAction) maxAction = w;
  }
  if (maxAction < 500) {
    pushUnique("INV-03_EMPTY_KINEMATICS");
    hasHardReject = true;
  }

  // INV-11
  if (
    r.benchAngleDeg < -30 ||
    r.benchAngleDeg > 90 ||
    r.shoulderPlaneDeg < 0 ||
    r.shoulderPlaneDeg > 90 ||
    r.torsoAngleDeg < 0 ||
    r.torsoAngleDeg > 90
  ) {
    pushUnique("INV-11_IMPOSSIBLE_ANGLES");
    hasHardReject = true;
  }

  // INV-04
  if (r.actionsPm[11] >= 350 && r.actionsPm[13] >= 500) {
    const rf = muscles.get("rectus-femoris");
    if ((rf && (rf.roleCode !== 2 || rf.weightPm > 0)) || hasRectusFemorisRegion) {
      pushUnique("INV-04_BIARTICULAR_RF_INHIBITION");
      muscles.set("rectus-femoris", { roleCode: 2, weightPm: 0, scorePm: 250 });
      hasRectusFemorisRegion = false;
    }
  }

  // INV-05
  if (r.actionsPm[15] >= 500 && r.kneeFlexionDeg >= 65) {
    const gastroc = muscles.get("gastrocnemius");
    const soleus = muscles.get("soleus");
    if (
      (gastroc && (gastroc.roleCode !== 2 || gastroc.weightPm > 0)) ||
      !soleus ||
      soleus.roleCode !== 0 ||
      hasGastrocRegion ||
      !hasSoleusRegion
    ) {
      pushUnique("INV-05_GASTROC_ACTIVE_INSUFFICIENCY");
      muscles.set("gastrocnemius", { roleCode: 2, weightPm: 0, scorePm: 150 });
      muscles.set("soleus", { roleCode: 0, weightPm: 1000, scorePm: 1000 });
      hasGastrocRegion = false;
      hasSoleusRegion = true;
    }
  }

  // INV-06
  if (r.actionsPm[14] >= 700 && r.hipFlexionDeg >= 60 && r.romCode !== 2 && stretchScore < 3) {
    pushUnique("INV-06_SEATED_HAM_STRETCH");
    stretchScore = 3;
  }

  // INV-07
  if (r.actionsPm[10] >= 750 && r.shoulderFlexionDeg >= 75 && tricepsLongHeadRegionPm !== 1000) {
    pushUnique("INV-07_TRICEPS_OVERHEAD_LONG_HEAD");
    tricepsLongHeadRegionPm = 1000;
  }

  // INV-08
  if (r.supportTypeCode === 4 && r.torsoAngleDeg <= 55 && !muscles.has("erector-spinae")) {
    pushUnique("INV-08_SPINAL_STABILIZATION_REQUIRED");
    muscles.set("erector-spinae", { roleCode: 2, weightPm: 0, scorePm: 350 });
  }

  // INV-09
  if (
    r.supportTypeCode === 4 &&
    (r.implementCode === 0 || r.implementCode === 6) &&
    (r.actionsPm[13] >= 600 || r.actionsPm[11] >= 600) &&
    axialLoadPm < 1000
  ) {
    pushUnique("INV-09_FREE_AXIAL_FLOOR");
    axialLoadPm = r.actionsPm[13] >= 800 || r.actionsPm[11] >= 800 ? 1500 : 1000;
  }

  // INV-10
  if ((r.supportTypeCode === 1 || r.supportTypeCode === 0) && axialLoadPm > 500) {
    pushUnique("INV-10_SUPPORTED_AXIAL_CAP");
    axialLoadPm = 150;
  }

  // INV-12 & INV-13 (sorted deterministic ID order)
  const sortedIds = [...muscles.keys()].sort();
  for (const id of sortedIds) {
    const item = muscles.get(id)!;
    const validWeight = item.weightPm === 0 || item.weightPm === 500 || item.weightPm === 1000;
    if (!validWeight) {
      pushUnique("INV-12_WEIGHT_QUANTIZATION");
      item.weightPm = item.scorePm >= 750 ? 1000 : item.scorePm >= 420 ? 500 : 0;
    }
    const expectedWeight = item.roleCode === 0 ? 1000 : item.roleCode === 1 ? 500 : 0;
    if (item.weightPm !== expectedWeight) {
      pushUnique("INV-13_ROLE_WEIGHT_MISMATCH");
      item.weightPm = expectedWeight;
    }
  }

  // INV-14
  const clampedBase = Math.max(10, Math.min(100, sfrBase10));
  const clampedLong = Math.max(10, Math.min(clampedBase, sfrLong10));
  if (clampedBase !== sfrBase10 || clampedLong !== sfrLong10) {
    pushUnique("INV-14_SFR_BOUNDS");
    sfrBase10 = clampedBase;
    sfrLong10 = clampedLong;
  }

  let primaryCount = 0;
  const correctedMuscles: VerifyV2CorrectedMuscle[] = [];
  for (const id of sortedIds) {
    const item = muscles.get(id)!;
    if (item.roleCode === 0) primaryCount++;
    correctedMuscles.push({ id, roleCode: item.roleCode, weightPm: item.weightPm });
  }

  // INV-15
  if (primaryCount === 0) {
    pushUnique("INV-15_NO_PRIMARY_MUSCLE");
    hasHardReject = true;
  }

  const status: VerifyV2Response["status"] = hasHardReject
    ? "hard_reject_retry"
    : violations.length > 0
      ? "auto_corrected"
      : "valid";

  return {
    passed: !hasHardReject,
    status,
    axialLoadPm,
    stretchScore,
    sfrBase10,
    sfrLong10,
    hasRectusFemorisRegion,
    hasGastrocRegion,
    hasSoleusRegion,
    tricepsLongHeadRegionPm,
    primaryCount,
    violationCodes: violations,
    correctedMuscles,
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

function emptyActions(): number[] {
  return Array.from({ length: 20 }, () => 0);
}

function makeBaseV2(overrides: Partial<VerifyV2Request> = {}): VerifyV2Request {
  const actionsPm = emptyActions();
  actionsPm[0] = 900;
  return {
    benchAngleDeg: 0,
    shoulderPlaneDeg: 45,
    torsoAngleDeg: 0,
    shoulderFlexionDeg: 0,
    hipFlexionDeg: 0,
    kneeFlexionDeg: 0,
    supportTypeCode: 2,
    implementCode: 0,
    romCode: 0,
    axialLoadPm: 150,
    stretchScore: 2,
    rawSfrBase10: 75,
    rawSfrLong10: 65,
    hasRectusFemorisRegion: false,
    hasGastrocRegion: false,
    hasSoleusRegion: false,
    tricepsLongHeadRegionPm: 0,
    actionsPm,
    muscles: [{ id: "pectoralis-sternal", roleCode: 0, weightPm: 1000, scorePm: 900 }],
    ...overrides,
  };
}

function buildV2BoundaryCases(): VerifyV2Request[] {
  const cases: VerifyV2Request[] = [];
  // Clean valid baseline
  cases.push(makeBaseV2());
  // INV-01 unknown muscle + INV-15 when it was the only primary
  cases.push(
    makeBaseV2({
      muscles: [{ id: "fake-hallucination", roleCode: 0, weightPm: 1000, scorePm: 950 }],
    }),
  );
  // INV-02 all 6 antagonist pairs at 700/700 and 699/700
  for (const [a, b] of ANTAGONIST_PAIRS) {
    const conflict = emptyActions();
    conflict[a] = 700;
    conflict[b] = 700;
    cases.push(makeBaseV2({ actionsPm: conflict }));

    const noConflict = emptyActions();
    noConflict[a] = 699;
    noConflict[b] = 700;
    cases.push(makeBaseV2({ actionsPm: noConflict }));
  }
  // INV-03 empty kinematics at 499 vs 500
  cases.push(makeBaseV2({ actionsPm: Array.from({ length: 20 }, () => 499) }));
  const act500 = emptyActions();
  act500[7] = 500;
  cases.push(makeBaseV2({ actionsPm: act500 }));
  // INV-04 Lombard's paradox
  const squatAct = emptyActions();
  squatAct[11] = 350;
  squatAct[13] = 500;
  cases.push(
    makeBaseV2({
      actionsPm: squatAct,
      hasRectusFemorisRegion: true,
      muscles: [
        { id: "quadriceps-vasti", roleCode: 0, weightPm: 1000, scorePm: 900 },
        { id: "rectus-femoris", roleCode: 0, weightPm: 1000, scorePm: 850 },
      ],
    }),
  );
  // INV-05 gastroc active insufficiency
  const calfAct = emptyActions();
  calfAct[15] = 500;
  cases.push(
    makeBaseV2({
      actionsPm: calfAct,
      kneeFlexionDeg: 65,
      hasGastrocRegion: true,
      muscles: [{ id: "gastrocnemius", roleCode: 0, weightPm: 1000, scorePm: 900 }],
    }),
  );
  // INV-06 seated hamstring stretch (full vs shortened_partial)
  const hamAct = emptyActions();
  hamAct[14] = 700;
  cases.push(makeBaseV2({ actionsPm: hamAct, hipFlexionDeg: 60, romCode: 0, stretchScore: 1 }));
  cases.push(makeBaseV2({ actionsPm: hamAct, hipFlexionDeg: 60, romCode: 2, stretchScore: 1 }));
  // INV-07 overhead triceps long head
  const triAct = emptyActions();
  triAct[10] = 750;
  cases.push(makeBaseV2({ actionsPm: triAct, shoulderFlexionDeg: 75, tricepsLongHeadRegionPm: 500 }));
  // INV-08 spinal stabilization + INV-09 axial floor
  const rdlAct = emptyActions();
  rdlAct[11] = 800;
  cases.push(
    makeBaseV2({
      actionsPm: rdlAct,
      supportTypeCode: 4,
      implementCode: 6, // trap_bar
      torsoAngleDeg: 55,
      axialLoadPm: 500,
    }),
  );
  // INV-10 supported axial cap
  cases.push(makeBaseV2({ supportTypeCode: 0, axialLoadPm: 501 }));
  cases.push(makeBaseV2({ supportTypeCode: 1, axialLoadPm: 500 }));
  // INV-11 angle boundaries
  for (const patch of [
    { benchAngleDeg: -31 },
    { benchAngleDeg: -30 },
    { benchAngleDeg: 90 },
    { benchAngleDeg: 91 },
    { shoulderPlaneDeg: -1 },
    { shoulderPlaneDeg: 91 },
    { torsoAngleDeg: -1 },
    { torsoAngleDeg: 91 },
  ]) {
    cases.push(makeBaseV2(patch));
  }
  // INV-12 + INV-13 + INV-14 + INV-15 compound
  cases.push(
    makeBaseV2({
      rawSfrBase10: 5,
      rawSfrLong10: 255,
      muscles: [
        { id: "biceps-brachii", roleCode: 1, weightPm: 333, scorePm: 750 },
        { id: "brachialis", roleCode: 2, weightPm: 500, scorePm: 419 },
      ],
    }),
  );
  // Empty muscles list -> INV-15
  cases.push(makeBaseV2({ muscles: [] }));
  return cases;
}

function buildRandomV2Case(next: () => number): VerifyV2Request {
  const actionsPm = emptyActions();
  const activeCount = next() % 5;
  for (let k = 0; k < activeCount; k++) {
    const idx = next() % 20;
    const weights = [0, 349, 350, 499, 500, 599, 600, 699, 700, 749, 750, 799, 800, 1000];
    actionsPm[idx] = weights[next() % weights.length];
  }
  const musclePool = [
    ...ANATOMICAL_MUSCLES_V4,
    "unknown-muscle-a",
    "unknown-muscle-b",
    "fake_quad_head",
  ];
  const count = next() % 7;
  const used = new Set<string>();
  const muscles: VerifyV2MuscleInput[] = [];
  for (let m = 0; m < count; m++) {
    const id = musclePool[next() % musclePool.length];
    if (used.has(id)) continue;
    used.add(id);
    const weightChoices = [0, 150, 333, 500, 750, 1000, 1500, 2000];
    const scoreChoices = [0, 200, 419, 420, 749, 750, 1000];
    muscles.push({
      id,
      roleCode: next() % 3,
      weightPm: weightChoices[next() % weightChoices.length],
      scorePm: scoreChoices[next() % scoreChoices.length],
    });
  }
  const benchChoices = [-180, -31, -30, 0, 45, 90, 91, 180];
  const planeChoices = [-10, 0, 45, 90, 91];
  const torsoChoices = [-5, 0, 55, 56, 90, 91];
  const tricepsChoices = [0, 500, 1000];
  const axialChoices = [0, 150, 500, 501, 999, 1000, 1500, 2000];
  return {
    benchAngleDeg: benchChoices[next() % benchChoices.length],
    shoulderPlaneDeg: planeChoices[next() % planeChoices.length],
    torsoAngleDeg: torsoChoices[next() % torsoChoices.length],
    shoulderFlexionDeg: [0, 74, 75, 120, 180][next() % 5],
    hipFlexionDeg: [0, 59, 60, 85, 140][next() % 5],
    kneeFlexionDeg: [0, 64, 65, 90, 145][next() % 5],
    supportTypeCode: next() % 5,
    implementCode: next() % 8,
    romCode: next() % 3,
    axialLoadPm: axialChoices[next() % axialChoices.length],
    stretchScore: (next() % 3) + 1,
    rawSfrBase10: next() % 256,
    rawSfrLong10: next() % 256,
    hasRectusFemorisRegion: (next() & 1) === 1,
    hasGastrocRegion: (next() & 2) === 2,
    hasSoleusRegion: (next() & 4) === 4,
    tricepsLongHeadRegionPm: tricepsChoices[next() % tricepsChoices.length],
    actionsPm,
    muscles,
  };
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
    assert.equal(health.engine, EXPECTED_ENGINE_V1, `healthz engine must be ${EXPECTED_ENGINE_V1}`);
    assert.deepEqual(health.protocols, ["v1", "v2"], "healthz protocols must include v1 and v2");
    assert.match(health.binarySha256, SHA256_HEX, "healthz binarySha256 must be a 64-hex SHA-256 digest");
    assert.ok(typeof health.poolSize === "number" && health.poolSize >= 1, "healthz poolSize must be >= 1");
    if (expectedDigest) {
      assert.equal(
        health.binarySha256,
        expectedDigest,
        "healthz binarySha256 must match configured Rust worker binary",
      );
    }

    // --- Part 1: 1,024 Wire-V1 differential cases ---
    const nextV1 = lcg(0x7a6a4);
    const totalV1 = 1024;
    const boundariesV1: VerifyRequest[] = [
      { benchAngleDeg: -30, shoulderPlaneDeg: 0, torsoAngleDeg: 0, rawSfrBase10: 10, rawSfrLong10: 10, axialLoadPm: 150, isSupported: false, isFreeHeavyLegs: false, isHighDrive: false, antagonistAPm: 699, antagonistBPm: 700, muscleScorePm: 419, muscleRoleCode: 0 },
      { benchAngleDeg: -31, shoulderPlaneDeg: 90, torsoAngleDeg: 90, rawSfrBase10: 0, rawSfrLong10: 255, axialLoadPm: 1500, isSupported: true, isFreeHeavyLegs: true, isHighDrive: true, antagonistAPm: 700, antagonistBPm: 700, muscleScorePm: 420, muscleRoleCode: 1 },
      { benchAngleDeg: -180, shoulderPlaneDeg: 180, torsoAngleDeg: 180, rawSfrBase10: 9, rawSfrLong10: 9, axialLoadPm: 2000, isSupported: true, isFreeHeavyLegs: false, isHighDrive: false, antagonistAPm: 700, antagonistBPm: 699, muscleScorePm: 749, muscleRoleCode: 2 },
      { benchAngleDeg: 90, shoulderPlaneDeg: 90, torsoAngleDeg: 90, rawSfrBase10: 100, rawSfrLong10: 100, axialLoadPm: 500, isSupported: true, isFreeHeavyLegs: false, isHighDrive: false, antagonistAPm: 0, antagonistBPm: 0, muscleScorePm: 0, muscleRoleCode: 0 },
      { benchAngleDeg: 91, shoulderPlaneDeg: 91, torsoAngleDeg: 91, rawSfrBase10: 101, rawSfrLong10: 100, axialLoadPm: 999, isSupported: false, isFreeHeavyLegs: true, isHighDrive: false, antagonistAPm: 1000, antagonistBPm: 1000, muscleScorePm: 750, muscleRoleCode: 2 },
      { benchAngleDeg: 0, shoulderPlaneDeg: 45, torsoAngleDeg: 45, rawSfrBase10: 255, rawSfrLong10: 0, axialLoadPm: 0, isSupported: true, isFreeHeavyLegs: true, isHighDrive: true, antagonistAPm: 1000, antagonistBPm: 700, muscleScorePm: 1000, muscleRoleCode: 1 },
      { benchAngleDeg: 45, shoulderPlaneDeg: 45, torsoAngleDeg: 45, rawSfrBase10: 50, rawSfrLong10: 51, axialLoadPm: 501, isSupported: true, isFreeHeavyLegs: false, isHighDrive: false, antagonistAPm: 700, antagonistBPm: 700, muscleScorePm: 749, muscleRoleCode: 0 },
      { benchAngleDeg: 180, shoulderPlaneDeg: 0, torsoAngleDeg: 0, rawSfrBase10: 100, rawSfrLong10: 10, axialLoadPm: 1000, isSupported: false, isFreeHeavyLegs: true, isHighDrive: true, antagonistAPm: 699, antagonistBPm: 699, muscleScorePm: 420, muscleRoleCode: 2 },
    ];
    const samplesV1: VerifyRequest[] = [...boundariesV1];
    while (samplesV1.length < totalV1) {
      samplesV1.push({
        benchAngleDeg: (nextV1() % 361) - 180,
        shoulderPlaneDeg: nextV1() % 181,
        torsoAngleDeg: nextV1() % 181,
        rawSfrBase10: nextV1() % 256,
        rawSfrLong10: nextV1() % 256,
        axialLoadPm: [0, 150, 500, 501, 999, 1000, 1500, 2000][nextV1() % 8],
        isSupported: (nextV1() & 1) === 1,
        isFreeHeavyLegs: (nextV1() & 2) === 2,
        isHighDrive: (nextV1() & 4) === 4,
        antagonistAPm: nextV1() % 1001,
        antagonistBPm: nextV1() % 1001,
        muscleScorePm: nextV1() % 1001,
        muscleRoleCode: nextV1() % 3,
      });
    }

    for (let i = 0; i < samplesV1.length; i++) {
      const req = samplesV1[i];
      const expected = tsOracleV1(req);
      const res = await fetch(`${baseUrl}/v1/verify`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(req),
      });
      assert.equal(res.status, 200, `v1 case ${i} HTTP status`);
      assert.equal(res.headers.get("x-verifier-engine"), EXPECTED_ENGINE_V1, `v1 case ${i} engine header`);
      assert.equal(
        res.headers.get("x-verifier-binary-sha256"),
        health.binarySha256,
        `v1 case ${i} binary digest header`,
      );
      const got = (await res.json()) as VerifyResponse;
      assert.equal(got.wireProtocolVersion, "v1", `v1 case ${i} wireProtocolVersion`);
      assert.equal(got.engine, EXPECTED_ENGINE_V1, `v1 case ${i} body engine`);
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
        `v1 case ${i} mismatch for ${JSON.stringify(req)}`,
      );
      assert.ok(got.sfrLong10 >= 10 && got.sfrLong10 <= got.sfrBase10 && got.sfrBase10 <= 100);
    }

    // --- Part 2: 1,024 Wire-V2 full 15-invariant differential cases ---
    const nextV2 = lcg(0x7a6a42);
    const totalV2 = 1024;
    const samplesV2: VerifyV2Request[] = buildV2BoundaryCases();
    while (samplesV2.length < totalV2) {
      samplesV2.push(buildRandomV2Case(nextV2));
    }

    const observedViolations = new Set<string>();
    for (let i = 0; i < samplesV2.length; i++) {
      const req = samplesV2[i];
      const expected = tsOracleV2(req);
      const res = await fetch(`${baseUrl}/v2/verify`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(req),
      });
      assert.equal(res.status, 200, `v2 case ${i} HTTP status`);
      assert.equal(res.headers.get("x-verifier-engine"), EXPECTED_ENGINE_V2, `v2 case ${i} engine header`);
      assert.equal(
        res.headers.get("x-verifier-binary-sha256"),
        health.binarySha256,
        `v2 case ${i} binary digest header`,
      );
      const got = (await res.json()) as VerifyV2Response;
      assert.equal(got.wireProtocolVersion, "v2", `v2 case ${i} wireProtocolVersion`);
      assert.equal(got.engine, EXPECTED_ENGINE_V2, `v2 case ${i} body engine`);
      assert.deepEqual(
        {
          passed: got.passed,
          status: got.status,
          axialLoadPm: got.axialLoadPm,
          stretchScore: got.stretchScore,
          sfrBase10: got.sfrBase10,
          sfrLong10: got.sfrLong10,
          hasRectusFemorisRegion: got.hasRectusFemorisRegion,
          hasGastrocRegion: got.hasGastrocRegion,
          hasSoleusRegion: got.hasSoleusRegion,
          tricepsLongHeadRegionPm: got.tricepsLongHeadRegionPm,
          primaryCount: got.primaryCount,
          violationCodes: got.violationCodes,
          correctedMuscles: got.correctedMuscles,
        },
        expected,
        `v2 case ${i} mismatch for ${JSON.stringify(req)}`,
      );
      for (const code of got.violationCodes) observedViolations.add(code);
    }

    for (const code of ALL_15_INVARIANT_CODES) {
      assert.ok(observedViolations.has(code), `v2 differential suite did not exercise invariant ${code}`);
    }

    // --- Part 3: Assert persistent worker pool reuse across all 2,048 HTTP requests ---
    const afterHealthRes = await fetch(`${baseUrl}/healthz`);
    assert.equal(afterHealthRes.status, 200);
    const afterHealth = (await afterHealthRes.json()) as HealthResponse;
    assert.ok(
      typeof afterHealth.poolSize === "number" && typeof afterHealth.workerSpawns === "number",
      "healthz must report poolSize and workerSpawns",
    );
    assert.ok(
      afterHealth.workerSpawns >= 1 && afterHealth.workerSpawns <= afterHealth.poolSize,
      `expected persistent worker reuse: 1 <= workerSpawns (${afterHealth.workerSpawns}) <= poolSize (${afterHealth.poolSize}) across ${samplesV1.length + samplesV2.length} requests`,
    );

    console.log(
      `Differential tests PASSED (v1=${samplesV1.length}, v2=${samplesV2.length}, invariants=${observedViolations.size}/15, 0 mismatches, workerSpawns=${afterHealth.workerSpawns}/${afterHealth.poolSize}, sha256=${health.binarySha256}).`,
    );
  } finally {
    await stopChild(child);
  }
}

await main();
