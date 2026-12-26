namespace TyagaVerifier

/-!
# Periodization, Progression & Autoregulation Specification (DUP v2 + DDP + Detraining + WaveLoad + V2 TM)

Pure fixed-point executable specification using exact `Nat`/`Int` arithmetic (no `Float`, no `Int.ediv`,
no external dependencies) matching `tyaga-core` bit-for-bit across:
- DUP v2 staggered stimulus matrix & deload calendar scheduling
- `EquipmentStepPolicy` (including `assisted_bodyweight` duality, 35–50% ladder, physiological rep cap)
- `LaidV2Progression.upgradeAllowed`, `loadComparable`, `waveLoad` (`PW_45`), 5-state `restAdvice`
- `LaidDupPlan.adaptV2AuxSets` & `v2TmLiftDecision`
- `ProgressionEngine.evaluateTmUpdate` & `evaluateDetraining`
- Square-root-free `IntraSessionAutoregulator.classifyStatus` & Stop-Set safety
-/

/-- The 6 training slots of David Laid DUP. -/
inductive LaidDay where
  | legs1
  | push1
  | pull1
  | legs2
  | push2
  | pull2
  deriving DecidableEq, Repr

/-- Staggered stimulus types in DUP v2 (`H` = Hypertrophy, `M` = Moderate, `S` = Strength). -/
inductive LaidStimulus where
  | H
  | M
  | S
  deriving DecidableEq, Repr

/-- DUP v2 staggered stimulus matrix (`LAID_V2_STIMULUS`). -/
def v2Stimulus : LaidDay → Fin 3 → LaidStimulus
  | .legs1, ⟨0, _⟩ => .H
  | .legs1, ⟨1, _⟩ => .S
  | .legs1, ⟨2, _⟩ => .M
  | .push1, ⟨0, _⟩ => .S
  | .push1, ⟨1, _⟩ => .M
  | .push1, ⟨2, _⟩ => .H
  | .pull1, ⟨0, _⟩ => .S
  | .pull1, ⟨1, _⟩ => .H
  | .pull1, ⟨2, _⟩ => .M
  | .legs2, ⟨0, _⟩ => .M
  | .legs2, ⟨1, _⟩ => .H
  | .legs2, ⟨2, _⟩ => .S
  | .push2, ⟨0, _⟩ => .H
  | .push2, ⟨1, _⟩ => .S
  | .push2, ⟨2, _⟩ => .M
  | .pull2, ⟨0, _⟩ => .M
  | .pull2, ⟨1, _⟩ => .S
  | .pull2, ⟨2, _⟩ => .H

def LAID_WEEKS : Nat := 9

/-- Deduplicate a list of week indices so `deloadsBefore` never double-counts duplicates. -/
def dedupNat : List Nat → List Nat
  | [] => []
  | x :: xs => if xs.elem x then dedupNat xs else x :: dedupNat xs

def isDeloadWeek (deloads : List Nat) (raw : Nat) : Bool :=
  deloads.elem raw

def deloadsBefore (deloads : List Nat) (raw : Nat) : Nat :=
  (deloads.filter (fun w => decide (w < raw))).length

def weekPosition (deloads : List Nat) (raw : Nat) : Nat :=
  let ds := dedupNat deloads
  let before := deloadsBefore ds raw
  let eff :=
    if isDeloadWeek ds raw then
      if raw > before then raw - before - 1 else 0
    else
      raw - before
  min (LAID_WEEKS - 1) eff

def rawWeekScan (deloads : List Nat) (target : Nat) : Nat → Nat → Nat → Nat
  | 0, _, raw => raw
  | fuel + 1, passed, raw =>
    if isDeloadWeek deloads raw then
      rawWeekScan deloads target fuel passed (raw + 1)
    else if passed == target then
      raw
    else
      rawWeekScan deloads target fuel (passed + 1) (raw + 1)

/-- Calendar week index (0-based) starting `target` working week; works unconditionally even when `0 ∈ deloads`. -/
def rawWeekStart (deloads : List Nat) (target : Nat) : Nat :=
  let ds := dedupNat deloads
  if ds.isEmpty then target
  else rawWeekScan ds target (ds.length + target + 2) 0 0

/-- Fixed-point comparability check (`loadComparable` in `LaidV2Progression.ts`, weights in centigrams `kg * 100`). -/
def loadComparableBool
    (sameContext tmPresent isLoadableMode : Bool)
    (targetLoadCg actualLoadCg : Nat) : Bool :=
  if !sameContext then false
  else if actualLoadCg == targetLoadCg then true
  else if targetLoadCg == 0 && !tmPresent && actualLoadCg > 0 then isLoadableMode
  else
    let diff := if actualLoadCg ≥ targetLoadCg then actualLoadCg - targetLoadCg else targetLoadCg - actualLoadCg
    isLoadableMode && decide (targetLoadCg > 0) && decide (100 * diff ≤ 5 * targetLoadCg)

/-- Progression eligibility (`upgradeAllowed` in `LaidV2Progression.ts`, RIR in tenths `rir * 10`). -/
def upgradeAllowedBool
    (isNormalMode notSuppressed trustedRest comparable hasRir : Bool)
    (actualRirTenths targetRirTenths : Nat) : Bool :=
  let minRequired := max 10 (if targetRirTenths ≥ 5 then targetRirTenths - 5 else 0)
  isNormalMode && notSuppressed && trustedRest && comparable && hasRir &&
    decide (actualRirTenths ≥ minRequired)

/-- Load polarity for double progression (`assistedBw` increases difficulty by lowering assistance). -/
inductive LoadMode where
  | external
  | addedBw
  | assistedBw
  deriving DecidableEq, Repr

/-- Upgrade strategy produced by `EquipmentStepPolicy.classifyJumpCg`. -/
inductive StepStrategy where
  | direct
  | ladderFirstSet
  | intensifyOrSwap
  deriving DecidableEq, Repr

namespace StepStrategy

def toCode : StepStrategy → Nat
  | .direct => 0
  | .ladderFirstSet => 1
  | .intensifyOrSwap => 2

end StepStrategy

structure StepTierResult where
  relJumpPm : Nat
  repBonus : Nat
  effectiveRepMax : Nat
  maxJumpPm : Nat
  strategy : StepStrategy
  deriving DecidableEq, Repr

/-- Exact integer classification of equipment jump (`EquipmentStepPolicy.classifyJumpCg`). -/
def classifyJumpCg (deltaCg baselineCg baseRepMin baseRepMax repCap : Nat) : StepTierResult :=
  let cleanMin := max 1 baseRepMin
  let cleanMax := max cleanMin baseRepMax
  let cleanCap := max cleanMax repCap
  if deltaCg == 0 || baselineCg == 0 then
    { relJumpPm := 0, repBonus := 0, effectiveRepMax := cleanMax, maxJumpPm := 100, strategy := .direct }
  else
    let relJumpPm := (deltaCg * 1000) / baselineCg
    if deltaCg * 1000 ≤ 100 * baselineCg then
      { relJumpPm, repBonus := 0, effectiveRepMax := cleanMax, maxJumpPm := 100, strategy := .direct }
    else if deltaCg * 1000 ≤ 250 * baselineCg then
      let eff := min cleanCap (cleanMax + 2)
      { relJumpPm, repBonus := eff - cleanMax, effectiveRepMax := eff, maxJumpPm := 250, strategy := .direct }
    else if deltaCg * 1000 ≤ 500 * baselineCg then
      let numer := (baselineCg + deltaCg) * (30 + cleanMin + 1)
      let ceilRatio := (numer + baselineCg - 1) / baselineCg
      let analytical := if ceilRatio > 32 then ceilRatio - 32 else cleanMax
      let needed := max (cleanMax + 4) analytical
      if needed ≤ cleanCap then
        let strat : StepStrategy :=
          if deltaCg * 1000 ≤ 350 * baselineCg then .direct else .ladderFirstSet
        { relJumpPm, repBonus := needed - cleanMax, effectiveRepMax := needed, maxJumpPm := 500, strategy := strat }
      else
        { relJumpPm, repBonus := cleanCap - cleanMax, effectiveRepMax := cleanCap, maxJumpPm := 100, strategy := .intensifyOrSwap }
    else
      { relJumpPm, repBonus := cleanCap - cleanMax, effectiveRepMax := cleanCap, maxJumpPm := 100, strategy := .intensifyOrSwap }

def isHarderStep (mode : LoadMode) (prevLoadCg candidateLoadCg : Nat) : Bool :=
  match mode with
  | .assistedBw => decide (candidateLoadCg < prevLoadCg)
  | _ => decide (candidateLoadCg > prevLoadCg)

/-- Non-wave double progression target adapter matching `LaidDupPlan.adaptV2AuxSets` (with `LoadMode`, `repCap`, and ladder). -/
def adaptAuxSetTarget
    (loadMode : LoadMode)
    (repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount : Nat)
    (allowProgress upgradeAllowed hasExplicitRir : Bool)
    (actualRirTenths : Nat)
    (notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex : Bool) :
    Nat × Nat × Nat :=
  let cleanCap := max baseRepMax repCap
  let tier := classifyJumpCg deltaCg baselineCg repMin baseRepMax cleanCap
  let effRepMax := min cleanCap (baseRepMax + tier.repBonus)
  let canJump :=
    tier.strategy != .intensifyOrSwap &&
      isHarderStep loadMode prevLoadCg nextStepLoadCg &&
      decide (baselineCg > 0) &&
      decide (deltaCg * 1000 ≤ tier.maxJumpPm * baselineCg)
  let earlyFailure :=
    isEarlyIndex && decide (prevReps < repMin) && hasExplicitRir &&
      decide (actualRirTenths == 0) && trustedRest && comparable
  if groupReady && allowProgress && upgradeAllowed && decide (prevReps ≥ effRepMax) then
    if tier.strategy == .ladderFirstSet && decide (workingCount > 1) then
      if setIndex == 0 && canJump then
        (nextStepLoadCg, repMin, effRepMax)
      else
        let kept := min cleanCap (max repMin prevReps)
        (prevLoadCg, kept, max effRepMax kept)
    else if canJump then
      (nextStepLoadCg, repMin, baseRepMax)
    else
      let nextReps := max repMin (min cleanCap (max effRepMax prevReps))
      (prevLoadCg, nextReps, max effRepMax nextReps)
  else if earlyFailure then
    (lowerLoadCg, repMin, effRepMax)
  else if allowProgress && upgradeAllowed && decide (prevReps < effRepMax) then
    let nextReps := min effRepMax (max repMin (prevReps + 1))
    (prevLoadCg, nextReps, effRepMax)
  else if allowProgress && decide (prevReps ≥ repMin) && hasExplicitRir &&
          decide (actualRirTenths ≥ 10) && notSuppressed && notShortRest then
    let keptReps := min cleanCap (max repMin prevReps)
    (prevLoadCg, keptReps, max effRepMax keptReps)
  else
    let clampedReps := max repMin (min effRepMax prevReps)
    (prevLoadCg, clampedReps, effRepMax)

/-- Piecewise-rational `PW_45` factor in tenths of reps (`r10 = reps * 10`), continuous at `r10 = 100` (`1200`). -/
def pw45Factor10 (r10 : Nat) : Nat :=
  if r10 ≤ 100 then 900 + 3 * r10 else 1000 + 2 * r10

/-- Clamp rational ratio `num / den` into `[18/25, 5/4]` (`[0.72, 1.25]`) via exact integer cross-multiplication. -/
def clampWaveRatio (num den : Nat) : Nat × Nat :=
  if 25 * num < 18 * den then (18, 25)
  else if 4 * num > 5 * den then (5, 4)
  else (num, den)

/-- Exact integer floor snap of `prevCg * num / den` to `step` while staying inside `[18/25, num/den]`. -/
def waveLoadSnap (prevCg num den step minLoadCg : Nat) : Nat :=
  let k := (prevCg * num) / (den * step)
  let floorCg := k * step
  let minBounded := if minLoadCg > 0 && floorCg < minLoadCg then minLoadCg else floorCg
  if minBounded * den ≤ prevCg * num && 25 * minBounded ≥ 18 * prevCg then
    minBounded
  else if 25 * floorCg ≥ 18 * prevCg && floorCg * den ≤ prevCg * num then
    floorCg
  else
    prevCg

/-- Exact integer `waveLoad` specification (`LaidV2Progression.waveLoadIntegerCg`, pure `Nat`, zero float drift). -/
def waveLoadSpec (prevCg prevReps rir10 targetReps targetRir10 stepCg minLoadCg : Nat) : Nat × Nat × Nat :=
  let step := max 1 stepCg
  let reserve10 := min rir10 40
  let effPrev10 := min 220 (prevReps * 10 + reserve10)
  let effTarg10 := max 10 (targetReps * 10 + targetRir10)
  let rawNum := pw45Factor10 effPrev10
  let den := pw45Factor10 effTarg10
  let num := if rir10 == 0 && rawNum > den then den else rawNum
  let ratio := clampWaveRatio num den
  (ratio.1, ratio.2, waveLoadSnap prevCg ratio.1 ratio.2 step minLoadCg)

/-- 5-state rest classification for `LaidV2Progression.restAdvice`. -/
inductive RestState where
  | firstSet
  | normal
  | short
  | long
  | unknown
  deriving DecidableEq, Repr

/-- Whether `restAdvice` permits an actionable automatic weight-increase button on the next set. -/
def restAdviceAllowsAutoIncrease
    (state : RestState) (isPercentLift : Bool) (rir10 jumpDeltaCg baselineCg : Nat) : Bool :=
  if isPercentLift then false
  else
    match state with
    | .firstSet | .normal =>
      decide (rir10 ≥ 20) && decide (baselineCg > 0) && decide (jumpDeltaCg > 0) &&
        decide (jumpDeltaCg * 1000 ≤ 150 * baselineCg)
    | .short | .long | .unknown => false

inductive TmStatus where
  | hold
  | pending_increase
  | increased
  | pending_decrease
  | decreased
  deriving DecidableEq, Repr

namespace TmStatus

def toCode : TmStatus → Nat
  | .hold => 0
  | .pending_increase => 1
  | .increased => 2
  | .pending_decrease => 3
  | .decreased => 4

end TmStatus

structure TmUpdateOutput where
  status : TmStatus
  changePctBp : Int
  newPosStreak : Nat
  newNegStreak : Nat
  deriving DecidableEq, Repr

/-- Deterministic TM update hysteresis (`ProgressionEngine.evaluateTmUpdate`, `pDelta100 = pDelta * 100`). -/
def evaluateTmUpdateSpec
    (pDelta100 : Int) (posStreak negStreak : Nat) (isCycleEndTest : Bool) : TmUpdateOutput :=
  if pDelta100 ≥ 150 then
    let desiredBp : Int := if pDelta100 ≥ 300 then 250 else 125
    let nextPos := posStreak + 1
    if isCycleEndTest || nextPos ≥ 2 then
      { status := .increased, changePctBp := desiredBp, newPosStreak := 0, newNegStreak := 0 }
    else
      { status := .pending_increase, changePctBp := 0, newPosStreak := nextPos, newNegStreak := 0 }
  else if pDelta100 < -250 then
    { status := .decreased, changePctBp := -250, newPosStreak := 0, newNegStreak := 0 }
  else if pDelta100 < -100 then
    let nextNeg := negStreak + 1
    if nextNeg ≥ 2 then
      { status := .decreased, changePctBp := -250, newPosStreak := 0, newNegStreak := 0 }
    else
      { status := .pending_decrease, changePctBp := 0, newPosStreak := 0, newNegStreak := nextNeg }
  else
    { status := .hold, changePctBp := 0, newPosStreak := 0, newNegStreak := 0 }

/-- Direction of a confirmed 2-session signal pair in `LaidDupPlan.v2TmChanges`. -/
inductive ConfirmedDir where
  | none
  | up
  | down
  deriving DecidableEq, Repr

/-- Decision outcome of `LaidDupPlan.v2TmLiftDecision`. -/
inductive V2TmStatus where
  | unchanged
  | increased
  | decreased
  deriving DecidableEq, Repr

namespace V2TmStatus

def toCode : V2TmStatus → Nat
  | .unchanged => 0
  | .increased => 1
  | .decreased => 2

end V2TmStatus

def MAX_TM_HALF_KG : Nat := 1000 -- 500 kg * 2

/-- Pure integer state machine for per-lift DUP v2 TM updates (`LaidDupPlan.v2TmLiftDecision`, pure `Nat` division). -/
def v2TmLiftDecisionSpec
    (fromWeek : Nat)
    (inDeload hasOldStage : Bool)
    (oldStageHalfKg : Nat)
    (hasPreviousPair : Bool)
    (resetWeek : Int)
    (jointGuardBlocked fatigueBlocked : Bool)
    (confirmedDir : ConfirmedDir)
    (needsConfirmation automatic deficit : Bool)
    (minGainBp minDelta100 : Int)
    (currentTmHalfKg maxJumpBp : Nat)
    (peakJumpBlocked : Bool) : V2TmStatus × Nat :=
  let cur := max 2 currentTmHalfKg
  if jointGuardBlocked then (.unchanged, cur)
  else if inDeload && !hasOldStage then (.unchanged, cur)
  else if resetWeek ≥ (fromWeek : Int) then (.unchanged, cur)
  else
    match confirmedDir with
    | .none => (.unchanged, cur)
    | .up =>
      if automatic && needsConfirmation && !(hasPreviousPair && hasOldStage && decide (oldStageHalfKg > cur)) then
        (.unchanged, cur)
      else if !hasPreviousPair && (fatigueBlocked || (deficit && decide (minGainBp < 300))) then
        (.unchanged, cur)
      else
        let large := !deficit && (fromWeek != 6) && decide (minDelta100 ≥ 300)
        let baseBp := if large then 250 else 125
        let cappedBp := if maxJumpBp > 0 then min baseBp maxJumpBp else baseBp
        let strictCap := deficit || (fromWeek == 6) || decide (maxJumpBp > 0)
        let numer := cur * (10000 + cappedBp)
        let roundedHalf := if strictCap then numer / 10000 else (numer + 5000) / 10000
        let ceilingHalf :=
          if hasPreviousPair && hasOldStage && oldStageHalfKg > cur then
            min MAX_TM_HALF_KG oldStageHalfKg
          else
            MAX_TM_HALF_KG
        let nextHalf := max 2 (min ceilingHalf roundedHalf)
        if nextHalf == cur then (.unchanged, cur)
        else if fromWeek == 6 && peakJumpBlocked then (.unchanged, cur)
        else (.increased, nextHalf)
    | .down =>
      let numer := cur * 9750
      let roundedHalf := (numer + 5000) / 10000
      let nextHalf := max 2 (min MAX_TM_HALF_KG roundedHalf)
      if nextHalf == cur then (.unchanged, cur)
      else (.decreased, nextHalf)

structure DetrainingOutput where
  active : Bool
  weightMultPm : Nat
  volMultPm : Nat
  rirFloor : Nat
  rampSessions : Nat
  deriving DecidableEq, Repr

/-- Return-to-load detraining schedule (`ProgressionEngine.evaluateDetraining`). -/
def evaluateDetrainingSpec (gapDays : Nat) : DetrainingOutput :=
  if gapDays < 7 then
    { active := false, weightMultPm := 1000, volMultPm := 1000, rirFloor := 0, rampSessions := 0 }
  else if gapDays ≤ 13 then
    { active := true, weightMultPm := 950, volMultPm := 800, rirFloor := 2, rampSessions := 1 }
  else if gapDays ≤ 27 then
    { active := true, weightMultPm := 850, volMultPm := 650, rirFloor := 3, rampSessions := 2 }
  else if gapDays ≤ 55 then
    { active := true, weightMultPm := 750, volMultPm := 500, rirFloor := 3, rampSessions := 3 }
  else
    { active := true, weightMultPm := 650, volMultPm := 500, rirFloor := 4, rampSessions := 4 }

inductive IntraStatus where
  | deadzone
  | high_performance
  | fatigued
  | severe_drop
  deriving DecidableEq, Repr

namespace IntraStatus

def toCode : IntraStatus → Nat
  | .deadzone => 0
  | .high_performance => 1
  | .fatigued => 2
  | .severe_drop => 3

end IntraStatus

/-- Square-root-free intra-session autoregulation status & Stop-Set safety (`IntraSessionAutoregulator.classifyStatus`). -/
def intraStatusAndStopSet
    (remainingSets targetReps : Nat)
    (dev100 : Int) : IntraStatus × Bool × Bool :=
  if remainingSets == 0 then
    (.deadzone, false, false)
  else
    let scaleNum := max 10 targetReps
    let absDev := dev100.natAbs
    let lhs := 10 * absDev * absDev
    let highCutSq := 250 * 250 * scaleNum
    let lowCutSq := 100 * 100 * scaleNum
    if dev100 ≥ 0 then
      if lhs ≥ highCutSq then (.high_performance, true, false)
      else (.deadzone, false, false)
    else if lhs ≤ lowCutSq then
      (.deadzone, false, false)
    else if lhs ≥ highCutSq then
      (.severe_drop, true, decide (remainingSets ≥ 2))
    else
      (.fatigued, true, false)

/-- Rest classes modeled in `IntraSessionAutoregulator.evaluateV3` (`tyaga-core v3`). -/
inductive V3RestClass where
  | firstSet
  | normal
  | short
  | extended
  | superLong
  | coldGap
  | unknown
  deriving DecidableEq, Repr

/-- Whether `evaluateV3` allows reducing working load on the remaining sets. -/
def v3IntraAllowsLoadDrop
    (rc : V3RestClass) (setNumber : Nat) (isCircuit : Bool)
    (isMixedSevere : Bool) (consecutiveFatigueDrops : Nat) : Bool :=
  match rc with
  | .coldGap => false
  | .unknown => decide (setNumber ≤ 1)
  | .short =>
    if decide (setNumber ≥ 2) && !isCircuit then
      isMixedSevere && decide (consecutiveFatigueDrops ≥ 1)
    else
      true
  | .firstSet | .normal | .extended | .superLong => true

/-- Whether `evaluateV3` allows firing Stop-Set (`dropLastSet`) on the remaining sets. -/
def v3IntraAllowsStopSet
    (rc : V3RestClass) (setNumber remainingSets : Nat) (isCircuit : Bool) : Bool :=
  if decide (remainingSets < 2) then false
  else match rc with
  | .coldGap => false
  | .unknown => decide (setNumber ≤ 1)
  | .short => !(decide (setNumber ≥ 2) && !isCircuit)
  | .firstSet | .normal | .extended | .superLong => true

/-- Whether `evaluateV3` allows suggesting an intra-session weight increase (`high_performance`). -/
def v3IntraAllowsLoadIncrease
    (rc : V3RestClass) (setNumber : Nat) (hasJointPain : Bool) : Bool :=
  if hasJointPain then false
  else match rc with
  | .firstSet | .normal => true
  | .short | .unknown => decide (setNumber ≤ 1)
  | .extended | .superLong | .coldGap => false

/-- Priority levels of `ConflictArbiter` (`P0 > P1 > P2 > P3 > P4`). -/
inductive ArbiterPriority where
  | P0 | P1 | P2 | P3 | P4
  deriving DecidableEq, Repr

def ArbiterPriority.rank : ArbiterPriority → Nat
  | .P0 => 0
  | .P1 => 1
  | .P2 => 2
  | .P3 => 3
  | .P4 => 4

/-- Confidence gating (`confidencePct < 45` suppressed unless critical safety `P0`). -/
def arbiterEligible (p : ArbiterPriority) (confidencePct : Nat) : Bool :=
  p == .P0 || decide (confidencePct ≥ 45)

/-- Strict lexicographic ordering: priority tier first, then confidence descending. -/
def arbiterHigherPriority (a b : ArbiterPriority) (confA confB : Nat) : Bool :=
  if a.rank < b.rank then true
  else if a.rank > b.rank then false
  else decide (confA ≥ confB)

end TyagaVerifier
