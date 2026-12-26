import TyagaVerifier

open TyagaVerifier

namespace OracleWire

private def isAsciiDigit (c : Char) : Bool :=
  '0' ≤ c && c ≤ '9'

private def isValidMuscleIdChar (c : Char) : Bool :=
  ('a' ≤ c && c ≤ 'z') || isAsciiDigit c || c == '_' || c == '-'

private def isValidMuscleId (id : String) : Bool :=
  !id.isEmpty && id.length ≤ 64 && id.toList.all isValidMuscleIdChar

private def parseNatRange (s : String) (fieldIdx : Nat) (lo hi : Nat) : Except String Nat := do
  if s.isEmpty || !s.toList.all isAsciiDigit then
    throw s!"field {fieldIdx} must be unsigned decimal digits"
  match s.toNat? with
  | none => throw s!"field {fieldIdx} failed to parse as Nat"
  | some v =>
    if v < lo || v > hi then
      throw s!"field {fieldIdx} out of range [{lo}, {hi}]: {v}"
    pure v

private def parseSignedIntRange (s : String) (fieldIdx : Nat) (lo hi : Int) : Except String Int := do
  if s.isEmpty || s == "-0" then
    throw s!"field {fieldIdx} must be a canonical signed integer"
  let digits := if s.startsWith "-" then (s.drop 1).toString else s
  if digits.isEmpty || !digits.toList.all isAsciiDigit then
    throw s!"field {fieldIdx} must be a canonical signed integer"
  match s.toInt? with
  | none => throw s!"field {fieldIdx} failed to parse as Int"
  | some v =>
    if v < lo || v > hi then
      throw s!"field {fieldIdx} out of range [{lo}, {hi}]: {v}"
    pure v

private def parseBit (s : String) (fieldIdx : Nat) : Except String Bool :=
  match s with
  | "0" => pure false
  | "1" => pure true
  | _ => throw s!"field {fieldIdx} must be 0 or 1"

private def parseMuscles (raw : String) : Except String (List MuscleEntry) := do
  if raw == "-" then
    pure []
  else
    if raw.isEmpty then
      throw "field 38 must be '-' or comma-separated muscles"
    let entries := raw.splitOn ","
    if entries.length > 64 then
      throw "field 38 exceeds max 64 muscles"
    let mut result : List MuscleEntry := []
    let mut seen : List String := []
    for entry in entries do
      let parts := entry.splitOn ":"
      match parts with
      | [id, roleStr, weightStr, scoreStr] =>
        if !isValidMuscleId id then
          throw s!"field 38 has invalid muscle id: {id}"
        if seen.elem id then
          throw s!"field 38 has duplicate muscle id: {id}"
        seen := id :: seen
        let roleCode ← parseNatRange roleStr 38 0 2
        let role ← match MuscleRole.ofCode? roleCode with
          | some r => pure r
          | none => throw s!"invalid role code: {roleCode}"
        let weightPm ← parseNatRange weightStr 38 0 2000
        let scorePm ← parseNatRange scoreStr 38 0 1000
        result := result ++ [{ id, role, weightPm, scorePm }]
      | _ => throw s!"field 38 muscle entry must have 4 colon-separated parts: {entry}"
    pure result

private def parseRequestV2 (line : String) : Except String VerifyInput := do
  if !line.endsWith "\n" then
    throw "record must end with newline"
  let body := (line.dropEnd 1).toString
  if body.toList.any (fun c => c == '\n' || c == '\r') then
    throw "multiple records or invalid line ending"
  let fields := (body.splitOn "\t").toArray
  if fields.size != 39 || fields[0]! != "V2" then
    throw s!"expected V2 plus exactly 38 fields, got {fields.size}"
  let benchAngleDeg ← parseSignedIntRange fields[1]! 1 (-360) 360
  let shoulderPlaneDeg ← parseSignedIntRange fields[2]! 2 (-360) 360
  let torsoAngleDeg ← parseSignedIntRange fields[3]! 3 (-360) 360
  let shoulderFlexionDeg ← parseSignedIntRange fields[4]! 4 (-360) 360
  let hipFlexionDeg ← parseSignedIntRange fields[5]! 5 (-360) 360
  let kneeFlexionDeg ← parseSignedIntRange fields[6]! 6 (-360) 360
  let supportCode ← parseNatRange fields[7]! 7 0 4
  let supportType ← match SupportType.ofCode? supportCode with
    | some s => pure s
    | none => throw s!"invalid supportType: {supportCode}"
  let implCode ← parseNatRange fields[8]! 8 0 7
  let implement ← match ImplementType.ofCode? implCode with
    | some i => pure i
    | none => throw s!"invalid implement: {implCode}"
  let romCode ← parseNatRange fields[9]! 9 0 2
  let rom ← match RomMode.ofCode? romCode with
    | some r => pure r
    | none => throw s!"invalid rom: {romCode}"
  let axialLoadPm ← parseNatRange fields[10]! 10 0 2000
  let stretchScore ← parseNatRange fields[11]! 11 1 3
  let rawSfrBase10 ← parseNatRange fields[12]! 12 0 255
  let rawSfrLong10 ← parseNatRange fields[13]! 13 0 255
  let hasRectusFemorisRegion ← parseBit fields[14]! 14
  let hasGastrocRegion ← parseBit fields[15]! 15
  let hasSoleusRegion ← parseBit fields[16]! 16
  let tricepsLongHeadRegionPm ← parseNatRange fields[17]! 17 0 1000
  if tricepsLongHeadRegionPm != 0 && tricepsLongHeadRegionPm != 500 && tricepsLongHeadRegionPm != 1000 then
    throw "field 17 must be 0, 500, or 1000"
  let mut actions : Array Nat := Array.mkEmpty ACTION_COUNT
  for idx in [:ACTION_COUNT] do
    let fieldIdx := 18 + idx
    let v ← parseNatRange fields[fieldIdx]! fieldIdx 0 1000
    actions := actions.push v
  let muscles ← parseMuscles fields[38]!
  pure {
    benchAngleDeg
    shoulderPlaneDeg
    torsoAngleDeg
    shoulderFlexionDeg
    hipFlexionDeg
    kneeFlexionDeg
    supportType
    implement
    rom
    axialLoadPm
    stretchScore
    rawSfrBase10
    rawSfrLong10
    hasRectusFemorisRegion
    hasGastrocRegion
    hasSoleusRegion
    tricepsLongHeadRegionPm
    actionsPm := actions
    muscles
  }

private def boolBit (b : Bool) : String :=
  if b then "1" else "0"

private def serializeResponseV2 (out : VerifyOutput) : String :=
  let violationsField :=
    if out.violations.isEmpty then "-"
    else String.intercalate "," out.violations
  let musclesField :=
    if out.correctedMuscles.isEmpty then "-"
    else String.intercalate "," (out.correctedMuscles.map fun m =>
      s!"{m.id}:{m.role.toCode}:{m.weightPm}")
  String.intercalate "\t" [
    "V2",
    boolBit out.passed,
    toString out.status.toCode,
    toString out.axialLoadPm,
    toString out.stretchScore,
    toString out.sfrBase10,
    toString out.sfrLong10,
    boolBit out.hasRectusFemorisRegion,
    boolBit out.hasGastrocRegion,
    boolBit out.hasSoleusRegion,
    toString out.tricepsLongHeadRegionPm,
    toString out.primaryCount,
    violationsField,
    musclesField
  ] ++ "\n"

private def parseDeloadsCsv (raw : String) : Except String (List Nat) := do
  if raw == "-" then
    pure []
  else
    let parts := raw.splitOn ","
    if parts.length > 3 then
      throw "deloads list exceeds max 3 entries"
    let mut out : List Nat := []
    for p in parts do
      let w ← parseNatRange p 2 0 12
      out := out ++ [w]
    pure out

private def parseLaidDay (s : String) : Except String LaidDay := do
  let code ← parseNatRange s 2 0 5
  match code with
  | 0 => pure .legs1
  | 1 => pure .push1
  | 2 => pure .pull1
  | 3 => pure .legs2
  | 4 => pure .push2
  | 5 => pure .pull2
  | _ => throw s!"invalid LaidDay code: {code}"

private def stimulusChar : LaidStimulus → String
  | .H => "H"
  | .M => "M"
  | .S => "S"

private def parseLoadMode (s : String) (idx : Nat) : Except String LoadMode := do
  let code ← parseNatRange s idx 0 2
  match code with
  | 0 => pure .external
  | 1 => pure .addedBw
  | 2 => pure .assistedBw
  | _ => throw s!"invalid LoadMode code at field {idx}: {code}"

private def parseRestState (s : String) (idx : Nat) : Except String RestState := do
  let code ← parseNatRange s idx 0 4
  match code with
  | 0 => pure .firstSet
  | 1 => pure .normal
  | 2 => pure .short
  | 3 => pure .long
  | 4 => pure .unknown
  | _ => throw s!"invalid RestState code at field {idx}: {code}"

private def parseConfirmedDir (s : String) (idx : Nat) : Except String ConfirmedDir := do
  let code ← parseNatRange s idx 0 2
  match code with
  | 0 => pure .none
  | 1 => pure .up
  | 2 => pure .down
  | _ => throw s!"invalid ConfirmedDir code at field {idx}: {code}"

private def parseV3RestClass (s : String) (idx : Nat) : Except String V3RestClass := do
  let code ← parseNatRange s idx 0 6
  match code with
  | 0 => pure .firstSet
  | 1 => pure .normal
  | 2 => pure .short
  | 3 => pure .extended
  | 4 => pure .superLong
  | 5 => pure .coldGap
  | 6 => pure .unknown
  | _ => throw s!"invalid V3RestClass code at field {idx}: {code}"

private def parseArbiterPriority (s : String) (idx : Nat) : Except String ArbiterPriority := do
  let code ← parseNatRange s idx 0 4
  match code with
  | 0 => pure .P0
  | 1 => pure .P1
  | 2 => pure .P2
  | 3 => pure .P3
  | 4 => pure .P4
  | _ => throw s!"invalid ArbiterPriority code at field {idx}: {code}"

private def handleRequestP1 (fields : Array String) : Except String String := do
  if fields.size < 2 then
    throw "expected P1 subcommand"
  match fields[1]! with
  | "stimulus" =>
    if fields.size != 4 then throw s!"expected 4 fields for P1 stimulus, got {fields.size}"
    let day ← parseLaidDay fields[2]!
    let inWave ← parseNatRange fields[3]! 3 0 2
    if h : inWave < 3 then
      let w : Fin 3 := ⟨inWave, h⟩
      pure s!"P1\t{stimulusChar (v2Stimulus day w)}\n"
    else
      throw s!"invalid inWave: {inWave}"
  | "schedule" =>
    if fields.size != 4 then throw s!"expected 4 fields for P1 schedule, got {fields.size}"
    let deloads ← parseDeloadsCsv fields[2]!
    let week ← parseNatRange fields[3]! 3 0 20
    let isDel := isDeloadWeek deloads week
    let pos := weekPosition deloads week
    let startRaw := rawWeekStart deloads week
    pure s!"P1\t{boolBit isDel}\t{pos}\t{startRaw}\n"
  | "upgrade" =>
    if fields.size != 13 then throw s!"expected 13 fields for P1 upgrade, got {fields.size}"
    let isNormal ← parseBit fields[2]! 2
    let notSupp ← parseBit fields[3]! 3
    let trustedRest ← parseBit fields[4]! 4
    let sameCtx ← parseBit fields[5]! 5
    let tmPresent ← parseBit fields[6]! 6
    let isLoadable ← parseBit fields[7]! 7
    let hasRir ← parseBit fields[8]! 8
    let targetLoadCg ← parseNatRange fields[9]! 9 0 1000000
    let actualLoadCg ← parseNatRange fields[10]! 10 0 1000000
    let actualRirTenths ← parseNatRange fields[11]! 11 0 200
    let targetRirTenths ← parseNatRange fields[12]! 12 0 200
    let comp := loadComparableBool sameCtx tmPresent isLoadable targetLoadCg actualLoadCg
    let upg := upgradeAllowedBool isNormal notSupp trustedRest comp hasRir actualRirTenths targetRirTenths
    pure s!"P1\t{boolBit comp}\t{boolBit upg}\n"
  | "step_policy" =>
    if fields.size != 7 then throw s!"expected 7 fields for P1 step_policy, got {fields.size}"
    let deltaCg ← parseNatRange fields[2]! 2 0 1000000
    let baselineCg ← parseNatRange fields[3]! 3 0 1000000
    let baseRepMin ← parseNatRange fields[4]! 4 1 200
    let baseRepMax ← parseNatRange fields[5]! 5 1 200
    let repCap ← parseNatRange fields[6]! 6 1 200
    let out := classifyJumpCg deltaCg baselineCg baseRepMin baseRepMax repCap
    pure s!"P1\t{out.relJumpPm}\t{out.repBonus}\t{out.effectiveRepMax}\t{out.maxJumpPm}\t{out.strategy.toCode}\n"
  | "adapt" =>
    if fields.size != 24 then throw s!"expected 24 fields for P1 adapt, got {fields.size}"
    let loadMode ← parseLoadMode fields[2]! 2
    let repMin ← parseNatRange fields[3]! 3 1 200
    let baseRepMax ← parseNatRange fields[4]! 4 1 200
    let repCap ← parseNatRange fields[5]! 5 1 200
    let prevReps ← parseNatRange fields[6]! 6 0 200
    let prevLoadCg ← parseNatRange fields[7]! 7 0 1000000
    let nextStepLoadCg ← parseNatRange fields[8]! 8 0 1000000
    let deltaCg ← parseNatRange fields[9]! 9 0 1000000
    let baselineCg ← parseNatRange fields[10]! 10 0 1000000
    let lowerLoadCg ← parseNatRange fields[11]! 11 0 1000000
    let setIndex ← parseNatRange fields[12]! 12 0 50
    let workingCount ← parseNatRange fields[13]! 13 1 50
    let allowProgress ← parseBit fields[14]! 14
    let upgradeAllowed ← parseBit fields[15]! 15
    let hasExplicitRir ← parseBit fields[16]! 16
    let actualRirTenths ← parseNatRange fields[17]! 17 0 200
    let notSuppressed ← parseBit fields[18]! 18
    let notShortRest ← parseBit fields[19]! 19
    let trustedRest ← parseBit fields[20]! 20
    let comparable ← parseBit fields[21]! 21
    let groupReady ← parseBit fields[22]! 22
    let isEarlyIndex ← parseBit fields[23]! 23
    let (outLoadCg, outReps, outRepMax) :=
      adaptAuxSetTarget loadMode repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg
        lowerLoadCg setIndex workingCount
        allowProgress upgradeAllowed hasExplicitRir actualRirTenths
        notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex
    pure s!"P1\t{outLoadCg}\t{outReps}\t{outRepMax}\n"
  | "wave" =>
    if fields.size != 9 then throw s!"expected 9 fields for P1 wave, got {fields.size}"
    let prevCg ← parseNatRange fields[2]! 2 0 1000000
    let prevReps ← parseNatRange fields[3]! 3 0 200
    let rir10 ← parseNatRange fields[4]! 4 0 200
    let targetReps ← parseNatRange fields[5]! 5 0 200
    let targetRir10 ← parseNatRange fields[6]! 6 0 200
    let stepCg ← parseNatRange fields[7]! 7 1 100000
    let minLoadCg ← parseNatRange fields[8]! 8 0 1000000
    let (clampedNum, clampedDen, snappedCg) :=
      waveLoadSpec prevCg prevReps rir10 targetReps targetRir10 stepCg minLoadCg
    pure s!"P1\t{clampedNum}\t{clampedDen}\t{snappedCg}\n"
  | "rest" =>
    if fields.size != 7 then throw s!"expected 7 fields for P1 rest, got {fields.size}"
    let state ← parseRestState fields[2]! 2
    let isPercent ← parseBit fields[3]! 3
    let rir10 ← parseNatRange fields[4]! 4 0 200
    let jumpDeltaCg ← parseNatRange fields[5]! 5 0 1000000
    let baselineCg ← parseNatRange fields[6]! 6 0 1000000
    let allowed := restAdviceAllowsAutoIncrease state isPercent rir10 jumpDeltaCg baselineCg
    pure s!"P1\t{boolBit allowed}\n"
  | "tm" =>
    if fields.size != 6 then throw s!"expected 6 fields for P1 tm, got {fields.size}"
    let pDelta100 ← parseSignedIntRange fields[2]! 2 (-10000) 10000
    let posStreak ← parseNatRange fields[3]! 3 0 100
    let negStreak ← parseNatRange fields[4]! 4 0 100
    let isCycleEndTest ← parseBit fields[5]! 5
    let out := evaluateTmUpdateSpec pDelta100 posStreak negStreak isCycleEndTest
    pure s!"P1\t{out.status.toCode}\t{out.changePctBp}\t{out.newPosStreak}\t{out.newNegStreak}\n"
  | "v2tm" =>
    if fields.size != 19 then throw s!"expected 19 fields for P1 v2tm, got {fields.size}"
    let fromWeek ← parseNatRange fields[2]! 2 0 20
    let inDeload ← parseBit fields[3]! 3
    let hasOldStage ← parseBit fields[4]! 4
    let oldStageHalfKg ← parseNatRange fields[5]! 5 0 2000
    let hasPreviousPair ← parseBit fields[6]! 6
    let resetWeek ← parseSignedIntRange fields[7]! 7 (-1) 20
    let jointGuardBlocked ← parseBit fields[8]! 8
    let fatigueBlocked ← parseBit fields[9]! 9
    let confirmedDir ← parseConfirmedDir fields[10]! 10
    let needsConfirmation ← parseBit fields[11]! 11
    let automatic ← parseBit fields[12]! 12
    let deficit ← parseBit fields[13]! 13
    let minGainBp ← parseSignedIntRange fields[14]! 14 (-10000) 100000
    let minDelta100 ← parseSignedIntRange fields[15]! 15 (-10000) 10000
    let currentTmHalfKg ← parseNatRange fields[16]! 16 0 2000
    let maxJumpBp ← parseNatRange fields[17]! 17 0 10000
    let peakJumpBlocked ← parseBit fields[18]! 18
    let (st, nextHalf) :=
      v2TmLiftDecisionSpec fromWeek inDeload hasOldStage oldStageHalfKg hasPreviousPair resetWeek
        jointGuardBlocked fatigueBlocked confirmedDir needsConfirmation automatic deficit
        minGainBp minDelta100 currentTmHalfKg maxJumpBp peakJumpBlocked
    pure s!"P1\t{st.toCode}\t{nextHalf}\n"
  | "detrain" =>
    if fields.size != 3 then throw s!"expected 3 fields for P1 detrain, got {fields.size}"
    let gapDays ← parseNatRange fields[2]! 2 0 10000
    let out := evaluateDetrainingSpec gapDays
    pure s!"P1\t{boolBit out.active}\t{out.weightMultPm}\t{out.volMultPm}\t{out.rirFloor}\t{out.rampSessions}\n"
  | "intra" =>
    if fields.size != 5 then throw s!"expected 5 fields for P1 intra, got {fields.size}"
    let remainingSets ← parseNatRange fields[2]! 2 0 100
    let targetReps ← parseNatRange fields[3]! 3 1 200
    let dev100 ← parseSignedIntRange fields[4]! 4 (-100000) 100000
    let (st, notify, dropLast) := intraStatusAndStopSet remainingSets targetReps dev100
    pure s!"P1\t{st.toCode}\t{boolBit notify}\t{boolBit dropLast}\n"
  | "v3intra" =>
    if fields.size != 9 then throw s!"expected 9 fields for P1 v3intra, got {fields.size}"
    let rc ← parseV3RestClass fields[2]! 2
    let setNumber ← parseNatRange fields[3]! 3 1 50
    let remainingSets ← parseNatRange fields[4]! 4 0 50
    let isCircuit ← parseBit fields[5]! 5
    let isMixedSevere ← parseBit fields[6]! 6
    let consecDrops ← parseNatRange fields[7]! 7 0 20
    let hasJointPain ← parseBit fields[8]! 8
    let allowsDrop := v3IntraAllowsLoadDrop rc setNumber isCircuit isMixedSevere consecDrops
    let allowsStop := v3IntraAllowsStopSet rc setNumber remainingSets isCircuit
    let allowsBump := v3IntraAllowsLoadIncrease rc setNumber hasJointPain
    pure s!"P1\t{boolBit allowsDrop}\t{boolBit allowsStop}\t{boolBit allowsBump}\n"
  | "arbiter" =>
    if fields.size != 6 then throw s!"expected 6 fields for P1 arbiter, got {fields.size}"
    let pa ← parseArbiterPriority fields[2]! 2
    let confA ← parseNatRange fields[3]! 3 0 100
    let pb ← parseArbiterPriority fields[4]! 4
    let confB ← parseNatRange fields[5]! 5 0 100
    let elA := arbiterEligible pa confA
    let elB := arbiterEligible pb confB
    let aHigher := arbiterHigherPriority pa pb confA confB
    pure s!"P1\t{boolBit elA}\t{boolBit elB}\t{boolBit aHigher}\n"
  | other => throw s!"unknown P1 subcommand: {other}"

private def handleLine (line : String) : Except String String := do
  if !line.endsWith "\n" then
    throw "record must end with newline"
  let body := (line.dropEnd 1).toString
  if body.toList.any (fun c => c == '\n' || c == '\r') then
    throw "multiple records or invalid line ending"
  let fields := (body.splitOn "\t").toArray
  if fields.size > 0 && fields[0]! == "P1" then
    handleRequestP1 fields
  else
    let req ← parseRequestV2 line
    pure (serializeResponseV2 (verify req))

partial def runLoop (stdin stdout stderr : IO.FS.Stream) : IO UInt32 := do
  let line ← stdin.getLine
  if line.isEmpty then
    pure 0
  else
    match handleLine line with
    | .error err =>
      stderr.putStrLn s!"lean oracle error: {err}"
      stderr.flush
      pure 2
    | .ok outLine =>
      stdout.putStr outLine
      stdout.flush
      runLoop stdin stdout stderr

end OracleWire

def main : IO UInt32 := do
  let stdin ← IO.getStdin
  let stdout ← IO.getStdout
  let stderr ← IO.getStderr
  OracleWire.runLoop stdin stdout stderr
