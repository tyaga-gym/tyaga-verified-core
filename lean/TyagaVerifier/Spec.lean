namespace TyagaVerifier

/-- Role of an anatomical muscle assignment (wire codes 0, 1, 2). -/
inductive MuscleRole where
  | primary
  | assistant
  | stabilizer
  deriving DecidableEq, Repr

namespace MuscleRole

def toCode : MuscleRole → Nat
  | .primary => 0
  | .assistant => 1
  | .stabilizer => 2

def ofCode? : Nat → Option MuscleRole
  | 0 => some .primary
  | 1 => some .assistant
  | 2 => some .stabilizer
  | _ => none

/-- Expected fixed-point permille weight for each muscle role (INV-13). -/
def expectedWeightPm : MuscleRole → Nat
  | .primary => 1000
  | .assistant => 500
  | .stabilizer => 0

end MuscleRole

/-- Exercise support classification (wire codes 0..4). -/
inductive SupportType where
  | machine_guided
  | chest_or_back_supported
  | lying
  | seated_unsupported
  | free_standing
  deriving DecidableEq, Repr

namespace SupportType

def toCode : SupportType → Nat
  | .machine_guided => 0
  | .chest_or_back_supported => 1
  | .lying => 2
  | .seated_unsupported => 3
  | .free_standing => 4

def ofCode? : Nat → Option SupportType
  | 0 => some .machine_guided
  | 1 => some .chest_or_back_supported
  | 2 => some .lying
  | 3 => some .seated_unsupported
  | 4 => some .free_standing
  | _ => none

end SupportType

/-- Exercise implement classification (wire codes 0..7). -/
inductive ImplementType where
  | barbell
  | ez_bar
  | dumbbell
  | cable
  | machine
  | bodyweight
  | trap_bar
  | belt
  deriving DecidableEq, Repr

namespace ImplementType

def toCode : ImplementType → Nat
  | .barbell => 0
  | .ez_bar => 1
  | .dumbbell => 2
  | .cable => 3
  | .machine => 4
  | .bodyweight => 5
  | .trap_bar => 6
  | .belt => 7

def ofCode? : Nat → Option ImplementType
  | 0 => some .barbell
  | 1 => some .ez_bar
  | 2 => some .dumbbell
  | 3 => some .cable
  | 4 => some .machine
  | 5 => some .bodyweight
  | 6 => some .trap_bar
  | 7 => some .belt
  | _ => none

end ImplementType

/-- Range-of-motion mode (wire codes 0..2). -/
inductive RomMode where
  | full
  | lengthened_partial
  | shortened_partial
  deriving DecidableEq, Repr

namespace RomMode

def toCode : RomMode → Nat
  | .full => 0
  | .lengthened_partial => 1
  | .shortened_partial => 2

def ofCode? : Nat → Option RomMode
  | 0 => some .full
  | 1 => some .lengthened_partial
  | 2 => some .shortened_partial
  | _ => none

end RomMode

/-- Final verification verdict status (wire codes 0..2). -/
inductive VerifyStatus where
  | valid
  | auto_corrected
  | hard_reject_retry
  deriving DecidableEq, Repr

namespace VerifyStatus

def toCode : VerifyStatus → Nat
  | .valid => 0
  | .auto_corrected => 1
  | .hard_reject_retry => 2

end VerifyStatus

/-- Closed dictionary of the 35 anatomical muscles from `KinematicTypesV4.ts`. -/
def ANATOMICAL_MUSCLES_V4 : List String := [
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
  "erector-spinae"
]

/-- Number of canonical `JointActionKey` entries. -/
def ACTION_COUNT : Nat := 20

/-- Canonical `JointActionKey` indices referenced by biomechanical invariants. -/
def ACT_SHOULDER_HORIZ_ADD : Nat := 0
def ACT_SHOULDER_FLEXION : Nat := 1
def ACT_SHOULDER_EXT_SAGITTAL : Nat := 2
def ACT_SHOULDER_ADD_FRONTAL : Nat := 3
def ACT_SHOULDER_ABDUCTION : Nat := 4
def ACT_SHOULDER_HORIZ_ABD : Nat := 5
def ACT_ELBOW_FLEXION : Nat := 9
def ACT_ELBOW_EXTENSION : Nat := 10
def ACT_HIP_EXTENSION : Nat := 11
def ACT_KNEE_EXTENSION : Nat := 13
def ACT_KNEE_FLEXION : Nat := 14
def ACT_ANKLE_PLANTARFLEXION : Nat := 15
def ACT_TRUNK_FLEXION : Nat := 16
def ACT_SPINAL_ISO_EXTENSION : Nat := 19

/-- All 6 antagonist joint-action index pairs (INV-02). -/
def ANTAGONIST_PAIR_INDICES : List (Nat × Nat) := [
  (ACT_ELBOW_FLEXION, ACT_ELBOW_EXTENSION),
  (ACT_KNEE_EXTENSION, ACT_KNEE_FLEXION),
  (ACT_SHOULDER_HORIZ_ADD, ACT_SHOULDER_HORIZ_ABD),
  (ACT_SHOULDER_FLEXION, ACT_SHOULDER_EXT_SAGITTAL),
  (ACT_SHOULDER_ABDUCTION, ACT_SHOULDER_ADD_FRONTAL),
  (ACT_TRUNK_FLEXION, ACT_SPINAL_ISO_EXTENSION)
]

/-- Single muscle assignment in permille fixed-point representation. -/
structure MuscleEntry where
  id : String
  role : MuscleRole
  weightPm : Nat
  scorePm : Nat
  deriving DecidableEq, Repr

/-- Complete input record to `BiomechanicalVerifier` (wire-v2 fixed-point representation). -/
structure VerifyInput where
  benchAngleDeg : Int
  shoulderPlaneDeg : Int
  torsoAngleDeg : Int
  shoulderFlexionDeg : Int
  hipFlexionDeg : Int
  kneeFlexionDeg : Int
  supportType : SupportType
  implement : ImplementType
  rom : RomMode
  axialLoadPm : Nat
  stretchScore : Nat
  rawSfrBase10 : Nat
  rawSfrLong10 : Nat
  hasRectusFemorisRegion : Bool
  hasGastrocRegion : Bool
  hasSoleusRegion : Bool
  tricepsLongHeadRegionPm : Nat
  actionsPm : Array Nat
  muscles : List MuscleEntry
  deriving Repr

/-- Complete deterministic verification result from `BiomechanicalVerifier`. -/
structure VerifyOutput where
  passed : Bool
  status : VerifyStatus
  axialLoadPm : Nat
  stretchScore : Nat
  sfrBase10 : Nat
  sfrLong10 : Nat
  hasRectusFemorisRegion : Bool
  hasGastrocRegion : Bool
  hasSoleusRegion : Bool
  tricepsLongHeadRegionPm : Nat
  primaryCount : Nat
  violations : List String
  correctedMuscles : List MuscleEntry
  deriving DecidableEq, Repr

/-- Read joint action weight in permille at canonical index `idx` (defaults to 0). -/
def actionAt (actions : Array Nat) (idx : Nat) : Nat :=
  actions.getD idx 0

/-- Maximum joint action permille weight across the 20 canonical joint actions. -/
def maxAction (actions : Array Nat) : Nat :=
  (List.range ACTION_COUNT).foldl (fun acc i => max acc (actionAt actions i)) 0

/-- Prop: anatomical angle bounds from INV-11 hold. -/
def validAngles (inp : VerifyInput) : Prop :=
  (-30 ≤ inp.benchAngleDeg ∧ inp.benchAngleDeg ≤ 90) ∧
  (0 ≤ inp.shoulderPlaneDeg ∧ inp.shoulderPlaneDeg ≤ 90) ∧
  (0 ≤ inp.torsoAngleDeg ∧ inp.torsoAngleDeg ≤ 90)

/-- Executable check for INV-11 anatomical angle bounds. -/
def validAnglesBool (inp : VerifyInput) : Bool :=
  decide (-30 ≤ inp.benchAngleDeg) && decide (inp.benchAngleDeg ≤ 90) &&
  decide (0 ≤ inp.shoulderPlaneDeg) && decide (inp.shoulderPlaneDeg ≤ 90) &&
  decide (0 ≤ inp.torsoAngleDeg) && decide (inp.torsoAngleDeg ≤ 90)

/-- Prop: at least one antagonist pair has both actions ≥ 700 permille (INV-02). -/
def hasAntagonistConflict (actions : Array Nat) : Prop :=
  ∃ p ∈ ANTAGONIST_PAIR_INDICES, actionAt actions p.1 ≥ 700 ∧ actionAt actions p.2 ≥ 700

/-- Executable check for INV-02 antagonist conflict. -/
def hasAntagonistConflictBool (actions : Array Nat) : Bool :=
  ANTAGONIST_PAIR_INDICES.any (fun p => decide (actionAt actions p.1 ≥ 700) && decide (actionAt actions p.2 ≥ 700))

/-- Prop: at least one canonical joint action has weight ≥ 500 permille (INV-03). -/
def hasPrimaryAction (actions : Array Nat) : Prop :=
  ∃ i < ACTION_COUNT, actionAt actions i ≥ 500

/-- Prop: permille weight belongs to the quantized set `{0, 500, 1000}` (INV-12). -/
def validWeightPm (w : Nat) : Prop :=
  w = 0 ∨ w = 500 ∨ w = 1000

/-- Executable check for INV-12 quantized weights. -/
def validWeightPmBool (w : Nat) : Bool :=
  w == 0 || w == 500 || w == 1000

/-- Score-to-weight permille quantization (INV-12). -/
def quantizeWeightPm (scorePm : Nat) : Nat :=
  if scorePm ≥ 750 then 1000
  else if scorePm ≥ 420 then 500
  else 0

/-- Clamp `sfrBase10` to `[10, 100]` (INV-14). -/
def clampSfrBase (rawBase : Nat) : Nat :=
  max 10 (min 100 rawBase)

/-- Clamp `sfrLong10` to `[10, clampedBase]` (INV-14). -/
def clampSfrLong (clampedBase rawLong : Nat) : Nat :=
  max 10 (min clampedBase rawLong)

/-- Prop: every muscle ID in `ms` belongs to `ANATOMICAL_MUSCLES_V4` (INV-01). -/
def allKnownMuscles (ms : List MuscleEntry) : Prop :=
  ∀ m ∈ ms, m.id ∈ ANATOMICAL_MUSCLES_V4

/-- Prop: every muscle in `ms` has quantized weight aligned with its role (INV-12 & INV-13). -/
def allRoleWeightAligned (ms : List MuscleEntry) : Prop :=
  ∀ m ∈ ms, m.weightPm = m.role.expectedWeightPm ∧ validWeightPm m.weightPm

/-- Executable membership check in the 35-muscle closed dictionary. -/
def isKnownMuscle (id : String) : Bool :=
  ANATOMICAL_MUSCLES_V4.elem id

/-- Append `code` to `vs` if not already present (matches `push_unique` in Rust worker). -/
def pushUnique (vs : List String) (code : String) : List String :=
  if vs.elem code then vs else vs ++ [code]

/-- Remove all entries matching `id` from a muscle list. -/
def removeMuscle (id : String) : List MuscleEntry → List MuscleEntry
  | [] => []
  | m :: rest => if m.id == id then removeMuscle id rest else m :: removeMuscle id rest

/-- Insert `e` into a muscle list in ascending `id` order. -/
def insertSorted (e : MuscleEntry) : List MuscleEntry → List MuscleEntry
  | [] => [e]
  | m :: rest =>
    if e.id < m.id then e :: m :: rest
    else m :: insertSorted e rest

/-- Upsert `e` by `e.id`, maintaining unique IDs and ascending `id` sort order. -/
def upsertMuscle (ms : List MuscleEntry) (e : MuscleEntry) : List MuscleEntry :=
  insertSorted e (removeMuscle e.id ms)

/-- Lookup a muscle entry by `id`. -/
def findMuscle (ms : List MuscleEntry) (id : String) : Option MuscleEntry :=
  ms.find? (fun m => m.id == id)

/-- INV-01: Drop muscles outside `ANATOMICAL_MUSCLES_V4`, keeping valid entries in sorted unique map. -/
def applyKnownFilter (raw : List MuscleEntry) : List MuscleEntry × List String :=
  raw.foldl (fun (acc, vs) m =>
    if isKnownMuscle m.id then
      (upsertMuscle acc m, vs)
    else
      (acc, pushUnique vs "INV-01_UNKNOWN_MUSCLE_ID")
  ) ([], [])

/-- Helper predicate for INV-04: whether `rectus-femoris` violates Lombard's paradox inhibition. -/
def rfNeedsFix (ms : List MuscleEntry) : Bool :=
  match findMuscle ms "rectus-femoris" with
  | some rf => rf.role != .stabilizer || decide (rf.weightPm > 0)
  | none => false

/-- INV-04: Lombard's paradox — rectus-femoris inhibition under hip_extension ≥ 350 and knee_extension ≥ 500. -/
def applyLombard (inp : VerifyInput) (ms : List MuscleEntry) (vs : List String) :
    List MuscleEntry × Bool × List String :=
  if actionAt inp.actionsPm ACT_HIP_EXTENSION ≥ 350 &&
     actionAt inp.actionsPm ACT_KNEE_EXTENSION ≥ 500 then
    if rfNeedsFix ms || inp.hasRectusFemorisRegion then
      let rfEntry : MuscleEntry := {
        id := "rectus-femoris", role := .stabilizer, weightPm := 0, scorePm := 250
      }
      (upsertMuscle ms rfEntry, false, pushUnique vs "INV-04_BIARTICULAR_RF_INHIBITION")
    else
      (ms, inp.hasRectusFemorisRegion, vs)
  else
    (ms, inp.hasRectusFemorisRegion, vs)

/-- Helper predicate for INV-05: whether `gastrocnemius` violates active insufficiency. -/
def gastrocNeedsFix (ms : List MuscleEntry) : Bool :=
  match findMuscle ms "gastrocnemius" with
  | some g => g.role != .stabilizer || decide (g.weightPm > 0)
  | none => false

/-- Helper predicate for INV-05: whether `soleus` is missing or not primary. -/
def soleusNeedsFix (ms : List MuscleEntry) : Bool :=
  match findMuscle ms "soleus" with
  | some s => s.role != .primary
  | none => true

/-- INV-05: Gastrocnemius active insufficiency at ankle_plantarflexion ≥ 500 and kneeFlexionDeg ≥ 65. -/
def applyGastroc (inp : VerifyInput) (ms : List MuscleEntry) (vs : List String) :
    List MuscleEntry × Bool × Bool × List String :=
  if actionAt inp.actionsPm ACT_ANKLE_PLANTARFLEXION ≥ 500 && decide (inp.kneeFlexionDeg ≥ 65) then
    if gastrocNeedsFix ms || soleusNeedsFix ms || inp.hasGastrocRegion || !inp.hasSoleusRegion then
      let gastrocEntry : MuscleEntry := {
        id := "gastrocnemius", role := .stabilizer, weightPm := 0, scorePm := 150
      }
      let soleusEntry : MuscleEntry := {
        id := "soleus", role := .primary, weightPm := 1000, scorePm := 1000
      }
      let ms1 := upsertMuscle ms gastrocEntry
      let ms2 := upsertMuscle ms1 soleusEntry
      (ms2, false, true, pushUnique vs "INV-05_GASTROC_ACTIVE_INSUFFICIENCY")
    else
      (ms, inp.hasGastrocRegion, inp.hasSoleusRegion, vs)
  else
    (ms, inp.hasGastrocRegion, inp.hasSoleusRegion, vs)

/-- INV-06: Seated hamstring stretch consistency. -/
def applySeatedHam (inp : VerifyInput) (vs : List String) : Nat × List String :=
  if actionAt inp.actionsPm ACT_KNEE_FLEXION ≥ 700 &&
     decide (inp.hipFlexionDeg ≥ 60) &&
     (inp.rom != .shortened_partial) &&
     (inp.stretchScore < 3) then
    (3, pushUnique vs "INV-06_SEATED_HAM_STRETCH")
  else
    (inp.stretchScore, vs)

/-- INV-07: Overhead triceps long head specificity. -/
def applyTricepsOverhead (inp : VerifyInput) (vs : List String) : Nat × List String :=
  if actionAt inp.actionsPm ACT_ELBOW_EXTENSION ≥ 750 &&
     decide (inp.shoulderFlexionDeg ≥ 75) &&
     (inp.tricepsLongHeadRegionPm != 1000) then
    (1000, pushUnique vs "INV-07_TRICEPS_OVERHEAD_LONG_HEAD")
  else
    (inp.tricepsLongHeadRegionPm, vs)

/-- INV-08: Mandatory erector-spinae stabilization for free-standing torsoAngleDeg ≤ 55. -/
def applySpinalStab (inp : VerifyInput) (ms : List MuscleEntry) (vs : List String) :
    List MuscleEntry × List String :=
  if (inp.supportType == .free_standing) &&
     decide (inp.torsoAngleDeg ≤ 55) &&
     (findMuscle ms "erector-spinae").isNone then
    let esEntry : MuscleEntry := {
      id := "erector-spinae", role := .stabilizer, weightPm := 0, scorePm := 350
    }
    (upsertMuscle ms esEntry, pushUnique vs "INV-08_SPINAL_STABILIZATION_REQUIRED")
  else
    (ms, vs)

/-- INV-09: Axial load floor for free-standing barbell/trap-bar knee/hip extension. -/
def applyAxialFloor (inp : VerifyInput) (vs : List String) : Nat × List String :=
  if (inp.supportType == .free_standing) &&
     (inp.implement == .barbell || inp.implement == .trap_bar) &&
     (actionAt inp.actionsPm ACT_KNEE_EXTENSION ≥ 600 || actionAt inp.actionsPm ACT_HIP_EXTENSION ≥ 600) &&
     (inp.axialLoadPm < 1000) then
    let floor :=
      if actionAt inp.actionsPm ACT_KNEE_EXTENSION ≥ 800 || actionAt inp.actionsPm ACT_HIP_EXTENSION ≥ 800
      then 1500 else 1000
    (floor, pushUnique vs "INV-09_FREE_AXIAL_FLOOR")
  else
    (inp.axialLoadPm, vs)

/-- INV-10: Axial load cap for externally supported or machine-guided exercises. -/
def applyAxialCap (inp : VerifyInput) (axial : Nat) (vs : List String) : Nat × List String :=
  if (inp.supportType == .chest_or_back_supported || inp.supportType == .machine_guided) &&
     (axial > 500) then
    (150, pushUnique vs "INV-10_SUPPORTED_AXIAL_CAP")
  else
    (axial, vs)

/-- Pure per-entry weight normalization to `role.expectedWeightPm` (INV-12 & INV-13). -/
def normalizeMuscle (m : MuscleEntry) : MuscleEntry :=
  { m with weightPm := m.role.expectedWeightPm }

/-- INV-12 & INV-13: Quantize muscle weights to `{0, 500, 1000}` and align weight with role. -/
def normalizeMuscles : List MuscleEntry → List String → List MuscleEntry × List String
  | [], vs => ([], vs)
  | m :: rest, vs =>
    let invalidWeight := !validWeightPmBool m.weightPm
    let vs1 := if invalidWeight then pushUnique vs "INV-12_WEIGHT_QUANTIZATION" else vs
    let w1 := if invalidWeight then quantizeWeightPm m.scorePm else m.weightPm
    let expected := m.role.expectedWeightPm
    let vs2 := if w1 != expected then pushUnique vs1 "INV-13_ROLE_WEIGHT_MISMATCH" else vs1
    let (rest', vs3) := normalizeMuscles rest vs2
    (normalizeMuscle m :: rest', vs3)

/-- INV-14: Clamp SFR to `10 ≤ sfrLong10 ≤ sfrBase10 ≤ 100`. -/
def applySfrBounds (inp : VerifyInput) (vs : List String) : Nat × Nat × List String :=
  let clampedBase := clampSfrBase inp.rawSfrBase10
  let clampedLong := clampSfrLong clampedBase inp.rawSfrLong10
  if clampedBase != inp.rawSfrBase10 || clampedLong != inp.rawSfrLong10 then
    (clampedBase, clampedLong, pushUnique vs "INV-14_SFR_BOUNDS")
  else
    (inp.rawSfrBase10, inp.rawSfrLong10, vs)

/-- Count muscles assigned to the `primary` role. -/
def countPrimary (ms : List MuscleEntry) : Nat :=
  ms.countP (fun m => m.role == .primary)

/-- Hard-reject decision predicate combining INV-02, INV-03, INV-11, and INV-15. -/
def hasHardReject (inp : VerifyInput) (primaryCount : Nat) : Bool :=
  hasAntagonistConflictBool inp.actionsPm ||
  decide (maxAction inp.actionsPm < 500) ||
  !validAnglesBool inp ||
  (primaryCount == 0)

/-- INV-02, INV-03, INV-11 hard-reject violation checks applied before INV-04. -/
def applyHardPreChecks (inp : VerifyInput) (vs1 : List String) : List String :=
  let vs2 :=
    if hasAntagonistConflictBool inp.actionsPm then
      pushUnique vs1 "INV-02_ANTAGONIST_CONFLICT"
    else vs1
  let vs3 :=
    if maxAction inp.actionsPm < 500 then
      pushUnique vs2 "INV-03_EMPTY_KINEMATICS"
    else vs2
  if !validAnglesBool inp then
    pushUnique vs3 "INV-11_IMPOSSIBLE_ANGLES"
  else vs3

/--
Deterministic fixed-point specification of `BiomechanicalVerifier` covering all 15 invariants
(`INV-01 .. INV-15`) in the exact order and semantics of `BiomechanicalVerifier.ts` and
`worker/src/main.rs`.
-/
def verify (inp : VerifyInput) : VerifyOutput :=
  -- INV-01: Closed-world 35-muscle dictionary filter
  let (ms1, vs1) := applyKnownFilter inp.muscles
  -- INV-02, INV-03, INV-11: Antagonist conflict, non-empty kinematics, anatomical angle bounds
  let vs4 := applyHardPreChecks inp vs1
  -- INV-04: Lombard's paradox rectus-femoris inhibition
  let (ms5, hasRf, vs5) := applyLombard inp ms1 vs4
  -- INV-05: Gastrocnemius active insufficiency at kneeFlexionDeg ≥ 65
  let (ms6, hasGastroc, hasSoleus, vs6) := applyGastroc inp ms5 vs5
  -- INV-06: Seated hamstring stretch consistency
  let (stretch, vs7) := applySeatedHam inp vs6
  -- INV-07: Overhead triceps long head specificity
  let (tricepsLongPm, vs8) := applyTricepsOverhead inp vs7
  -- INV-08: Mandatory erector-spinae stabilization
  let (ms9, vs9) := applySpinalStab inp ms6 vs8
  -- INV-09: Free-standing barbell/trap-bar axial floor
  let (axial10, vs10) := applyAxialFloor inp vs9
  -- INV-10: Supported/machine-guided axial cap
  let (axial11, vs11) := applyAxialCap inp axial10 vs10
  -- INV-12 & INV-13: Weight quantization & role-weight alignment
  let (ms12, vs12) := normalizeMuscles ms9 vs11
  -- INV-14: SFR bounds and monotonicity
  let (sfrBase, sfrLong, vs13) := applySfrBounds inp vs12
  -- INV-15: Require at least one primary muscle (hard reject)
  let primaryCount := countPrimary ms12
  let vs14 :=
    if primaryCount == 0 then
      pushUnique vs13 "INV-15_NO_PRIMARY_MUSCLE"
    else vs13
  let hardReject := hasHardReject inp primaryCount
  let status : VerifyStatus :=
    if hardReject then .hard_reject_retry
    else if !vs14.isEmpty then .auto_corrected
    else .valid
  {
    passed := !hardReject
    status := status
    axialLoadPm := axial11
    stretchScore := stretch
    sfrBase10 := sfrBase
    sfrLong10 := sfrLong
    hasRectusFemorisRegion := hasRf
    hasGastrocRegion := hasGastroc
    hasSoleusRegion := hasSoleus
    tricepsLongHeadRegionPm := tricepsLongPm
    primaryCount := primaryCount
    violations := vs14
    correctedMuscles := ms12
  }

end TyagaVerifier
