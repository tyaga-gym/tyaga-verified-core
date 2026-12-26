import assert from "node:assert/strict";
import { execFileSync, spawn, type ChildProcessByStdio } from "node:child_process";
import { existsSync, readFileSync, statSync } from "node:fs";
import * as nodeModule from "node:module";
import { homedir } from "node:os";
import { dirname, resolve } from "node:path";
import { createInterface } from "node:readline";
import type { Readable, Writable } from "node:stream";
import { fileURLToPath, pathToFileURL } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = resolve(__dirname, "..", "..");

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

const UNKNOWN_MUSCLES = [
  "hallucinated-biceps",
  "fake_delt_head",
  "gluteus-minimus-invalid",
  "core-imaginary",
  "quad-phantom-9",
] as const;

const JOINT_ACTION_KEYS = [
  "shoulder_horizontal_adduction",
  "shoulder_flexion",
  "shoulder_extension_sagittal",
  "shoulder_adduction_frontal",
  "shoulder_abduction",
  "shoulder_horizontal_abduction",
  "shoulder_external_rotation",
  "scapular_retraction",
  "scapular_elevation",
  "elbow_flexion",
  "elbow_extension",
  "hip_extension",
  "hip_abduction",
  "knee_extension",
  "knee_flexion",
  "ankle_plantarflexion",
  "trunk_flexion",
  "trunk_anti_extension",
  "trunk_rotation",
  "spinal_isometric_extension",
] as const;

const SUPPORT_TYPES = [
  "machine_guided",
  "chest_or_back_supported",
  "lying",
  "seated_unsupported",
  "free_standing",
] as const;

const IMPLEMENT_TYPES = [
  "barbell",
  "ez_bar",
  "dumbbell",
  "cable",
  "machine",
  "bodyweight",
  "trap_bar",
  "belt",
] as const;

const ROM_MODES = ["full", "lengthened_partial", "shortened_partial"] as const;
const MUSCLE_ROLES = ["primary", "assistant", "stabilizer"] as const;

const ANTAGONIST_PAIRS: ReadonlyArray<readonly [number, number]> = [
  [9, 10],
  [13, 14],
  [0, 5],
  [1, 2],
  [4, 3],
  [16, 19],
];

interface MuscleInputV2 {
  id: string;
  roleCode: number; // 0..2
  weightPm: number; // 0..2000
  scorePm: number; // 0..1000
}

interface RequestV2 {
  benchAngleDeg: number;
  shoulderPlaneDeg: number;
  torsoAngleDeg: number;
  shoulderFlexionDeg: number;
  hipFlexionDeg: number;
  kneeFlexionDeg: number;
  supportType: number; // 0..4
  implement: number; // 0..7
  rom: number; // 0..2
  axialLoadPm: number; // 0..2000
  stretchScore: number; // 1..3
  rawSfrBase10: number; // 0..255
  rawSfrLong10: number; // 0..255
  hasRectusFemorisRegion: boolean;
  hasGastrocRegion: boolean;
  hasSoleusRegion: boolean;
  tricepsLongHeadRegionPm: number; // 0 | 500 | 1000
  actionsPm: number[]; // length 20, each 0..1000
  muscles: MuscleInputV2[];
}

interface CorrectedMuscle {
  id: string;
  roleCode: number;
  weightPm: number;
}

interface ParsedResponseV2 {
  rawLine: string;
  passed: boolean;
  status: number;
  axialLoadPm: number;
  stretchScore: number;
  sfrBase10: number;
  sfrLong10: number;
  hasRectusFemorisRegion: boolean;
  hasGastrocRegion: boolean;
  hasSoleusRegion: boolean;
  tricepsLongHeadRegionPm: number;
  primaryCount: number;
  violations: string[];
  violationSet: string[];
  correctedMuscles: CorrectedMuscle[];
}

function encodeRequestV2(req: RequestV2): string {
  assert.equal(req.actionsPm.length, 20, "actionsPm must have length 20");
  const musclesField =
    req.muscles.length === 0
      ? "-"
      : req.muscles.map((m) => `${m.id}:${m.roleCode}:${m.weightPm}:${m.scorePm}`).join(",");
  return (
    [
      "V2",
      req.benchAngleDeg,
      req.shoulderPlaneDeg,
      req.torsoAngleDeg,
      req.shoulderFlexionDeg,
      req.hipFlexionDeg,
      req.kneeFlexionDeg,
      req.supportType,
      req.implement,
      req.rom,
      req.axialLoadPm,
      req.stretchScore,
      req.rawSfrBase10,
      req.rawSfrLong10,
      req.hasRectusFemorisRegion ? 1 : 0,
      req.hasGastrocRegion ? 1 : 0,
      req.hasSoleusRegion ? 1 : 0,
      req.tricepsLongHeadRegionPm,
      ...req.actionsPm,
      musclesField,
    ].join("\t") + "\n"
  );
}

function parseResponseV2(line: string): ParsedResponseV2 {
  const fields = line.split("\t");
  assert.equal(fields.length, 14, `expected 14 V2 response fields, got ${fields.length}: ${line}`);
  assert.equal(fields[0], "V2", `expected V2 tag: ${line}`);
  const violations = fields[12] === "-" ? [] : fields[12].split(",");
  const correctedMuscles: CorrectedMuscle[] =
    fields[13] === "-"
      ? []
      : fields[13].split(",").map((entry) => {
          const [id, roleStr, weightStr] = entry.split(":");
          return { id, roleCode: Number(roleStr), weightPm: Number(weightStr) };
        });
  return {
    rawLine: line,
    passed: fields[1] === "1",
    status: Number(fields[2]),
    axialLoadPm: Number(fields[3]),
    stretchScore: Number(fields[4]),
    sfrBase10: Number(fields[5]),
    sfrLong10: Number(fields[6]),
    hasRectusFemorisRegion: fields[7] === "1",
    hasGastrocRegion: fields[8] === "1",
    hasSoleusRegion: fields[9] === "1",
    tricepsLongHeadRegionPm: Number(fields[10]),
    primaryCount: Number(fields[11]),
    violations,
    violationSet: Array.from(new Set(violations)).sort(),
    correctedMuscles,
  };
}

class LineOracleClient {
  private readonly name: string;
  private readonly child: ChildProcessByStdio<Writable, Readable, Readable>;
  private readonly lineIterator: AsyncIterator<string>;
  private readonly stderrChunks: string[] = [];

  constructor(name: string, binPath: string, args: string[] = []) {
    this.name = name;
    this.child = spawn(binPath, args, { stdio: ["pipe", "pipe", "pipe"] });
    this.child.stderr.on("data", (chunk: Buffer) => {
      if (this.stderrChunks.length < 32) {
        this.stderrChunks.push(chunk.toString("utf8"));
      }
    });
    const rl = createInterface({ input: this.child.stdout, crlfDelay: Infinity });
    this.lineIterator = rl[Symbol.asyncIterator]();
  }

  async queryRaw(wireLine: string): Promise<string> {
    await new Promise<void>((resolveWrite, rejectWrite) => {
      this.child.stdin.write(wireLine, (err) => (err ? rejectWrite(err) : resolveWrite()));
    });
    const next = await this.lineIterator.next();
    if (next.done) {
      throw new Error(
        `${this.name} terminated unexpectedly (exit=${this.child.exitCode}): ${this.stderrChunks.join("")}`,
      );
    }
    return next.value;
  }

  async query(wireLine: string): Promise<ParsedResponseV2> {
    return parseResponseV2(await this.queryRaw(wireLine));
  }

  async close(): Promise<void> {
    if (this.child.exitCode === null && this.child.signalCode === null) {
      this.child.stdin.end();
      await new Promise<void>((resolveExit) => {
        const timer = setTimeout(() => {
          this.child.kill("SIGKILL");
          resolveExit();
        }, 2000);
        this.child.once("exit", () => {
          clearTimeout(timer);
          resolveExit();
        });
      });
    }
    if (this.child.exitCode !== 0) {
      throw new Error(`${this.name} exited with code ${this.child.exitCode}: ${this.stderrChunks.join("")}`);
    }
  }
}

function ensureLeanOracleBinary(): string {
  const binPath = resolve(REPO_ROOT, "lean", ".lake", "build", "bin", "tyaga-lean-oracle");
  if (existsSync(binPath) && statSync(binPath).isFile()) {
    return binPath;
  }
  const leanDir = resolve(REPO_ROOT, "lean");
  const elanBin = resolve(homedir(), ".elan", "bin");
  const env = {
    ...process.env,
    PATH: `${elanBin}:${process.env.PATH ?? ""}`,
  };
  console.log("Building Lean 4 oracle via `lake build`...");
  execFileSync("lake", ["build"], { cwd: leanDir, env, stdio: "inherit" });
  assert.ok(existsSync(binPath) && statSync(binPath).isFile(), `Lean oracle binary missing after build: ${binPath}`);
  return binPath;
}

type TsVerifierFn = (req: RequestV2) => Omit<ParsedResponseV2, "rawLine" | "violations">;

let tsResolveHookInstalled = false;

function installTyagaCoreResolveHook() {
  if (tsResolveHookInstalled) return;
  tsResolveHookInstalled = true;
  const req = nodeModule.createRequire(import.meta.url);
  const tsPkgPath = resolve(REPO_ROOT, "..", "tyaga-core", "node_modules", "typescript", "lib", "typescript.js");
  const ts = existsSync(tsPkgPath)
    ? (req(tsPkgPath) as {
        transpileModule: (
          input: string,
          opts: { compilerOptions: { module: number; target: number; verbatimModuleSyntax?: boolean } },
        ) => { outputText: string };
        ModuleKind: { ESNext: number };
        ScriptTarget: { ES2022: number };
      })
    : null;
  const registerHooks = (nodeModule as unknown as {
    registerHooks?: (hooks: {
      resolve: (
        specifier: string,
        context: { parentURL?: string },
        nextResolve: (specifier: string, context: { parentURL?: string }) => unknown,
      ) => unknown;
      load?: (
        url: string,
        context: { format?: string },
        nextLoad: (url: string, context: { format?: string }) => unknown,
      ) => unknown;
    }) => void;
  }).registerHooks;
  if (typeof registerHooks === "function") {
    registerHooks({
      resolve(specifier, context, nextResolve) {
        if (
          context.parentURL?.includes("/tyaga-core/src/") &&
          specifier.startsWith(".") &&
          !/\.(ts|tsx|mts|js|mjs|cjs|json)$/.test(specifier)
        ) {
          const tsCandidate = new URL(`${specifier}.ts`, context.parentURL);
          if (existsSync(fileURLToPath(tsCandidate))) {
            return nextResolve(`${specifier}.ts`, context);
          }
          const idxCandidate = new URL(`${specifier}/index.ts`, context.parentURL);
          if (existsSync(fileURLToPath(idxCandidate))) {
            return nextResolve(`${specifier}/index.ts`, context);
          }
        }
        return nextResolve(specifier, context);
      },
      ...(ts
        ? {
            load(url, context, nextLoad) {
              if (url.startsWith("file://") && url.includes("/tyaga-core/src/") && url.endsWith(".ts")) {
                const raw = readFileSync(fileURLToPath(url), "utf8");
                const out = ts.transpileModule(raw, {
                  compilerOptions: {
                    module: ts.ModuleKind.ESNext,
                    target: ts.ScriptTarget.ES2022,
                  },
                });
                return { format: "module", shortCircuit: true, source: out.outputText };
              }
              return nextLoad(url, context);
            },
          }
        : {}),
    });
  }
}

async function loadTsBiomechanicalVerifier(): Promise<TsVerifierFn | null> {
  const verifierPath = resolve(REPO_ROOT, "..", "tyaga-core", "src", "domain", "BiomechanicalVerifier.ts");
  if (!existsSync(verifierPath)) {
    return null;
  }
  installTyagaCoreResolveHook();
  const mod = (await import(pathToFileURL(verifierPath).href)) as {
    BiomechanicalVerifier: new () => {
      verifyAndCorrect: (descriptor: unknown, rawOutput: unknown) => {
        passed: boolean;
        status: "valid" | "auto_corrected" | "hard_reject_retry";
        violations: Array<{ code: string }>;
        correctedResult: {
          muscles: Record<string, { role: "primary" | "assistant" | "stabilizer"; weight: number; score: number }>;
          primaryMuscles: string[];
          regions: Record<string, number | undefined>;
          axialLoadMultiplier: number;
          stretchScore: number;
          sfrBase: number;
          sfrLongLevers: number;
        };
      };
    };
  };
  const verifier = new mod.BiomechanicalVerifier();
  return (req: RequestV2) => {
    const actions: Record<string, number> = {};
    for (let i = 0; i < JOINT_ACTION_KEYS.length; i++) {
      if (req.actionsPm[i] > 0) {
        actions[JOINT_ACTION_KEYS[i]] = req.actionsPm[i] / 1000;
      }
    }
    const muscles: Record<string, { role: string; weight: number; score: number }> = {};
    for (const m of req.muscles) {
      muscles[m.id] = {
        role: MUSCLE_ROLES[m.roleCode],
        weight: m.weightPm / 1000,
        score: m.scorePm / 1000,
      };
    }
    const regions: Record<string, number> = {};
    if (req.hasRectusFemorisRegion) regions.quads_rectus_femoris = 1.0;
    if (req.hasGastrocRegion) regions.calves_gastroc = 1.0;
    if (req.hasSoleusRegion) regions.calves_soleus = 1.0;
    if (req.tricepsLongHeadRegionPm > 0) regions.triceps_long_head = req.tricepsLongHeadRegionPm / 1000;

    const descriptor = {
      actions,
      geometry: {
        benchAngleDeg: req.benchAngleDeg,
        shoulderPlaneDeg: req.shoulderPlaneDeg,
        torsoAngleDeg: req.torsoAngleDeg,
        shoulderFlexionDeg: req.shoulderFlexionDeg,
        hipFlexionDeg: req.hipFlexionDeg,
        kneeFlexionDeg: req.kneeFlexionDeg,
        forearmRotation: "neutral",
        stanceFootHeight: "mid",
        stanceWidth: "shoulder",
      },
      profile: {
        supportType: SUPPORT_TYPES[req.supportType],
        loadVector: "gravity_vertical",
        peakTorqueZone: "mid",
        laterality: "bilateral",
        implement: IMPLEMENT_TYPES[req.implement],
        rom: ROM_MODES[req.rom],
      },
    };
    const rawOutput = {
      muscles,
      primaryMuscles: [],
      assistantMuscles: [],
      stabilizerMuscles: [],
      zones10: {},
      regions,
      axialLoadMultiplier: req.axialLoadPm / 1000,
      jointRisk: {
        shoulder: 0,
        elbow: 0,
        wrist: 0,
        lumbar: 0,
        hip: 0,
        knee: 0,
        ankle: 0,
      },
      longLeverRiskDelta: {
        shoulder: 0,
        elbow: 0,
        wrist: 0,
        lumbar: 0,
        hip: 0,
        knee: 0,
        ankle: 0,
      },
      resistanceProfile: "mid",
      stretchScore: req.stretchScore,
      sfrBase: req.rawSfrBase10 / 10,
      sfrLongLevers: req.rawSfrLong10 / 10,
    };
    const res = verifier.verifyAndCorrect(descriptor, rawOutput);
    const statusMap = { valid: 0, auto_corrected: 1, hard_reject_retry: 2 } as const;
    const roleMap = { primary: 0, assistant: 1, stabilizer: 2 } as const;
    const correctedMuscles: CorrectedMuscle[] = Object.entries(res.correctedResult.muscles)
      .filter(([, v]) => v !== undefined)
      .map(([id, v]) => ({
        id,
        roleCode: roleMap[v.role],
        weightPm: Math.round(v.weight * 1000),
      }))
      .sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
    return {
      passed: res.passed,
      status: statusMap[res.status],
      axialLoadPm: Math.round(res.correctedResult.axialLoadMultiplier * 1000),
      stretchScore: res.correctedResult.stretchScore,
      sfrBase10: Math.round(res.correctedResult.sfrBase * 10),
      sfrLong10: Math.round(res.correctedResult.sfrLongLevers * 10),
      hasRectusFemorisRegion: res.correctedResult.regions.quads_rectus_femoris !== undefined,
      hasGastrocRegion: res.correctedResult.regions.calves_gastroc !== undefined,
      hasSoleusRegion: res.correctedResult.regions.calves_soleus !== undefined,
      tricepsLongHeadRegionPm: Math.round((res.correctedResult.regions.triceps_long_head ?? 0) * 1000),
      primaryCount: res.correctedResult.primaryMuscles.length,
      violationSet: Array.from(new Set(res.violations.map((v) => v.code))).sort(),
      correctedMuscles,
    };
  };
}

function lcg(seed: number): () => number {
  let state = seed >>> 0;
  return () => {
    state = (Math.imul(1664525, state) + 1013904223) >>> 0;
    return state;
  };
}

function makeBase(overrides: Partial<RequestV2> = {}): RequestV2 {
  const actionsPm = new Array<number>(20).fill(0);
  actionsPm[0] = 900;
  return {
    benchAngleDeg: 0,
    shoulderPlaneDeg: 45,
    torsoAngleDeg: 0,
    shoulderFlexionDeg: 0,
    hipFlexionDeg: 0,
    kneeFlexionDeg: 0,
    supportType: 2, // lying
    implement: 0, // barbell
    rom: 0, // full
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

function withActions(pairs: Array<[number, number]>): number[] {
  const arr = new Array<number>(20).fill(0);
  for (const [idx, val] of pairs) arr[idx] = val;
  return arr;
}

function buildTestSuite(total: number): RequestV2[] {
  const cases: RequestV2[] = [];

  // 1. Valid baseline
  cases.push(makeBase());

  // 2. INV-01 unknown muscles (single, multiple, only-unknown triggering INV-15 too)
  cases.push(
    makeBase({
      muscles: [
        { id: "pectoralis-sternal", roleCode: 0, weightPm: 1000, scorePm: 900 },
        { id: "hallucinated-biceps", roleCode: 0, weightPm: 1000, scorePm: 950 },
      ],
    }),
  );
  cases.push(
    makeBase({
      muscles: [
        { id: "hallucinated-biceps", roleCode: 0, weightPm: 1000, scorePm: 950 },
        { id: "fake_delt_head", roleCode: 1, weightPm: 500, scorePm: 500 },
      ],
    }),
  );

  // 3. INV-02 all 6 antagonist pairs at exact boundaries (700/700, 699/700, 700/699)
  for (const [a, b] of ANTAGONIST_PAIRS) {
    cases.push(makeBase({ actionsPm: withActions([[a, 700], [b, 700]]) }));
    cases.push(makeBase({ actionsPm: withActions([[a, 699], [b, 700]]) }));
    cases.push(makeBase({ actionsPm: withActions([[a, 700], [b, 699]]) }));
  }

  // 4. INV-03 empty kinematics boundaries
  cases.push(makeBase({ actionsPm: new Array<number>(20).fill(0) }));
  cases.push(makeBase({ actionsPm: new Array<number>(20).fill(499) }));
  cases.push(makeBase({ actionsPm: withActions([[19, 500]]) }));

  // 5. INV-04 Lombard's paradox (triggers, boundary misses, demoting sole primary -> INV-15)
  cases.push(
    makeBase({
      actionsPm: withActions([[11, 350], [13, 500]]),
      hasRectusFemorisRegion: true,
      muscles: [
        { id: "quadriceps-vasti", roleCode: 0, weightPm: 1000, scorePm: 900 },
        { id: "rectus-femoris", roleCode: 0, weightPm: 1000, scorePm: 850 },
      ],
    }),
  );
  cases.push(
    makeBase({
      actionsPm: withActions([[11, 350], [13, 500]]),
      hasRectusFemorisRegion: false,
      muscles: [{ id: "rectus-femoris", roleCode: 2, weightPm: 333, scorePm: 200 }],
    }),
  );
  cases.push(
    makeBase({
      actionsPm: withActions([[11, 350], [13, 500]]),
      hasRectusFemorisRegion: true,
      muscles: [{ id: "quadriceps-vasti", roleCode: 0, weightPm: 1000, scorePm: 900 }],
    }),
  );
  cases.push(
    makeBase({
      actionsPm: withActions([[11, 350], [13, 500]]),
      hasRectusFemorisRegion: false,
      muscles: [
        { id: "quadriceps-vasti", roleCode: 0, weightPm: 1000, scorePm: 900 },
        { id: "rectus-femoris", roleCode: 2, weightPm: 0, scorePm: 200 },
      ],
    }),
  );
  cases.push(
    makeBase({
      actionsPm: withActions([[11, 349], [13, 500]]),
      hasRectusFemorisRegion: true,
      muscles: [{ id: "rectus-femoris", roleCode: 0, weightPm: 1000, scorePm: 850 }],
    }),
  );

  // 6. INV-05 Gastroc active insufficiency (including soleus-clean/hasSoleusRegion=false edge case!)
  cases.push(
    makeBase({
      actionsPm: withActions([[15, 500]]),
      kneeFlexionDeg: 65,
      hasGastrocRegion: true,
      hasSoleusRegion: false,
      muscles: [{ id: "gastrocnemius", roleCode: 0, weightPm: 1000, scorePm: 900 }],
    }),
  );
  cases.push(
    makeBase({
      actionsPm: withActions([[15, 500]]),
      kneeFlexionDeg: 65,
      hasGastrocRegion: false,
      hasSoleusRegion: false,
      muscles: [
        { id: "gastrocnemius", roleCode: 2, weightPm: 0, scorePm: 150 },
        { id: "soleus", roleCode: 0, weightPm: 1000, scorePm: 900 },
      ],
    }),
  );
  cases.push(
    makeBase({
      actionsPm: withActions([[15, 500]]),
      kneeFlexionDeg: 65,
      hasGastrocRegion: false,
      hasSoleusRegion: false,
      muscles: [{ id: "soleus", roleCode: 0, weightPm: 500, scorePm: 800 }],
    }),
  );
  cases.push(
    makeBase({
      actionsPm: withActions([[15, 500]]),
      kneeFlexionDeg: 64,
      hasGastrocRegion: true,
      muscles: [{ id: "gastrocnemius", roleCode: 0, weightPm: 1000, scorePm: 900 }],
    }),
  );

  // 7. INV-06 Seated hamstring stretch
  cases.push(makeBase({ actionsPm: withActions([[14, 700]]), hipFlexionDeg: 60, rom: 0, stretchScore: 1 }));
  cases.push(makeBase({ actionsPm: withActions([[14, 700]]), hipFlexionDeg: 60, rom: 1, stretchScore: 2 }));
  cases.push(makeBase({ actionsPm: withActions([[14, 700]]), hipFlexionDeg: 60, rom: 2, stretchScore: 1 }));
  cases.push(makeBase({ actionsPm: withActions([[14, 700]]), hipFlexionDeg: 60, rom: 0, stretchScore: 3 }));
  cases.push(makeBase({ actionsPm: withActions([[14, 699]]), hipFlexionDeg: 60, rom: 0, stretchScore: 1 }));
  cases.push(makeBase({ actionsPm: withActions([[14, 700]]), hipFlexionDeg: 59, rom: 0, stretchScore: 1 }));

  // 8. INV-07 Overhead triceps long head
  cases.push(makeBase({ actionsPm: withActions([[10, 750]]), shoulderFlexionDeg: 75, tricepsLongHeadRegionPm: 0 }));
  cases.push(makeBase({ actionsPm: withActions([[10, 750]]), shoulderFlexionDeg: 75, tricepsLongHeadRegionPm: 500 }));
  cases.push(makeBase({ actionsPm: withActions([[10, 750]]), shoulderFlexionDeg: 75, tricepsLongHeadRegionPm: 1000 }));
  cases.push(makeBase({ actionsPm: withActions([[10, 749]]), shoulderFlexionDeg: 75, tricepsLongHeadRegionPm: 0 }));
  cases.push(makeBase({ actionsPm: withActions([[10, 750]]), shoulderFlexionDeg: 74, tricepsLongHeadRegionPm: 0 }));

  // 9. INV-08 Spinal stabilization required
  cases.push(makeBase({ supportType: 4, torsoAngleDeg: 55 }));
  cases.push(
    makeBase({
      supportType: 4,
      torsoAngleDeg: 55,
      muscles: [
        { id: "pectoralis-sternal", roleCode: 0, weightPm: 1000, scorePm: 900 },
        { id: "erector-spinae", roleCode: 1, weightPm: 500, scorePm: 550 },
      ],
    }),
  );
  cases.push(makeBase({ supportType: 4, torsoAngleDeg: 56 }));
  cases.push(makeBase({ supportType: 3, torsoAngleDeg: 0 }));

  // 10. INV-09 & INV-10 Axial floor & supported cap
  cases.push(makeBase({ supportType: 4, torsoAngleDeg: 80, implement: 0, actionsPm: withActions([[13, 600]]), axialLoadPm: 999 }));
  cases.push(makeBase({ supportType: 4, torsoAngleDeg: 80, implement: 6, actionsPm: withActions([[11, 800]]), axialLoadPm: 150 }));
  cases.push(makeBase({ supportType: 4, torsoAngleDeg: 80, implement: 0, actionsPm: withActions([[13, 800]]), axialLoadPm: 1000 }));
  cases.push(makeBase({ supportType: 4, torsoAngleDeg: 80, implement: 7, actionsPm: withActions([[13, 900]]), axialLoadPm: 150 }));
  cases.push(makeBase({ supportType: 0, axialLoadPm: 501 }));
  cases.push(makeBase({ supportType: 1, axialLoadPm: 1500 }));
  cases.push(makeBase({ supportType: 0, axialLoadPm: 500 }));

  // 11. INV-11 Angle boundaries
  cases.push(makeBase({ benchAngleDeg: -30, shoulderPlaneDeg: 0, torsoAngleDeg: 0 }));
  cases.push(makeBase({ benchAngleDeg: 90, shoulderPlaneDeg: 90, torsoAngleDeg: 90 }));
  cases.push(makeBase({ benchAngleDeg: -31 }));
  cases.push(makeBase({ benchAngleDeg: 91 }));
  cases.push(makeBase({ shoulderPlaneDeg: -1 }));
  cases.push(makeBase({ shoulderPlaneDeg: 91 }));
  cases.push(makeBase({ torsoAngleDeg: -1 }));
  cases.push(makeBase({ torsoAngleDeg: 91 }));

  // 12. INV-12 & INV-13 Weight quantization & role alignment
  cases.push(
    makeBase({
      muscles: [
        { id: "triceps-brachii", roleCode: 0, weightPm: 333, scorePm: 200 },
        { id: "biceps-brachii", roleCode: 1, weightPm: 777, scorePm: 420 },
      ],
    }),
  );
  cases.push(
    makeBase({
      muscles: [{ id: "pectoralis-sternal", roleCode: 0, weightPm: 888, scorePm: 750 }],
    }),
  );
  cases.push(
    makeBase({
      muscles: [
        { id: "pectoralis-sternal", roleCode: 0, weightPm: 500, scorePm: 900 },
        { id: "deltoid-anterior", roleCode: 2, weightPm: 500, scorePm: 419 },
      ],
    }),
  );

  // 13. INV-14 SFR bounds
  for (const [b, l] of [
    [0, 0],
    [9, 9],
    [10, 10],
    [100, 100],
    [101, 100],
    [255, 255],
    [50, 51],
    [80, 0],
    [0, 255],
  ]) {
    cases.push(makeBase({ rawSfrBase10: b, rawSfrLong10: l }));
  }

  // 14. INV-15 No primary muscle
  cases.push(makeBase({ muscles: [] }));
  cases.push(
    makeBase({
      muscles: [
        { id: "pectoralis-sternal", roleCode: 1, weightPm: 500, scorePm: 500 },
        { id: "deltoid-anterior", roleCode: 2, weightPm: 0, scorePm: 200 },
      ],
    }),
  );

  // Deterministic PRNG randomized coverage up to `total` cases
  const next = lcg(0x7a6a4202);
  const weightPool = [0, 150, 333, 500, 750, 1000, 1250, 2000];
  const scorePool = [0, 200, 419, 420, 600, 749, 750, 950, 1000];
  const axialPool = [0, 150, 500, 501, 999, 1000, 1500, 2000];
  const tricepsPool = [0, 500, 1000];
  const actionValPool = [0, 0, 0, 250, 350, 499, 500, 600, 699, 700, 750, 800, 950, 1000];

  while (cases.length < total) {
    const actionsPm = new Array<number>(20).fill(0);
    const activeCount = next() % 6; // 0..5 active actions
    for (let k = 0; k < activeCount; k++) {
      const idx = next() % 20;
      actionsPm[idx] = actionValPool[next() % actionValPool.length];
    }

    const muscleCount = next() % 9; // 0..8 muscles
    const usedIds = new Set<string>();
    const muscles: MuscleInputV2[] = [];
    for (let m = 0; m < muscleCount; m++) {
      const useUnknown = next() % 8 === 0;
      const id = useUnknown
        ? UNKNOWN_MUSCLES[next() % UNKNOWN_MUSCLES.length]
        : ANATOMICAL_MUSCLES_V4[next() % ANATOMICAL_MUSCLES_V4.length];
      if (usedIds.has(id)) continue;
      usedIds.add(id);
      muscles.push({
        id,
        roleCode: next() % 3,
        weightPm: weightPool[next() % weightPool.length],
        scorePm: scorePool[next() % scorePool.length],
      });
    }

    const validAngleBias = next() % 4 !== 0;
    const benchAngleDeg = validAngleBias ? (next() % 121) - 30 : (next() % 401) - 200;
    const shoulderPlaneDeg = validAngleBias ? next() % 91 : (next() % 241) - 40;
    const torsoAngleDeg = validAngleBias ? next() % 91 : (next() % 241) - 40;

    cases.push({
      benchAngleDeg,
      shoulderPlaneDeg,
      torsoAngleDeg,
      shoulderFlexionDeg: (next() % 226) - 45,
      hipFlexionDeg: next() % 141,
      kneeFlexionDeg: next() % 146,
      supportType: next() % 5,
      implement: next() % 8,
      rom: next() % 3,
      axialLoadPm: axialPool[next() % axialPool.length],
      stretchScore: (next() % 3) + 1,
      rawSfrBase10: next() % 256,
      rawSfrLong10: next() % 256,
      hasRectusFemorisRegion: (next() & 1) === 1,
      hasGastrocRegion: (next() & 2) === 2,
      hasSoleusRegion: (next() & 4) === 4,
      tricepsLongHeadRegionPm: tricepsPool[next() % tricepsPool.length],
      actionsPm,
      muscles,
    });
  }

  return cases;
}

function comparableShape(res: Omit<ParsedResponseV2, "rawLine" | "violations">) {
  return {
    passed: res.passed,
    status: res.status,
    axialLoadPm: res.axialLoadPm,
    stretchScore: res.stretchScore,
    sfrBase10: res.sfrBase10,
    sfrLong10: res.sfrLong10,
    hasRectusFemorisRegion: res.hasRectusFemorisRegion,
    hasGastrocRegion: res.hasGastrocRegion,
    hasSoleusRegion: res.hasSoleusRegion,
    tricepsLongHeadRegionPm: res.tricepsLongHeadRegionPm,
    primaryCount: res.primaryCount,
    violationSet: res.violationSet,
    correctedMuscles: res.correctedMuscles,
  };
}

async function queryP1(leanClient: LineOracleClient, parts: Array<string | number | boolean>): Promise<string[]> {
  const encoded = ["P1", ...parts.map((v) => (typeof v === "boolean" ? (v ? 1 : 0) : String(v)))].join("\t") + "\n";
  const line = await leanClient.queryRaw(encoded);
  const fields = line.split("\t");
  assert.equal(fields[0], "P1", `expected P1 response, got: ${line}`);
  return fields.slice(1);
}

function makePrng(seed: number): () => number {
  let s = seed >>> 0;
  return () => {
    s ^= s << 13;
    s ^= s >>> 17;
    s ^= s << 5;
    return s >>> 0;
  };
}

async function runPeriodizationChecks(leanClient: LineOracleClient, requireTs: boolean): Promise<number> {
  let checks = 0;

  // Always verify Lean's PeriodizationSpec P1 wire protocol standalone (works even without sibling tyaga-core).
  const stimMatrix = [
    ["H", "S", "M"],
    ["S", "M", "H"],
    ["S", "H", "M"],
    ["M", "H", "S"],
    ["H", "S", "M"],
    ["M", "S", "H"],
  ] as const;
  for (let d = 0; d < 6; d++) {
    for (let w = 0; w < 3; w++) {
      const [stim] = await queryP1(leanClient, ["stimulus", d, w]);
      assert.equal(stim, stimMatrix[d][w], `standalone stimulus mismatch day=${d} w=${w}`);
      checks++;
    }
  }
  // Standalone witnesses: rawWeekStart([0], 0) === 1, RIR monotonicity, repCap, assisted_bodyweight duality, waveLoad zero drift, 5-state restAdvice
  const [del0, , start0] = await queryP1(leanClient, ["schedule", "0", 0]);
  assert.equal(del0, "1");
  assert.equal(start0, "1");
  const [compW1, upgW1] = await queryP1(leanClient, ["upgrade", 1, 1, 1, 1, 0, 1, 1, 0, 4000, 30, 20]);
  assert.equal(compW1, "1");
  assert.equal(upgW1, "1");
  const [compRir4, upgRir4] = await queryP1(leanClient, ["upgrade", 1, 1, 1, 1, 1, 1, 1, 5000, 5000, 40, 20]);
  assert.equal(compRir4, "1");
  assert.equal(upgRir4, "1");
  const [outLoad17, outReps17, outCap17] = await queryP1(leanClient, [
    "adapt", 0, 12, 15, 30, 16, 4000, 4500, 500, 4000, 3500, 0, 3, 1, 1, 1, 30, 1, 1, 1, 1, 1, 1,
  ]);
  assert.deepEqual([outLoad17, outReps17, outCap17], ["4000", "17", "17"]);
  const [outLoad45, outReps45, outCap45] = await queryP1(leanClient, [
    "adapt", 0, 12, 15, 30, 17, 4000, 4500, 500, 4000, 3500, 0, 3, 1, 1, 1, 20, 1, 1, 1, 1, 1, 1,
  ]);
  assert.deepEqual([outLoad45, outReps45, outCap45], ["4500", "12", "15"]);
  // Assisted bodyweight duality witness: 10 -> 5 kg assist (BW=80 -> baseline=70 kg, 7.1% <= 10%)
  const [assistLoad, assistReps, assistCap] = await queryP1(leanClient, [
    "adapt", 2, 6, 10, 30, 10, 1000, 500, 500, 7000, 1500, 0, 3, 1, 1, 1, 20, 1, 1, 1, 1, 1, 1,
  ]);
  assert.deepEqual([assistLoad, assistReps, assistCap], ["500", "6", "10"]);
  // WaveLoad exact identity at 7.5 kg (zero float64 drift)
  const [, , waveId] = await queryP1(leanClient, ["wave", 750, 1, 20, 1, 20, 250, 250]);
  assert.equal(waveId, "750");
  // RestAdvice unknown Set 2+ never auto-increases
  const [restUnk] = await queryP1(leanClient, ["rest", 4, 0, 30, 250, 4000]);
  assert.equal(restUnk, "0");
  // v3 safety witnesses: coldGap & extended/superLong never allow bumps, P0 outranks P1 even at conf=0
  const [coldDrop, coldStop, coldBump] = await queryP1(leanClient, ["v3intra", 5, 2, 3, 0, 1, 2, 0]);
  assert.deepEqual([coldDrop, coldStop, coldBump], ["0", "0", "0"]);
  const [p0El, p1El, p0Wins] = await queryP1(leanClient, ["arbiter", 0, 10, 1, 95]);
  assert.deepEqual([p0El, p1El, p0Wins], ["1", "1", "1"]);
  checks += 10;

  const coreDomainDir = resolve(REPO_ROOT, "..", "tyaga-core", "src", "domain");
  if (!existsSync(resolve(coreDomainDir, "LaidDupPlan.ts"))) {
    if (requireTs) {
      throw new Error(`--require-ts set, but sibling tyaga-core was not found at ${coreDomainDir}`);
    }
    console.log(`Lean P1 standalone periodization check PASSED (${checks} checks; sibling tyaga-core absent).`);
    return checks;
  }

  installTyagaCoreResolveHook();
  const [
    { LAID_V2_STIMULUS },
    { EquipmentStepPolicy },
    { LaidDupPlan },
    { LaidV2Log },
    { LaidV2Progression },
    { ProgressionEngine, toProgressionInventory },
    { IntraSessionAutoregulator },
    { ConflictArbiter },
    { makeExerciseEntry, makeSets },
  ] = await Promise.all([
    import(pathToFileURL(resolve(coreDomainDir, "laidDupData.ts")).href),
    import(pathToFileURL(resolve(coreDomainDir, "EquipmentStepPolicy.ts")).href),
    import(pathToFileURL(resolve(coreDomainDir, "LaidDupPlan.ts")).href),
    import(pathToFileURL(resolve(coreDomainDir, "LaidV2Log.ts")).href),
    import(pathToFileURL(resolve(coreDomainDir, "LaidV2Progression.ts")).href),
    import(pathToFileURL(resolve(coreDomainDir, "ProgressionEngine.ts")).href),
    import(pathToFileURL(resolve(coreDomainDir, "IntraSessionAutoregulator.ts")).href),
    import(pathToFileURL(resolve(coreDomainDir, "ConflictArbiter.ts")).href),
    import(pathToFileURL(resolve(REPO_ROOT, "..", "tyaga-core", "src", "lib", "model.ts")).href),
  ]);

  const rand = makePrng(0x7a9a2026);
  const pick = <T,>(arr: readonly T[]): T => arr[rand() % arr.length];

  // 1. DUP v2 staggered stimulus matrix (all 6 days x 3 weeks)
  const days = ["legs1", "push1", "pull1", "legs2", "push2", "pull2"] as const;
  for (let d = 0; d < days.length; d++) {
    for (let w = 0; w < 3; w++) {
      const [stim] = await queryP1(leanClient, ["stimulus", d, w]);
      assert.equal(stim, LAID_V2_STIMULUS[days[d]][w], `stimulus mismatch ${days[d]}[${w}]`);
      checks++;
    }
  }

  // 2. Schedule deloads / weekPosition / rawWeekStart (unconditional including w=0, deload at 0, consecutive [3,4], duplicates [4,4])
  const deloadConfigs: number[][] = [[], [0], [0, 1], [6], [3, 4], [4, 4], [3, 7], [1, 5, 9], [9, 1, 5]];
  for (const deloads of deloadConfigs) {
    const csv = deloads.length ? deloads.join(",") : "-";
    const p = { deloadWeeks: deloads.length ? deloads : undefined, version: "v2" as const };
    for (let w = 0; w <= 11; w++) {
      const [isDelBit, posStr, rawStartStr] = await queryP1(leanClient, ["schedule", csv, w]);
      assert.equal(isDelBit === "1", LaidDupPlan.isDeloadWeek(p, w), `isDeloadWeek mismatch deloads=${csv} w=${w}`);
      assert.equal(Number(posStr), LaidDupPlan.weekPosition(p, w).week, `weekPosition mismatch deloads=${csv} w=${w}`);
      assert.equal(Number(rawStartStr), LaidDupPlan.rawWeekStart(p, w), `rawWeekStart mismatch deloads=${csv} w=${w}`);
      checks++;
    }
  }

  // 3. LaidV2Progression.loadComparable + upgradeAllowed (curated + 200 DRT boundary cases)
  const upgradeScenarios = [
    { exerciseId: "leg-extension", mode: "normal", suppressed: false, trustedRest: true, tmKg: undefined, targetLoad: 0, actualLoad: 40, actualRir: 3, targetRir: 2 },
    { exerciseId: "facepull-er", mode: "normal", suppressed: false, trustedRest: true, tmKg: undefined, targetLoad: 50, actualLoad: 50, actualRir: 4, targetRir: 2 },
    { exerciseId: "facepull-er", mode: "normal", suppressed: false, trustedRest: true, tmKg: undefined, targetLoad: 50, actualLoad: 50, actualRir: 5, targetRir: 2 },
    { exerciseId: "facepull-er", mode: "normal", suppressed: false, trustedRest: true, tmKg: undefined, targetLoad: 50, actualLoad: 50, actualRir: 0, targetRir: 2 },
    { exerciseId: "facepull-er", mode: "normal", suppressed: false, trustedRest: false, tmKg: undefined, targetLoad: 50, actualLoad: 50, actualRir: 3, targetRir: 2 },
    { exerciseId: "facepull-er", mode: "normal", suppressed: true, trustedRest: true, tmKg: undefined, targetLoad: 50, actualLoad: 50, actualRir: 3, targetRir: 2 },
    { exerciseId: "facepull-er", mode: "deload", suppressed: false, trustedRest: true, tmKg: undefined, targetLoad: 50, actualLoad: 50, actualRir: 3, targetRir: 2 },
    { exerciseId: "leg-extension", mode: "normal", suppressed: false, trustedRest: true, tmKg: undefined, targetLoad: 100, actualLoad: 105, actualRir: 2, targetRir: 2 },
    { exerciseId: "leg-extension", mode: "normal", suppressed: false, trustedRest: true, tmKg: undefined, targetLoad: 100, actualLoad: 106, actualRir: 2, targetRir: 2 },
    { exerciseId: "leg-extension", mode: "normal", suppressed: false, trustedRest: true, tmKg: undefined, targetLoad: 40, actualLoad: 40, actualRir: null, targetRir: 2 },
    { exerciseId: "pullup-weighted", mode: "normal", suppressed: false, trustedRest: true, tmKg: undefined, targetLoad: 0, actualLoad: 10, actualRir: 2, targetRir: 2 },
    { exerciseId: "pullup-weighted", mode: "normal", suppressed: false, trustedRest: true, tmKg: undefined, targetLoad: 10, actualLoad: 15, actualRir: 2, targetRir: 2 },
    { exerciseId: "squat", mode: "normal", suppressed: false, trustedRest: true, tmKg: 100, targetLoad: 85, actualLoad: 85, actualRir: 2, targetRir: 2.5 },
    { exerciseId: "squat", mode: "normal", suppressed: false, trustedRest: true, tmKg: 100, targetLoad: 85, actualLoad: 85, actualRir: 1.5, targetRir: 2.5 },
  ] as Array<{
    exerciseId: string;
    mode: "normal" | "deload";
    suppressed: boolean;
    trustedRest: boolean;
    tmKg: number | undefined;
    targetLoad: number;
    actualLoad: number;
    actualRir: number | null;
    targetRir: number;
  }>;

  const upgExercises = ["leg-extension", "facepull-er", "squat", "pullup-weighted"] as const;
  const upgRirs = [null, 0, 0.5, 1, 1.5, 2, 2.5, 3, 4, 5] as const;
  for (let i = 0; i < 200; i++) {
    const targetLoad = pick([0, 10, 20, 40, 50, 100]);
    const actualLoad =
      targetLoad === 0
        ? pick([0, 10, 40])
        : Math.max(0, Math.round((targetLoad + pick([-6, -5, -2.5, 0, 2.5, 5, 6])) * 100) / 100);
    upgradeScenarios.push({
      exerciseId: pick(upgExercises),
      mode: (rand() & 7) === 0 ? "deload" : "normal",
      suppressed: (rand() & 7) === 1,
      trustedRest: (rand() & 3) !== 0,
      tmKg: (rand() & 3) === 0 ? 100 : undefined,
      targetLoad,
      actualLoad,
      actualRir: pick(upgRirs),
      targetRir: pick([1, 1.5, 2, 2.5, 3]),
    });
  }

  for (const sc of upgradeScenarios) {
    const entry = makeExerciseEntry(sc.exerciseId);
    const ctx = LaidV2Log.context(entry);
    const isAddedBw = sc.exerciseId === "pullup-weighted";
    const set = {
      id: "s1",
      weight: sc.actualLoad,
      reps: 16,
      rir: sc.actualRir,
      warmup: false,
      done: true,
      laidV2: {
        ...(sc.actualRir !== null ? { rirSource: "explicit" as const } : {}),
        ...(sc.suppressed ? { suppressed: true } : {}),
        ...(sc.trustedRest ? { rest: { source: "measured" as const, warmupSeconds: 90 } } : {}),
        plan: {
          cycleId: "c1",
          slot: "legs1" as const,
          scheduledDate: "2026-12-01",
          week: 0,
          wave: 1 as const,
          stimulus: "H" as const,
          role: "aux" as const,
          context: ctx,
          index: 0,
          ...(sc.tmKg !== undefined ? { tmKg: sc.tmKg } : {}),
          mode: sc.mode,
          target: { loadKg: sc.targetLoad, reps: 15, min: 12, max: 15, rir: sc.targetRir, restSeconds: 90 },
        },
      },
    };
    const tsComp = LaidV2Progression.loadComparable(entry, set);
    const tsUpg = LaidV2Progression.upgradeAllowed(entry, set);
    const isLoadable =
      sc.targetLoad === 0 && sc.tmKg === undefined && sc.actualLoad > 0 ? true : !isAddedBw;
    const [leanComp, leanUpg] = await queryP1(leanClient, [
      "upgrade",
      sc.mode === "normal",
      !sc.suppressed,
      sc.trustedRest,
      true,
      sc.tmKg !== undefined,
      isLoadable,
      sc.actualRir !== null,
      Math.round(sc.targetLoad * 100),
      Math.round(sc.actualLoad * 100),
      sc.actualRir === null ? 0 : Math.round(sc.actualRir * 10),
      Math.round(sc.targetRir * 10),
    ]);
    assert.equal(leanComp === "1", tsComp, `loadComparable mismatch ${JSON.stringify(sc)}`);
    assert.equal(leanUpg === "1", tsUpg, `upgradeAllowed mismatch ${JSON.stringify(sc)}`);
    checks++;
  }

  // 4. EquipmentStepPolicy.classifyJumpCg DRT (500 boundary-biased cases across 10%/12.5%/25%/35%/50%/100%)
  const stratCode = { direct: 0, ladder_first_set: 1, intensify_or_swap: 2 } as const;
  const boundaryBaselines = [0, 200, 400, 600, 800, 1000, 1500, 2000, 4000, 5000, 7000, 8000, 10000];
  const boundaryDeltas = [0, 50, 100, 125, 200, 250, 300, 350, 500, 750, 1000];
  for (let i = 0; i < 500; i++) {
    const baselineCg = i < 120 ? pick(boundaryBaselines) : (rand() % 15000);
    const deltaCg = i < 120 ? pick(boundaryDeltas) : (rand() % 2000);
    const baseRepMin = pick([5, 6, 8, 10, 12, 15]);
    const baseRepMax = baseRepMin + pick([0, 2, 3, 4, 5, 8]);
    const repCap = pick([20, 30, 35]);
    const tsTier = EquipmentStepPolicy.classifyJumpCg(deltaCg, baselineCg, baseRepMin, baseRepMax, repCap);
    const [relPm, repBonus, effMax, maxPm, strat] = await queryP1(leanClient, [
      "step_policy",
      deltaCg,
      baselineCg,
      baseRepMin,
      baseRepMax,
      repCap,
    ]);
    assert.equal(Number(relPm), tsTier.relJumpPm, `step_policy relJumpPm mismatch delta=${deltaCg} base=${baselineCg}`);
    assert.equal(Number(repBonus), tsTier.repBonus, `step_policy repBonus mismatch delta=${deltaCg} base=${baselineCg}`);
    assert.equal(Number(effMax), tsTier.effectiveRepMax, `step_policy effMax mismatch delta=${deltaCg} base=${baselineCg}`);
    assert.equal(Number(maxPm), tsTier.maxJumpPm, `step_policy maxJumpPm mismatch delta=${deltaCg} base=${baselineCg}`);
    assert.equal(Number(strat), stratCode[tsTier.strategy], `step_policy strategy mismatch delta=${deltaCg} base=${baselineCg}`);
    checks++;
  }

  // 5. LaidDupPlan.adaptV2AuxSets differential check across equipment steps, ladder, >50% cap, assisted_bodyweight, high reps, mixed sets, no-rest, early failure
  const inv = toProgressionInventory();
  const rack246 = toProgressionInventory({ dumbbellStepsKg: [2, 4, 6, 8, 10, 12.5] });
  const adaptCases = [
    { exerciseId: "leg-extension", repMin: 12, repMax: 15, weight: 40, repsList: [16, 16, 16], rir: 3, trustedRest: true, shortRest: false, allowProgress: true, inv },
    { exerciseId: "leg-extension", repMin: 12, repMax: 15, weight: 40, repsList: [17, 17, 17], rir: 2, trustedRest: true, shortRest: false, allowProgress: true, inv },
    { exerciseId: "leg-extension", repMin: 12, repMax: 15, weight: 50, repsList: [15, 12, 12], rir: 3, trustedRest: true, shortRest: false, allowProgress: true, inv },
    { exerciseId: "leg-extension", repMin: 12, repMax: 15, weight: 40, repsList: [16, 16, 16], rir: 3, trustedRest: false, shortRest: false, allowProgress: true, inv },
    { exerciseId: "lateral", repMin: 12, repMax: 15, weight: 10, repsList: [17, 17, 17], rir: 2, trustedRest: true, shortRest: false, allowProgress: true, inv },
    { exerciseId: "lateral", repMin: 12, repMax: 15, weight: 4, repsList: [20, 20, 20], rir: 2, trustedRest: true, shortRest: false, allowProgress: true, inv },
    { exerciseId: "lateral", repMin: 12, repMax: 15, weight: 2, repsList: [30, 30, 30], rir: 3, trustedRest: true, shortRest: false, allowProgress: true, inv: rack246 },
    { exerciseId: "lat-pulldown", repMin: 8, repMax: 12, weight: 10, repsList: [27, 27, 27], rir: 2, trustedRest: true, shortRest: false, allowProgress: true, inv },
    { exerciseId: "pullup-assisted", repMin: 6, repMax: 10, weight: 10, bodyMassKg: 80, repsList: [10, 10, 10], rir: 2, trustedRest: true, shortRest: false, allowProgress: true, inv },
    { exerciseId: "curl-preacher-ez", repMin: 8, repMax: 12, weight: 30, repsList: [12, 12, 12], rir: 2, trustedRest: true, shortRest: false, allowProgress: true, inv },
    { exerciseId: "curl-preacher-ez", repMin: 8, repMax: 12, weight: 30, repsList: [6, 8, 8], rir: 0, trustedRest: true, shortRest: false, allowProgress: true, inv },
    { exerciseId: "leg-extension", repMin: 12, repMax: 15, weight: 40, repsList: [16, 16, 16], rir: 3, trustedRest: true, shortRest: false, allowProgress: false, inv },
  ] as Array<{
    exerciseId: string;
    repMin: number;
    repMax: number;
    weight: number;
    bodyMassKg?: number;
    repsList: number[];
    rir: number;
    trustedRest: boolean;
    shortRest: boolean;
    allowProgress: boolean;
    inv: ReturnType<typeof toProgressionInventory>;
  }>;

  for (const ac of adaptCases) {
    const baseEntry = {
      ...makeExerciseEntry(ac.exerciseId),
      repMin: ac.repMin,
      repMax: ac.repMax,
      ...(ac.bodyMassKg !== undefined ? { bodyMassKg: ac.bodyMassKg } : {}),
    };
    const isAssisted = ac.exerciseId === "pullup-assisted";
    const prevSets = ac.repsList.map((r, idx) => ({
      id: `p-${idx}`,
      weight: isAssisted ? 0 : ac.weight,
      ...(isAssisted ? { assistanceKg: ac.weight } : {}),
      reps: r,
      rir: ac.rir,
      warmup: false,
      done: true,
      laidV2: {
        rirSource: "explicit" as const,
        ...(ac.trustedRest ? { rest: { source: "measured" as const, ...(idx === 0 ? { warmupSeconds: 90 } : { sameSeconds: 90 }) } } : {}),
        plan: {
          cycleId: "c1",
          slot: "legs1" as const,
          scheduledDate: "2026-12-01",
          week: 1,
          wave: 1 as const,
          stimulus: "H" as const,
          role: "aux" as const,
          context: LaidV2Log.context(baseEntry),
          index: idx,
          mode: "normal" as const,
          target: { loadKg: ac.weight, reps: ac.repMin, min: ac.repMin, max: ac.repMax, rir: 2, restSeconds: 90 },
        },
      },
    }));
    const tplEntry = {
      ...baseEntry,
      sets: ac.repsList.map((_, idx) => ({
        ...makeSets(1, isAssisted ? 0 : ac.weight, ac.repMin)[0],
        ...(isAssisted ? { assistanceKg: ac.weight } : {}),
        id: `t-${idx}`,
      })),
    };
    const tsOut = LaidDupPlan.adaptV2AuxSets({
      day: "legs1",
      entry: tplEntry,
      inWave: 1,
      version: "v2",
      previousSets: prevSets,
      allowProgress: ac.allowProgress,
      inv: ac.inv,
    });
    const stepInfo = LaidV2Progression.stepExtension(baseEntry, ac.weight, ac.inv, {
      baseRepMin: ac.repMin,
      baseRepMax: ac.repMax,
    });
    const effRepMax = Math.min(stepInfo.repCap, ac.repMax + stepInfo.repBonus);
    const lowerStep = LaidV2Progression.nextLoad(baseEntry, ac.weight, ac.inv, false);
    const comparableTop = (idx: number) =>
      ac.allowProgress && prevSets[idx].reps >= effRepMax && LaidV2Progression.upgradeAllowed(baseEntry, prevSets[idx]);
    const groupReady = comparableTop(0) && (prevSets.length === 1 || comparableTop(1) && prevSets.at(-1)!.reps >= ac.repMin &&
      LaidV2Progression.upgradeAllowed(baseEntry, prevSets.at(-1)!));
    const upg0 = LaidV2Progression.upgradeAllowed(baseEntry, prevSets[0]);
    const prevCg = Math.round(ac.weight * 100);
    const candCg = Math.round(stepInfo.candidate * 100);
    const baselineCg = isAssisted && ac.bodyMassKg !== undefined ? Math.round((ac.bodyMassKg - ac.weight) * 100) : prevCg;
    const [leanLoadCg, leanReps] = await queryP1(leanClient, [
      "adapt",
      isAssisted ? 2 : 0,
      ac.repMin,
      ac.repMax,
      stepInfo.repCap,
      prevSets[0].reps,
      prevCg,
      candCg,
      Math.abs(candCg - prevCg),
      baselineCg,
      Math.round(lowerStep * 100),
      0,
      ac.repsList.length,
      ac.allowProgress,
      upg0,
      true,
      Math.round(ac.rir * 10),
      true,
      !ac.shortRest,
      ac.trustedRest,
      LaidV2Progression.loadComparable(baseEntry, prevSets[0]),
      groupReady,
      true,
    ]);
    const tsLoad0 = LaidV2Log.load(baseEntry, tsOut.sets[0]);
    assert.equal(Number(leanLoadCg), Math.round(tsLoad0 * 100), `adapt weight mismatch ${JSON.stringify(ac)}`);
    assert.equal(Number(leanReps), tsOut.sets[0].reps, `adapt reps mismatch ${JSON.stringify(ac)}`);
    checks++;
  }

  // 6. waveLoad PW_45 integer DRT (600 boundary-biased cases including half-step midpoints, equal eff reps, rir=0, 15-22->6-8, 6->20)
  const wavePrevs = [250, 500, 750, 1000, 1250, 1500, 2000, 2500, 2750, 4000, 6000, 8250, 10000, 14500];
  const waveSteps = [100, 200, 250, 500];
  for (let i = 0; i < 600; i++) {
    const prevCg = i < 150 ? pick(wavePrevs) : (1 + (rand() % 400)) * 50;
    const prevReps = i < 100 ? pick([1, 3, 6, 8, 10, 12, 15, 18, 20, 22]) : 1 + (rand() % 30);
    const rir10 = pick([0, 5, 10, 15, 20, 25, 30, 40, 50]);
    const targetReps = i < 100 ? pick([1, 3, 6, 8, 10, 12, 15, 20]) : 1 + (rand() % 25);
    const targetRir10 = pick([5, 10, 15, 20, 25, 30, 35]);
    const stepCg = pick(waveSteps);
    const minLoadCg = pick([0, stepCg, 2000]);
    const tsWave = LaidV2Progression.waveLoadIntegerCg({
      prevCg,
      prevReps,
      rir10,
      targetReps,
      targetRir10,
      stepCg,
      minLoadCg,
    });
    const [lNum, lDen, lSnap] = await queryP1(leanClient, [
      "wave",
      prevCg,
      prevReps,
      rir10,
      targetReps,
      targetRir10,
      stepCg,
      minLoadCg,
    ]);
    assert.equal(Number(lNum), tsWave.clampedNum, `wave num mismatch i=${i}`);
    assert.equal(Number(lDen), tsWave.clampedDen, `wave den mismatch i=${i}`);
    assert.equal(Number(lSnap), tsWave.snappedCg, `wave snap mismatch i=${i} prevCg=${prevCg}`);
    checks++;
  }

  // 7. 5-state LaidV2Progression.restAdvice <-> Lean 4 differential check (all 5 states x percent/aux x RIR x step sizes <=15% and >15%)
  const restStateSpecs = [
    { code: 0, index: 0, rest: undefined },                                                      // first_set
    { code: 1, index: 1, rest: { source: "measured" as const, sameSeconds: 90 } },               // normal
    { code: 2, index: 1, rest: { source: "measured" as const, sameSeconds: 30 } },               // short
    { code: 3, index: 1, rest: { source: "measured" as const, sameSeconds: 300 } },              // long
    { code: 4, index: 1, rest: undefined },                                                      // unknown (Set 2+ no timer)
  ] as const;
  for (const rs of restStateSpecs) {
    for (const isPct of [false, true]) {
      for (const rir of [0, 1, 2, 3, 4]) {
        for (const [stepKg, baseKg] of [
          [2.5, 40],   // 6.25% <= 15%
          [5, 40],     // 12.5% <= 15%
          [6, 40],     // 15.0% <= 15%
          [7.5, 40],   // 18.75% > 15%
          [10, 40],    // 25.0% > 15%
        ] as const) {
          const entry = { ...makeExerciseEntry("lateral"), repMin: 12, repMax: 15 };
          const ctx = LaidV2Log.context(entry);
          const customInv = toProgressionInventory({
            dumbbellStepsKg: [baseKg, baseKg + stepKg],
          });
          const planBase = {
            cycleId: "c1",
            slot: "legs1" as const,
            scheduledDate: "2026-12-01",
            week: 1,
            wave: 1 as const,
            stimulus: "H" as const,
            role: isPct ? ("work" as const) : ("aux" as const),
            context: ctx,
            ...(isPct ? { tmKg: 100 } : {}),
            mode: "normal" as const,
            target: { loadKg: baseKg, reps: 15, min: 12, max: 15, rir: 2, restSeconds: 90 },
          };
          const doneSet = {
            id: "s-done",
            weight: baseKg,
            reps: 19,
            rir,
            warmup: false,
            done: true,
            laidV2: {
              rirSource: "explicit" as const,
              ...(rs.rest ? { rest: rs.rest } : {}),
              plan: { ...planBase, index: rs.index },
            },
          };
          const nextSet = {
            id: "s-next",
            weight: baseKg,
            reps: 15,
            rir: null,
            warmup: false,
            done: false,
            laidV2: {
              plan: { ...planBase, index: rs.index + 1 },
            },
          };
          const tsAdvice = LaidV2Progression.restAdvice(entry, doneSet, nextSet, customInv);
          const tsAllowsIncrease = tsAdvice?.increase !== undefined;
          const [allowedBit] = await queryP1(leanClient, [
            "rest",
            rs.code,
            isPct,
            Math.round(rir * 10),
            Math.round(stepKg * 100),
            Math.round(baseKg * 100),
          ]);
          assert.equal(
            allowedBit === "1",
            tsAllowsIncrease,
            `restAdvice mismatch state=${rs.code} pct=${isPct} rir=${rir} step=${stepKg} base=${baseKg}`,
          );
          checks++;
        }
      }
    }
  }

  // 8. ProgressionEngine.evaluateTmUpdate hysteresis
  const tmStatusCode = { hold: 0, pending_increase: 1, increased: 2, pending_decrease: 3, decreased: 4 } as const;
  for (const actualReps of [2, 3, 4, 5, 6, 7, 8, 9]) {
    for (const actualRIR of [0, 1, 2, 3, 4, null]) {
      for (const posStreak of [0, 1]) {
        for (const negStreak of [0, 1]) {
          for (const isCycleEndTest of [false, true]) {
            const tsRes = ProgressionEngine.evaluateTmUpdate({
              currentTM: 100,
              targetReps: 5,
              targetRIR: 2,
              actualReps,
              actualRIR,
              positiveStreak: posStreak,
              negativeStreak: negStreak,
              isCycleEndTest,
            });
            const [stCode, pctBp, nextPos, nextNeg] = await queryP1(leanClient, [
              "tm",
              Math.round(tsRes.pDelta * 100),
              posStreak,
              negStreak,
              isCycleEndTest,
            ]);
            assert.equal(Number(stCode), tmStatusCode[tsRes.status], `tm status mismatch pDelta=${tsRes.pDelta}`);
            assert.equal(Number(pctBp), Math.round(tsRes.changePct * 10000), `tm pct mismatch pDelta=${tsRes.pDelta}`);
            assert.equal(Number(nextPos), tsRes.stateUpdated.positiveStreak);
            assert.equal(Number(nextNeg), tsRes.stateUpdated.negativeStreak);
            checks++;
          }
        }
      }
    }
  }

  // 9. LaidDupPlan.v2TmLiftDecision DRT (600 randomized cases across all safety vetoes)
  const v2TmCode = { unchanged: 0, increased: 1, decreased: 2 } as const;
  const dirCode = { none: 0, up: 1, down: 2 } as const;
  for (let i = 0; i < 600; i++) {
    const fromWeek = pick([1, 2, 3, 4, 5, 6, 7, 8]);
    const inDeload = (rand() & 7) === 0;
    const hasOldStage = (rand() & 3) === 0;
    const currentTmHalfKg = pick([40, 80, 110, 200, 216, 240, 300, 998, 1000]);
    const oldStageHalfKg = hasOldStage ? Math.max(2, currentTmHalfKg + pick([-5, 0, 2, 4, 6])) : 0;
    const hasPreviousPair = hasOldStage && (rand() & 1) === 1;
    const resetWeek = pick([-1, 0, 3, 5, 6, 8]);
    const jointGuardBlocked = (rand() & 7) === 1;
    const fatigueBlocked = (rand() & 7) === 2;
    const confirmedDir = pick(["none", "up", "up", "down"] as const);
    const needsConfirmation = (rand() & 3) === 0;
    const automatic = (rand() & 1) === 1;
    const deficit = (rand() & 3) === 1;
    const minGainBp = pick([-200, 0, 150, 299, 300, 450]);
    const minDelta100 = pick([-300, -150, 0, 150, 299, 300, 400]);
    const maxJumpBp = pick([0, 100, 150, 250]);
    const peakJumpBlocked = (rand() & 3) === 2;
    const tsDec = LaidDupPlan.v2TmLiftDecision({
      fromWeek,
      inDeload,
      hasOldStage,
      oldStageHalfKg,
      hasPreviousPair,
      resetWeek,
      jointGuardBlocked,
      fatigueBlocked,
      confirmedDir,
      needsConfirmation,
      automatic,
      deficit,
      minGainBp,
      minDelta100,
      currentTmHalfKg,
      maxJumpBp,
      peakJumpBlocked,
    });
    const [stCode, nextHalf] = await queryP1(leanClient, [
      "v2tm",
      fromWeek,
      inDeload,
      hasOldStage,
      oldStageHalfKg,
      hasPreviousPair,
      resetWeek,
      jointGuardBlocked,
      fatigueBlocked,
      dirCode[confirmedDir],
      needsConfirmation,
      automatic,
      deficit,
      minGainBp,
      minDelta100,
      currentTmHalfKg,
      maxJumpBp,
      peakJumpBlocked,
    ]);
    assert.equal(Number(stCode), v2TmCode[tsDec.status], `v2tm status mismatch i=${i}`);
    assert.equal(Number(nextHalf), tsDec.nextTmHalfKg, `v2tm nextHalf mismatch i=${i}`);
    checks++;
  }

  // 10. ProgressionEngine.evaluateDetraining schedule
  for (const gap of [0, 1, 6, 7, 13, 14, 27, 28, 55, 56, 90]) {
    const tsDet = ProgressionEngine.evaluateDetraining(gap);
    const [actBit, wPm, vPm, rirFloor, ramp] = await queryP1(leanClient, ["detrain", gap]);
    assert.equal(actBit === "1", tsDet.active);
    assert.equal(Number(wPm), Math.round(tsDet.weightMultiplier * 1000));
    assert.equal(Number(vPm), Math.round(tsDet.volumeMultiplier * 1000));
    assert.equal(Number(rirFloor), tsDet.rirFloor ?? 0);
    assert.equal(Number(ramp), tsDet.rampSessions);
    checks++;
  }

  // 11. Square-root-free IntraSessionAutoregulator.classifyStatus + evaluate DRT (600+ cases, RAW targetReps & dev100)
  const intraCode = { deadzone: 0, high_performance: 1, fatigued: 2, severe_drop: 3 } as const;
  for (const remainingSetsCount of [0, 1, 2, 3]) {
    for (const targetReps of [5, 10, 15, 20]) {
      for (const actualReps of [targetReps - 4, targetReps - 2, targetReps, targetReps + 3, targetReps + 5]) {
        for (const actualRIR of [null, 0, 1, 2, 4]) {
          const tsIntra = IntraSessionAutoregulator.evaluate({
            exerciseId: "leg-extension",
            isCompoundAxial: false,
            loadMode: "machine_stack",
            plannedWeight: 50,
            targetReps,
            targetRIR: 2,
            actualReps,
            actualRIR,
            remainingSetsCount,
          });
          const [stCode, notifyBit, dropBit] = await queryP1(leanClient, [
            "intra",
            remainingSetsCount,
            targetReps,
            Math.round(tsIntra.deviation * 100),
          ]);
          assert.equal(Number(stCode), intraCode[tsIntra.status], `intra status mismatch target=${targetReps} actual=${actualReps} rir=${actualRIR}`);
          assert.equal(notifyBit === "1", tsIntra.shouldNotify);
          assert.equal(dropBit === "1", tsIntra.dropLastSet);
          checks++;
        }
      }
    }
  }
  for (let i = 0; i < 400; i++) {
    const remainingSets = rand() % 5;
    const targetReps = 1 + (rand() % 40);
    const dev100 = (rand() % 1001) - 500; // -5.00 .. +5.00 in hundredths
    const tsCl = IntraSessionAutoregulator.classifyStatus(remainingSets, targetReps, dev100);
    const [stCode, notifyBit, dropBit] = await queryP1(leanClient, ["intra", remainingSets, targetReps, dev100]);
    assert.equal(Number(stCode), intraCode[tsCl.status], `intra DRT mismatch rem=${remainingSets} r=${targetReps} dev100=${dev100}`);
    assert.equal(notifyBit === "1", tsCl.shouldNotify);
    assert.equal(dropBit === "1", tsCl.dropLastSet);
    checks++;
  }

  // 12. tyaga-core v3 Rest-Aware IntraSessionAutoregulator.evaluateV3 safety boundaries <-> Lean 4
  const v3RestCodes = {
    first_set: 0,
    normal: 1,
    short: 2,
    extended: 3,
    super_long: 4,
    cold_gap: 5,
    unknown: 6,
  } as const;
  for (const restClass of ["first_set", "normal", "short", "extended", "super_long", "cold_gap", "unknown"] as const) {
    for (const setNumber of [1, 2, 3]) {
      for (const actualReps of [2, 8, 14]) {
        for (const hasJointPain of [false, true]) {
          const tsV3 = IntraSessionAutoregulator.evaluateV3({
            exerciseId: "bench",
            isCompoundAxial: false,
            tier: "compound",
            loadMode: "total_external",
            plannedWeight: 100,
            targetReps: 8,
            targetRIR: 2,
            actualReps,
            actualRIR: actualReps >= 12 ? 4 : 0,
            remainingSetsCount: 2,
            setNumber,
            baseWeight: 100,
            baseReps: 8,
            baseRIR: 2,
            actualRestSec: restClass === "short" ? 60 : restClass === "super_long" ? 300 : restClass === "cold_gap" ? 800 : 135,
            plannedRestSec: 135,
            restClass,
            consecutiveFatigueDrops: 0,
            hasJointPain,
            isCircuit: false,
          });
          const [allowDropBit, allowStopBit, allowBumpBit] = await queryP1(leanClient, [
            "v3intra",
            v3RestCodes[restClass],
            setNumber,
            2,
            false,
            true,
            0,
            hasJointPain,
          ]);
          if (allowDropBit === "0") {
            assert.equal(tsV3.loadDropPct < 0, false, `v3 drop safety violated restClass=${restClass} set=${setNumber}`);
          }
          if (allowStopBit === "0") {
            assert.equal(tsV3.dropLastSet, false, `v3 Stop-Set safety violated restClass=${restClass} set=${setNumber}`);
          }
          if (allowBumpBit === "0") {
            assert.notEqual(tsV3.status, "high_performance", `v3 bump guard violated restClass=${restClass} set=${setNumber} pain=${hasJointPain}`);
          }
          checks++;
        }
      }
    }
  }

  // 13. tyaga-core v3 ConflictArbiter priority & confidence gating <-> Lean 4
  const prioList = ["P0", "P1", "P2", "P3", "P4"] as const;
  for (let ai = 0; ai < prioList.length; ai++) {
    for (let bi = 0; bi < prioList.length; bi++) {
      if (ai === bi) continue;
      for (const confA of [20, 60, 90]) {
        for (const confB of [20, 60, 90]) {
          const candA = {
            id: "a",
            priority: prioList[ai],
            domain: ai === 0 ? "joint_safety" : "progression",
            rootCauseKey: "k-a",
            confidence: confA / 100,
            title: "A",
            detail: "A",
            suggestion: "A",
          } as const;
          const candB = {
            id: "b",
            priority: prioList[bi],
            domain: bi === 0 ? "energy_safety" : "hypertrophy",
            rootCauseKey: "k-b",
            confidence: confB / 100,
            title: "B",
            detail: "B",
            suggestion: "B",
          } as const;
          const arb = ConflictArbiter.arbitrate([candA as never, candB as never]);
          const [elA, elB, aWins] = await queryP1(leanClient, ["arbiter", ai, confA, bi, confB]);
          if (elA === "0") {
            assert.notEqual(arb.primary?.id, "a");
            assert.notEqual(arb.secondary?.id, "a");
          }
          if (elA === "1" && elB === "1") {
            assert.equal(arb.primary?.id, aWins === "1" ? "a" : "b");
          }
          checks++;
        }
      }
    }
  }

  console.log(`Lean P1 periodization/progression DRT differential check PASSED (Lean 4 <-> TypeScript): ${checks} checks, 0 mismatches.`);
  return checks;
}

async function main() {
  const requireTs = process.argv.includes("--require-ts") || process.env.REQUIRE_TS_PARITY === "1";
  const leanBin = ensureLeanOracleBinary();
  const rustBin = resolve(
    REPO_ROOT,
    process.env.VERIFIER_WORKER_BIN ?? "worker/target/release/tyaga-verifier-worker",
  );
  assert.ok(existsSync(rustBin) && statSync(rustBin).isFile(), `Rust worker binary not found: ${rustBin}`);

  const tsVerify = await loadTsBiomechanicalVerifier();
  if (requireTs && !tsVerify) {
    throw new Error("--require-ts set, but sibling tyaga-core BiomechanicalVerifier.ts was not found");
  }
  const cases = buildTestSuite(1024);

  const leanClient = new LineOracleClient("lean-oracle", leanBin);
  const rustClient = new LineOracleClient("rust-worker", rustBin, ["--daemon"]);

  const invariantHits = new Map<string, number>();

  try {
    for (let i = 0; i < cases.length; i++) {
      const req = cases[i];
      const wireLine = encodeRequestV2(req);
      const [leanRes, rustRes] = await Promise.all([
        leanClient.query(wireLine),
        rustClient.query(wireLine),
      ]);

      // 1. Lean vs Rust: exact byte-for-byte wire-v2 equality (including violation order!)
      assert.equal(
        leanRes.rawLine,
        rustRes.rawLine,
        `case ${i} Lean vs Rust wire mismatch:\n  req:  ${wireLine.trim()}\n  lean: ${leanRes.rawLine}\n  rust: ${rustRes.rawLine}`,
      );
      assert.deepEqual(comparableShape(leanRes), comparableShape(rustRes), `case ${i} Lean vs Rust field mismatch`);

      // 2. Lean vs TypeScript BiomechanicalVerifier (when sibling tyaga-core is present)
      if (tsVerify) {
        const tsRes = tsVerify(req);
        assert.deepEqual(
          comparableShape(leanRes),
          comparableShape(tsRes),
          `case ${i} Lean vs TS mismatch for ${JSON.stringify(req)}`,
        );
      }

      // 3. Sanity invariant checks matching proved Lean theorems
      assert.ok(
        leanRes.sfrLong10 >= 10 && leanRes.sfrLong10 <= leanRes.sfrBase10 && leanRes.sfrBase10 <= 100,
        `case ${i} SFR bounds violated`,
      );
      assert.equal(leanRes.passed, leanRes.status !== 2, `case ${i} passed/status coherence violated`);
      if (leanRes.status === 0) {
        assert.equal(leanRes.violations.length, 0, `case ${i} valid status with non-empty violations`);
      }

      for (const code of leanRes.violationSet) {
        invariantHits.set(code, (invariantHits.get(code) ?? 0) + 1);
      }
    }

    await runPeriodizationChecks(leanClient, requireTs);
  } finally {
    await Promise.all([leanClient.close(), rustClient.close()]);
  }

  // Verify every single one of INV-01..INV-15 was triggered at least once across the suite!
  const expectedCodes = [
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
  ];
  for (const code of expectedCodes) {
    assert.ok((invariantHits.get(code) ?? 0) > 0, `test suite failed to cover invariant ${code}`);
  }

  const mode = tsVerify ? "3-way (Lean 4 + Rust + TypeScript)" : "2-way (Lean 4 + Rust)";
  console.log(
    `Lean oracle differential check PASSED [${mode}]: ${cases.length}/${cases.length} cases, 0 mismatches, all 15 invariants covered.`,
  );
}

await main();
