import TyagaVerifier.Spec

namespace TyagaVerifier

/-!
## Structural Lemmas for Sorted Unique Muscle Maps & Helper Predicates
-/

/-- Uniqueness invariant: no two entries in `ms` share the same muscle ID. -/
def UniqueIds (ms : List MuscleEntry) : Prop :=
  ms.Pairwise (fun a b => a.id ≠ b.id)

private theorem mem_removeMuscle (id : String) (ms : List MuscleEntry) (x : MuscleEntry) :
    x ∈ removeMuscle id ms ↔ x ∈ ms ∧ x.id ≠ id := by
  induction ms with
  | nil => simp [removeMuscle]
  | cons m rest ih =>
    simp only [removeMuscle]
    cases h : (m.id == id)
    · simp only [Bool.false_eq_true, ↓reduceIte, List.mem_cons, ih]
      have hm : m.id ≠ id := fun heq => Bool.false_ne_true (h.symm.trans (beq_iff_eq.mpr heq))
      constructor
      · intro hmem
        rcases hmem with rfl | ⟨hrest, hne⟩
        · exact ⟨Or.inl rfl, hm⟩
        · exact ⟨Or.inr hrest, hne⟩
      · intro ⟨hmem, hne⟩
        rcases hmem with rfl | hrest
        · exact Or.inl rfl
        · exact Or.inr ⟨hrest, hne⟩
    · simp only [↓reduceIte, ih, List.mem_cons]
      have hm : m.id = id := beq_iff_eq.mp h
      constructor
      · intro ⟨hmem, hne⟩
        exact ⟨Or.inr hmem, hne⟩
      · intro ⟨hmem, hne⟩
        rcases hmem with rfl | hrest
        · exact absurd hm hne
        · exact ⟨hrest, hne⟩

private theorem mem_insertSorted (e : MuscleEntry) (ms : List MuscleEntry) (x : MuscleEntry) :
    x ∈ insertSorted e ms ↔ x = e ∨ x ∈ ms := by
  induction ms with
  | nil => simp [insertSorted]
  | cons m rest ih =>
    simp only [insertSorted]
    split
    · simp [List.mem_cons]
    · simp only [List.mem_cons, ih]
      constructor
      · intro h
        rcases h with rfl | rfl | hrest
        · exact Or.inr (Or.inl rfl)
        · exact Or.inl rfl
        · exact Or.inr (Or.inr hrest)
      · intro h
        rcases h with rfl | rfl | hrest
        · exact Or.inr (Or.inl rfl)
        · exact Or.inl rfl
        · exact Or.inr (Or.inr hrest)

private theorem mem_upsertMuscle (ms : List MuscleEntry) (e x : MuscleEntry) :
    x ∈ upsertMuscle ms e ↔ x = e ∨ (x ∈ ms ∧ x.id ≠ e.id) := by
  simp [upsertMuscle, mem_insertSorted, mem_removeMuscle]

private theorem self_mem_upsertMuscle (ms : List MuscleEntry) (e : MuscleEntry) :
    e ∈ upsertMuscle ms e :=
  (mem_upsertMuscle ms e e).mpr (Or.inl rfl)

private theorem mem_upsertMuscle_of_ne (ms : List MuscleEntry) (e x : MuscleEntry)
    (hx : x ∈ ms) (hne : x.id ≠ e.id) : x ∈ upsertMuscle ms e :=
  (mem_upsertMuscle ms e x).mpr (Or.inr ⟨hx, hne⟩)

private theorem uniqueIds_removeMuscle (id : String) (ms : List MuscleEntry)
    (huniq : UniqueIds ms) : UniqueIds (removeMuscle id ms) := by
  induction ms with
  | nil => simp [removeMuscle, UniqueIds]
  | cons m rest ih =>
    simp only [UniqueIds, List.pairwise_cons] at huniq
    simp only [removeMuscle]
    split
    · exact ih huniq.2
    · simp only [UniqueIds, List.pairwise_cons]
      refine ⟨?_, ih huniq.2⟩
      intro y hy
      exact huniq.1 y ((mem_removeMuscle id rest y).mp hy).1

private theorem uniqueIds_insertSorted (e : MuscleEntry) (ms : List MuscleEntry)
    (huniq : UniqueIds ms) (hfresh : ∀ x ∈ ms, x.id ≠ e.id) :
    UniqueIds (insertSorted e ms) := by
  induction ms with
  | nil => simp [insertSorted, UniqueIds]
  | cons m rest ih =>
    simp only [UniqueIds, List.pairwise_cons] at huniq
    simp only [insertSorted]
    split
    · simp only [UniqueIds, List.pairwise_cons]
      refine ⟨?_, huniq.1, huniq.2⟩
      intro y hy
      exact Ne.symm (hfresh y hy)
    · simp only [UniqueIds, List.pairwise_cons]
      refine ⟨?_, ih huniq.2 (fun y hy => hfresh y (List.mem_cons_of_mem m hy))⟩
      intro y hy
      rcases (mem_insertSorted e rest y).mp hy with rfl | hrest
      · exact hfresh m (List.mem_cons_self ..)
      · exact huniq.1 y hrest

private theorem uniqueIds_upsertMuscle (ms : List MuscleEntry) (e : MuscleEntry)
    (huniq : UniqueIds ms) : UniqueIds (upsertMuscle ms e) := by
  apply uniqueIds_insertSorted e (removeMuscle e.id ms)
  · exact uniqueIds_removeMuscle e.id ms huniq
  · intro x hx
    exact ((mem_removeMuscle e.id ms x).mp hx).2

private theorem findMuscle_none_forall (ms : List MuscleEntry) (id : String)
    (hnone : findMuscle ms id = none) : ∀ x ∈ ms, x.id ≠ id := by
  induction ms with
  | nil => intro x hx; cases hx
  | cons m rest ih =>
    simp only [findMuscle, List.find?] at hnone
    cases h : (m.id == id)
    · simp only [h] at hnone
      intro x hx
      rcases List.mem_cons.mp hx with rfl | hrest
      · exact fun heq => Bool.false_ne_true (h.symm.trans (beq_iff_eq.mpr heq))
      · exact ih hnone x hrest
    · simp [h] at hnone

private theorem findMuscle_some_mem (ms : List MuscleEntry) (id : String) (m : MuscleEntry)
    (hsome : findMuscle ms id = some m) : m ∈ ms ∧ m.id = id := by
  induction ms with
  | nil => simp [findMuscle, List.find?] at hsome
  | cons hd rest ih =>
    simp only [findMuscle, List.find?] at hsome
    cases h : (hd.id == id)
    · simp only [h] at hsome
      have ⟨hmem, hid⟩ := ih hsome
      exact ⟨List.mem_cons_of_mem hd hmem, hid⟩
    · simp only [h] at hsome
      injection hsome with hEq
      subst hEq
      exact ⟨List.mem_cons_self .., beq_iff_eq.mp h⟩

private theorem findMuscle_some_unique (ms : List MuscleEntry) (id : String) (m : MuscleEntry)
    (huniq : UniqueIds ms) (hsome : findMuscle ms id = some m) :
    ∀ x ∈ ms, x.id = id → x = m := by
  induction ms with
  | nil => simp [findMuscle, List.find?] at hsome
  | cons hd rest ih =>
    simp only [UniqueIds, List.pairwise_cons] at huniq
    simp only [findMuscle, List.find?] at hsome
    cases h : (hd.id == id)
    · simp only [h] at hsome
      intro x hx hxid
      rcases List.mem_cons.mp hx with rfl | hrest
      · exact absurd (h.symm.trans (beq_iff_eq.mpr hxid)) Bool.false_ne_true
      · exact ih huniq.2 hsome x hrest hxid
    · simp only [h] at hsome
      have hhd : hd.id = id := beq_iff_eq.mp h
      injection hsome with hEq
      subst hEq
      intro x hx hxid
      rcases List.mem_cons.mp hx with rfl | hrest
      · rfl
      · exact absurd (hhd.trans hxid.symm) (huniq.1 x hrest)

private theorem normalizeMuscles_fst (ms : List MuscleEntry) (vs : List String) :
    (normalizeMuscles ms vs).1 = ms.map normalizeMuscle := by
  induction ms generalizing vs with
  | nil => rfl
  | cons m rest ih =>
    simp only [normalizeMuscles, List.map_cons]
    exact congrArg (normalizeMuscle m :: ·) (ih _)

private theorem allKnownMuscles_upsertMuscle (ms : List MuscleEntry) (e : MuscleEntry)
    (hknown : allKnownMuscles ms) (he : e.id ∈ ANATOMICAL_MUSCLES_V4) :
    allKnownMuscles (upsertMuscle ms e) := by
  intro x hx
  rcases (mem_upsertMuscle ms e x).mp hx with rfl | ⟨hmem, _⟩
  · exact he
  · exact hknown x hmem

private theorem rectus_femoris_known : "rectus-femoris" ∈ ANATOMICAL_MUSCLES_V4 := by
  decide

private theorem gastrocnemius_known : "gastrocnemius" ∈ ANATOMICAL_MUSCLES_V4 := by
  decide

private theorem soleus_known : "soleus" ∈ ANATOMICAL_MUSCLES_V4 := by
  decide

private theorem erector_spinae_known : "erector-spinae" ∈ ANATOMICAL_MUSCLES_V4 := by
  decide

private theorem applyKnownFilter_aux (raw : List MuscleEntry)
    (acc : List MuscleEntry) (vs : List String)
    (hknown : allKnownMuscles acc) (huniq : UniqueIds acc) :
    let res := raw.foldl (fun (acc, vs) m =>
      if isKnownMuscle m.id then (upsertMuscle acc m, vs)
      else (acc, pushUnique vs "INV-01_UNKNOWN_MUSCLE_ID")) (acc, vs)
    allKnownMuscles res.1 ∧ UniqueIds res.1 := by
  induction raw generalizing acc vs with
  | nil => exact ⟨hknown, huniq⟩
  | cons m rest ih =>
    simp only [List.foldl_cons]
    cases hm : isKnownMuscle m.id
    · simp only [Bool.false_eq_true, ↓reduceIte]
      exact ih acc (pushUnique vs "INV-01_UNKNOWN_MUSCLE_ID") hknown huniq
    · simp only [↓reduceIte]
      have hmem : m.id ∈ ANATOMICAL_MUSCLES_V4 := List.elem_iff.mp hm
      exact ih (upsertMuscle acc m) vs
        (allKnownMuscles_upsertMuscle acc m hknown hmem)
        (uniqueIds_upsertMuscle acc m huniq)

private theorem applyKnownFilter_inv (raw : List MuscleEntry) :
    allKnownMuscles (applyKnownFilter raw).1 ∧ UniqueIds (applyKnownFilter raw).1 :=
  applyKnownFilter_aux raw [] [] (fun _ h => nomatch h) List.Pairwise.nil

private theorem applyLombard_inv (inp : VerifyInput) (ms : List MuscleEntry) (vs : List String)
    (hknown : allKnownMuscles ms) (huniq : UniqueIds ms) :
    allKnownMuscles (applyLombard inp ms vs).1 ∧ UniqueIds (applyLombard inp ms vs).1 := by
  unfold applyLombard
  split
  · split
    · exact ⟨allKnownMuscles_upsertMuscle ms _ hknown rectus_femoris_known,
             uniqueIds_upsertMuscle ms _ huniq⟩
    · exact ⟨hknown, huniq⟩
  · exact ⟨hknown, huniq⟩

private theorem applyGastroc_inv (inp : VerifyInput) (ms : List MuscleEntry) (vs : List String)
    (hknown : allKnownMuscles ms) (huniq : UniqueIds ms) :
    allKnownMuscles (applyGastroc inp ms vs).1 ∧ UniqueIds (applyGastroc inp ms vs).1 := by
  unfold applyGastroc
  split
  · split
    · exact ⟨allKnownMuscles_upsertMuscle _ _
              (allKnownMuscles_upsertMuscle ms _ hknown gastrocnemius_known) soleus_known,
             uniqueIds_upsertMuscle _ _ (uniqueIds_upsertMuscle ms _ huniq)⟩
    · exact ⟨hknown, huniq⟩
  · exact ⟨hknown, huniq⟩

private theorem applySpinalStab_inv (inp : VerifyInput) (ms : List MuscleEntry) (vs : List String)
    (hknown : allKnownMuscles ms) (huniq : UniqueIds ms) :
    allKnownMuscles (applySpinalStab inp ms vs).1 ∧ UniqueIds (applySpinalStab inp ms vs).1 := by
  unfold applySpinalStab
  split
  · exact ⟨allKnownMuscles_upsertMuscle ms _ hknown erector_spinae_known,
           uniqueIds_upsertMuscle ms _ huniq⟩
  · exact ⟨hknown, huniq⟩

private theorem validAnglesBool_iff (inp : VerifyInput) :
    validAnglesBool inp = true ↔ validAngles inp := by
  simp only [validAnglesBool, validAngles, Bool.and_eq_true, decide_eq_true_eq]
  exact ⟨fun ⟨⟨⟨⟨⟨a, b⟩, c⟩, d⟩, e⟩, f⟩ => ⟨⟨a, b⟩, ⟨c, d⟩, ⟨e, f⟩⟩,
         fun ⟨⟨a, b⟩, ⟨c, d⟩, ⟨e, f⟩⟩ => ⟨⟨⟨⟨⟨a, b⟩, c⟩, d⟩, e⟩, f⟩⟩

private theorem hasAntagonistConflictBool_iff (actions : Array Nat) :
    hasAntagonistConflictBool actions = true ↔ hasAntagonistConflict actions := by
  simp only [hasAntagonistConflictBool, hasAntagonistConflict, List.any_eq_true,
    Bool.and_eq_true, decide_eq_true_eq]

private theorem foldl_max_ge (f : Nat → Nat) (xs : List Nat) (init k : Nat) :
    xs.foldl (fun acc i => max acc (f i)) init ≥ k ↔ init ≥ k ∨ ∃ i ∈ xs, f i ≥ k := by
  induction xs generalizing init with
  | nil => simp
  | cons x rest ih =>
    simp only [List.foldl_cons, ih, List.mem_cons]
    constructor
    · intro h
      rcases h with hmax | ⟨i, hi, hfi⟩
      · by_cases hinit : init ≥ k
        · exact Or.inl hinit
        · refine Or.inr ⟨x, Or.inl rfl, ?_⟩
          omega
      · exact Or.inr ⟨i, Or.inr hi, hfi⟩
    · intro h
      rcases h with hinit | ⟨i, hi, hfi⟩
      · left; omega
      · rcases hi with rfl | hrest
        · left; omega
        · exact Or.inr ⟨i, hrest, hfi⟩

private theorem maxAction_ge_iff (actions : Array Nat) :
    maxAction actions ≥ 500 ↔ hasPrimaryAction actions := by
  unfold maxAction hasPrimaryAction
  rw [foldl_max_ge]
  simp only [List.mem_range]
  constructor
  · intro h
    rcases h with h0 | h1
    · omega
    · exact h1
  · intro h
    exact Or.inr h

private theorem mem_pushUnique_ne (vs : List String) (code target : String)
    (hne : target ≠ code) :
    target ∈ pushUnique vs code ↔ target ∈ vs := by
  unfold pushUnique
  split
  · rfl
  · simp [List.mem_append, hne]

private theorem applyKnownFilter_not_mem (raw : List MuscleEntry) (acc : List MuscleEntry)
    (vs : List String) (target : String) (hne : target ≠ "INV-01_UNKNOWN_MUSCLE_ID")
    (hnot : target ∉ vs) :
    target ∉ (raw.foldl (fun (acc, vs) m =>
      if isKnownMuscle m.id then (upsertMuscle acc m, vs)
      else (acc, pushUnique vs "INV-01_UNKNOWN_MUSCLE_ID")) (acc, vs)).2 := by
  induction raw generalizing acc vs with
  | nil => exact hnot
  | cons m rest ih =>
    simp only [List.foldl_cons]
    split
    · exact ih _ vs hnot
    · exact ih acc _ (fun h => hnot ((mem_pushUnique_ne vs _ target hne).mp h))

private theorem normalizeMuscles_not_mem (ms : List MuscleEntry) (vs : List String)
    (target : String)
    (hne12 : target ≠ "INV-12_WEIGHT_QUANTIZATION")
    (hne13 : target ≠ "INV-13_ROLE_WEIGHT_MISMATCH")
    (hnot : target ∉ vs) :
    target ∉ (normalizeMuscles ms vs).2 := by
  induction ms generalizing vs with
  | nil => exact hnot
  | cons m rest ih =>
    simp only [normalizeMuscles]
    apply ih
    have h1 : target ∉ (if (!validWeightPmBool m.weightPm) = true
        then pushUnique vs "INV-12_WEIGHT_QUANTIZATION" else vs) := by
      cases hw : (!validWeightPmBool m.weightPm)
      · simp only [Bool.false_eq_true, ↓reduceIte]
        exact hnot
      · simp only [↓reduceIte]
        exact fun h => hnot ((mem_pushUnique_ne vs _ target hne12).mp h)
    cases hmis : ((if (!validWeightPmBool m.weightPm) = true
        then quantizeWeightPm m.scorePm else m.weightPm) != m.role.expectedWeightPm)
    · simp only [Bool.false_eq_true, ↓reduceIte]
      exact h1
    · simp only [↓reduceIte]
      exact fun h => h1 ((mem_pushUnique_ne _ _ target hne13).mp h)

/-!
## Per-Stage Soundness Lemmas
-/

private theorem applySfrBounds_sound (inp : VerifyInput) (vs : List String) :
    let res := applySfrBounds inp vs
    10 ≤ res.2.1 ∧ res.2.1 ≤ res.1 ∧ res.1 ≤ 100 := by
  dsimp only [applySfrBounds]
  have hb : 10 ≤ clampSfrBase inp.rawSfrBase10 ∧ clampSfrBase inp.rawSfrBase10 ≤ 100 := by
    unfold clampSfrBase; omega
  have hl : 10 ≤ clampSfrLong (clampSfrBase inp.rawSfrBase10) inp.rawSfrLong10 ∧
      clampSfrLong (clampSfrBase inp.rawSfrBase10) inp.rawSfrLong10 ≤
        clampSfrBase inp.rawSfrBase10 := by
    unfold clampSfrLong; omega
  by_cases h : (clampSfrBase inp.rawSfrBase10 != inp.rawSfrBase10 ||
      clampSfrLong (clampSfrBase inp.rawSfrBase10) inp.rawSfrLong10 != inp.rawSfrLong10) = true
  · simp only [h, ↓reduceIte]
    omega
  · have hf : (clampSfrBase inp.rawSfrBase10 != inp.rawSfrBase10 ||
        clampSfrLong (clampSfrBase inp.rawSfrBase10) inp.rawSfrLong10 != inp.rawSfrLong10) = false :=
      Bool.eq_false_iff.mpr h
    simp only [hf, Bool.false_eq_true, ↓reduceIte]
    simp only [Bool.or_eq_false_iff, bne_eq_false_iff_eq] at hf
    omega

private theorem applySeatedHam_sound (inp : VerifyInput) (vs : List String)
    (hKneeFlex : actionAt inp.actionsPm 14 ≥ 700)
    (hHip : inp.hipFlexionDeg ≥ 60)
    (hRom : inp.rom ≠ .shortened_partial) :
    (applySeatedHam inp vs).1 ≥ 3 := by
  dsimp only [applySeatedHam]
  by_cases hlt : inp.stretchScore < 3
  · have hcond : (decide (actionAt inp.actionsPm ACT_KNEE_FLEXION ≥ 700) &&
        decide (inp.hipFlexionDeg ≥ 60) &&
        (inp.rom != .shortened_partial) &&
        decide (inp.stretchScore < 3)) = true := by
      simp [ACT_KNEE_FLEXION, hKneeFlex, hHip, hRom, hlt]
    simp only [hcond, ↓reduceIte]
    omega
  · have hcond : (decide (actionAt inp.actionsPm ACT_KNEE_FLEXION ≥ 700) &&
        decide (inp.hipFlexionDeg ≥ 60) &&
        (inp.rom != .shortened_partial) &&
        decide (inp.stretchScore < 3)) = false := by
      simp [hlt]
    simp only [hcond, Bool.false_eq_true, ↓reduceIte]
    omega

private theorem applyTricepsOverhead_sound (inp : VerifyInput) (vs : List String)
    (hElbowExt : actionAt inp.actionsPm 10 ≥ 750)
    (hShoulder : inp.shoulderFlexionDeg ≥ 75) :
    (applyTricepsOverhead inp vs).1 = 1000 := by
  dsimp only [applyTricepsOverhead]
  by_cases heq : inp.tricepsLongHeadRegionPm = 1000
  · have hcond : (decide (actionAt inp.actionsPm ACT_ELBOW_EXTENSION ≥ 750) &&
        decide (inp.shoulderFlexionDeg ≥ 75) &&
        (inp.tricepsLongHeadRegionPm != 1000)) = false := by
      simp [heq]
    simp only [hcond, Bool.false_eq_true, ↓reduceIte]
    exact heq
  · have hcond : (decide (actionAt inp.actionsPm ACT_ELBOW_EXTENSION ≥ 750) &&
        decide (inp.shoulderFlexionDeg ≥ 75) &&
        (inp.tricepsLongHeadRegionPm != 1000)) = true := by
      simp [ACT_ELBOW_EXTENSION, hElbowExt, hShoulder, heq]
    simp only [hcond, ↓reduceIte]

private theorem applySpinalStab_has_es (inp : VerifyInput) (ms : List MuscleEntry)
    (vs : List String)
    (hFree : inp.supportType = .free_standing)
    (hTorso : inp.torsoAngleDeg ≤ 55) :
    ∃ e ∈ (applySpinalStab inp ms vs).1, e.id = "erector-spinae" := by
  dsimp only [applySpinalStab]
  cases hfind : findMuscle ms "erector-spinae" with
  | none =>
    have hcond : ((inp.supportType == .free_standing) &&
        decide (inp.torsoAngleDeg ≤ 55) &&
        (Option.none : Option MuscleEntry).isNone) = true := by
      simp [hFree, hTorso]
    simp only [hcond, ↓reduceIte]
    exact ⟨_, self_mem_upsertMuscle ms _, rfl⟩
  | some es =>
    have hcond : ((inp.supportType == .free_standing) &&
        decide (inp.torsoAngleDeg ≤ 55) &&
        (Option.some es).isNone) = false := by
      simp
    simp only [hcond, Bool.false_eq_true, ↓reduceIte]
    have ⟨hesmem, hesid⟩ := findMuscle_some_mem ms "erector-spinae" es hfind
    exact ⟨es, hesmem, hesid⟩

private theorem applyAxialFloor_sound (inp : VerifyInput) (vs : List String)
    (hFree : inp.supportType = .free_standing)
    (hImpl : inp.implement = .barbell ∨ inp.implement = .trap_bar)
    (hDrive : actionAt inp.actionsPm 13 ≥ 600 ∨ actionAt inp.actionsPm 11 ≥ 600) :
    (applyAxialFloor inp vs).1 ≥ 1000 := by
  dsimp only [applyAxialFloor]
  by_cases hlt : inp.axialLoadPm < 1000
  · have hcond : ((inp.supportType == .free_standing) &&
        (inp.implement == .barbell || inp.implement == .trap_bar) &&
        (decide (actionAt inp.actionsPm ACT_KNEE_EXTENSION ≥ 600) ||
         decide (actionAt inp.actionsPm ACT_HIP_EXTENSION ≥ 600)) &&
        decide (inp.axialLoadPm < 1000)) = true := by
      rcases hImpl with hImpl | hImpl <;> rcases hDrive with hDrive | hDrive <;>
        simp [ACT_KNEE_EXTENSION, ACT_HIP_EXTENSION, hFree, hImpl, hDrive, hlt]
    simp only [hcond, ↓reduceIte]
    split <;> omega
  · have hcond : ((inp.supportType == .free_standing) &&
        (inp.implement == .barbell || inp.implement == .trap_bar) &&
        (decide (actionAt inp.actionsPm ACT_KNEE_EXTENSION ≥ 600) ||
         decide (actionAt inp.actionsPm ACT_HIP_EXTENSION ≥ 600)) &&
        decide (inp.axialLoadPm < 1000)) = false := by
      simp [hlt]
    simp only [hcond, Bool.false_eq_true, ↓reduceIte]
    omega

private theorem applyAxialCap_preserves_free (inp : VerifyInput) (ax : Nat) (vs : List String)
    (hFree : inp.supportType = .free_standing) :
    (applyAxialCap inp ax vs).1 = ax := by
  dsimp only [applyAxialCap]
  have hNotSupp : ((inp.supportType == .chest_or_back_supported ||
      inp.supportType == .machine_guided) && decide (ax > 500)) = false := by
    simp [hFree]
  simp only [hNotSupp, Bool.false_eq_true, ↓reduceIte]

private theorem applyAxialCap_sound (inp : VerifyInput) (ax : Nat) (vs : List String)
    (hSupp : inp.supportType = .chest_or_back_supported ∨ inp.supportType = .machine_guided) :
    (applyAxialCap inp ax vs).1 ≤ 500 := by
  dsimp only [applyAxialCap]
  by_cases hgt : ax > 500
  · have hcond : ((inp.supportType == .chest_or_back_supported ||
        inp.supportType == .machine_guided) && decide (ax > 500)) = true := by
      simp only [Bool.and_eq_true, Bool.or_eq_true, beq_iff_eq, decide_eq_true_eq]
      exact ⟨hSupp, hgt⟩
    simp only [hcond, ↓reduceIte]
    omega
  · have hcond : ((inp.supportType == .chest_or_back_supported ||
        inp.supportType == .machine_guided) && decide (ax > 500)) = false := by
      simp [hgt]
    simp only [hcond, Bool.false_eq_true, ↓reduceIte]
    omega

/-!
## Formal Soundness Theorems (INV-01 .. INV-15)
-/

/-- 1. INV-14 soundness: SFR bounds and monotonicity `10 ≤ sfrLong10 ≤ sfrBase10 ≤ 100` ALWAYS hold. -/
theorem sfr_bounds_always_hold (inp : VerifyInput) :
    10 ≤ (verify inp).sfrLong10 ∧
    (verify inp).sfrLong10 ≤ (verify inp).sfrBase10 ∧
    (verify inp).sfrBase10 ≤ 100 :=
  applySfrBounds_sound inp _

/-- 2. INV-01 closed-world safety: every output muscle belongs to the 35-muscle dictionary. -/
theorem known_muscles_only (inp : VerifyInput) :
    ∀ m ∈ (verify inp).correctedMuscles, m.id ∈ ANATOMICAL_MUSCLES_V4 := by
  intro m hm
  dsimp only [verify] at hm
  rw [normalizeMuscles_fst] at hm
  rcases List.mem_map.mp hm with ⟨orig, horig, rfl⟩
  let f1 := applyKnownFilter inp.muscles
  let vs4 := applyHardPreChecks inp f1.2
  let l5 := applyLombard inp f1.1 vs4
  let g6 := applyGastroc inp l5.1 l5.2.2
  let vs8 := (applyTricepsOverhead inp (applySeatedHam inp g6.2.2.2).2).2
  have h1 := applyKnownFilter_inv inp.muscles
  have h5 := applyLombard_inv inp f1.1 vs4 h1.1 h1.2
  have h6 := applyGastroc_inv inp l5.1 l5.2.2 h5.1 h5.2
  have h9 := applySpinalStab_inv inp g6.1 vs8 h6.1 h6.2
  exact h9.1 orig horig

/-- 3. INV-12 & INV-13 soundness: every output muscle has quantized weight aligned with its role. -/
theorem role_weight_quantized_and_aligned (inp : VerifyInput) :
    ∀ m ∈ (verify inp).correctedMuscles,
      m.weightPm = m.role.expectedWeightPm ∧
      (m.weightPm = 0 ∨ m.weightPm = 500 ∨ m.weightPm = 1000) := by
  intro m hm
  dsimp only [verify] at hm
  rw [normalizeMuscles_fst] at hm
  rcases List.mem_map.mp hm with ⟨orig, _, rfl⟩
  dsimp only [normalizeMuscle]
  refine ⟨rfl, ?_⟩
  cases orig.role <;> simp [MuscleRole.expectedWeightPm]

/-- 4. INV-11 soundness: passing verification implies all anatomical angles are within physical bounds. -/
theorem passed_implies_valid_angles (inp : VerifyInput)
    (hpass : (verify inp).passed = true) : validAngles inp := by
  dsimp only [verify, hasHardReject] at hpass
  simp only [Bool.not_eq_true', Bool.or_eq_false_iff, Bool.not_eq_false'] at hpass
  exact (validAnglesBool_iff inp).mp hpass.1.2

/-- 5. INV-02 soundness: passing verification implies no simultaneous antagonist conflict (≥ 700). -/
theorem passed_implies_no_antagonist_conflict (inp : VerifyInput)
    (hpass : (verify inp).passed = true) : ¬ hasAntagonistConflict inp.actionsPm := by
  dsimp only [verify, hasHardReject] at hpass
  simp only [Bool.not_eq_true', Bool.or_eq_false_iff] at hpass
  intro hconf
  have htrue := (hasAntagonistConflictBool_iff inp.actionsPm).mpr hconf
  rw [hpass.1.1.1] at htrue
  exact Bool.false_ne_true htrue

/-- 6. INV-03 soundness: passing verification implies at least one joint action ≥ 500 permille. -/
theorem passed_implies_nonempty_kinematics (inp : VerifyInput)
    (hpass : (verify inp).passed = true) : hasPrimaryAction inp.actionsPm := by
  dsimp only [verify, hasHardReject] at hpass
  simp only [Bool.not_eq_true', Bool.or_eq_false_iff, decide_eq_false_iff_not, Nat.not_lt] at hpass
  exact (maxAction_ge_iff inp.actionsPm).mp hpass.1.1.2

/-- 7. INV-15 soundness: passing verification implies at least one primary muscle exists. -/
theorem passed_implies_has_primary_muscle (inp : VerifyInput)
    (hpass : (verify inp).passed = true) : (verify inp).primaryCount ≥ 1 := by
  dsimp only [verify] at hpass ⊢
  generalize countPrimary _ = pc at hpass ⊢
  unfold hasHardReject at hpass
  simp only [Bool.not_eq_true', Bool.or_eq_false_iff, beq_eq_false_iff_ne] at hpass
  have hne : pc ≠ 0 := hpass.2
  omega

/-- 8. INV-04 soundness (Lombard's paradox): synchronized hip_ext ≥ 350 and knee_ext ≥ 500 inhibits rectus-femoris. -/
theorem lombard_rf_inhibition_holds (inp : VerifyInput)
    (hHip : actionAt inp.actionsPm 11 ≥ 350)
    (hKnee : actionAt inp.actionsPm 13 ≥ 500) :
    (verify inp).hasRectusFemorisRegion = false ∧
    (∀ m ∈ (verify inp).correctedMuscles,
      m.id = "rectus-femoris" → m.role = .stabilizer ∧ m.weightPm = 0) := by
  have ⟨_, hu1⟩ := applyKnownFilter_inv inp.muscles
  have hcond : (decide (actionAt inp.actionsPm ACT_HIP_EXTENSION ≥ 350) &&
                decide (actionAt inp.actionsPm ACT_KNEE_EXTENSION ≥ 500)) = true := by
    simp [ACT_HIP_EXTENSION, ACT_KNEE_EXTENSION, hHip, hKnee]
  have hRfPost :
      ∀ (vs4 : List String),
        let res := applyLombard inp (applyKnownFilter inp.muscles).1 vs4
        res.2.1 = false ∧
        (∀ m ∈ res.1, m.id = "rectus-femoris" → m.role = .stabilizer) := by
    intro vs4
    dsimp only [applyLombard]
    simp only [hcond, ↓reduceIte]
    cases htrig : (rfNeedsFix (applyKnownFilter inp.muscles).1 || inp.hasRectusFemorisRegion)
    · simp only [Bool.false_eq_true, ↓reduceIte]
      simp only [Bool.or_eq_false_iff] at htrig
      refine ⟨htrig.2, ?_⟩
      intro m hm hid
      have hrf : rfNeedsFix (applyKnownFilter inp.muscles).1 = false := htrig.1
      unfold rfNeedsFix at hrf
      cases hfind : findMuscle (applyKnownFilter inp.muscles).1 "rectus-femoris" with
      | none =>
        exact absurd hid (findMuscle_none_forall _ _ hfind m hm)
      | some rf =>
        have hmeq : m = rf := findMuscle_some_unique _ _ rf hu1 hfind m hm hid
        rw [hfind] at hrf
        simp only [Bool.or_eq_false_iff, bne_eq_false_iff_eq] at hrf
        rw [hmeq]
        exact hrf.1
    · simp only [↓reduceIte]
      refine ⟨trivial, ?_⟩
      intro m hm hid
      rcases (mem_upsertMuscle _ _ m).mp hm with rfl | ⟨_, hne⟩
      · rfl
      · exact absurd hid hne
  have hGastrocPres :
      ∀ (ms : List MuscleEntry) (vs : List String),
        (∀ m ∈ ms, m.id = "rectus-femoris" → m.role = .stabilizer) →
        (∀ m ∈ (applyGastroc inp ms vs).1, m.id = "rectus-femoris" → m.role = .stabilizer) := by
    intro ms vs hprev
    unfold applyGastroc
    split
    · split
      · intro m hm hid
        rcases (mem_upsertMuscle _ _ m).mp hm with rfl | ⟨hm1, _⟩
        · simp at hid
        · rcases (mem_upsertMuscle _ _ m).mp hm1 with rfl | ⟨hm0, _⟩
          · simp at hid
          · exact hprev m hm0 hid
      · exact hprev
    · exact hprev
  have hSpinalPres :
      ∀ (ms : List MuscleEntry) (vs : List String),
        (∀ m ∈ ms, m.id = "rectus-femoris" → m.role = .stabilizer) →
        (∀ m ∈ (applySpinalStab inp ms vs).1, m.id = "rectus-femoris" → m.role = .stabilizer) := by
    intro ms vs hprev
    unfold applySpinalStab
    split
    · intro m hm hid
      rcases (mem_upsertMuscle _ _ m).mp hm with rfl | ⟨hm0, _⟩
      · simp at hid
      · exact hprev m hm0 hid
    · exact hprev
  dsimp only [verify]
  have ⟨hreg, hrf5⟩ := hRfPost (applyHardPreChecks inp (applyKnownFilter inp.muscles).2)
  refine ⟨hreg, ?_⟩
  intro m hm hid
  rw [normalizeMuscles_fst] at hm
  rcases List.mem_map.mp hm with ⟨orig, horig, rfl⟩
  have hrole : orig.role = .stabilizer :=
    hSpinalPres _ _ (hGastrocPres _ _ hrf5) orig horig hid
  dsimp only [normalizeMuscle]
  exact ⟨hrole, by simp [hrole, MuscleRole.expectedWeightPm]⟩

/--
9. INV-05 soundness: gastrocnemius active insufficiency at ankle plantarflexion ≥ 500 and knee ≥ 65°.
Unconditionally guarantees:
- `hasGastrocRegion = false`
- `hasSoleusRegion = true`
- any `"gastrocnemius"` entry is `.stabilizer` with weight `0`
- `"soleus"` is present as `.primary` with weight `1000`
-/
theorem gastroc_active_insufficiency_holds (inp : VerifyInput)
    (hAnkle : actionAt inp.actionsPm 15 ≥ 500)
    (hKnee : inp.kneeFlexionDeg ≥ 65) :
    (verify inp).hasGastrocRegion = false ∧
    (verify inp).hasSoleusRegion = true ∧
    (∀ m ∈ (verify inp).correctedMuscles,
      m.id = "gastrocnemius" → m.role = .stabilizer ∧ m.weightPm = 0) ∧
    (∃ m ∈ (verify inp).correctedMuscles,
      m.id = "soleus" ∧ m.role = .primary ∧ m.weightPm = 1000) := by
  have hcond : (decide (actionAt inp.actionsPm ACT_ANKLE_PLANTARFLEXION ≥ 500) &&
                decide (inp.kneeFlexionDeg ≥ 65)) = true := by
    simp [ACT_ANKLE_PLANTARFLEXION, hAnkle, hKnee]
  have hSpinalGastroc :
      ∀ (ms : List MuscleEntry) (vs : List String),
        (∀ m ∈ ms, m.id = "gastrocnemius" → m.role = .stabilizer) →
        (∀ m ∈ (applySpinalStab inp ms vs).1, m.id = "gastrocnemius" → m.role = .stabilizer) := by
    intro ms vs hprev
    unfold applySpinalStab
    split
    · intro m hm hid
      rcases (mem_upsertMuscle _ _ m).mp hm with rfl | ⟨hm0, _⟩
      · simp at hid
      · exact hprev m hm0 hid
    · exact hprev
  have hSpinalSoleus :
      ∀ (ms : List MuscleEntry) (vs : List String),
        (∃ m ∈ ms, m.id = "soleus" ∧ m.role = .primary) →
        (∃ m ∈ (applySpinalStab inp ms vs).1, m.id = "soleus" ∧ m.role = .primary) := by
    intro ms vs ⟨s, hs, hsid, hsrole⟩
    unfold applySpinalStab
    split
    · refine ⟨s, mem_upsertMuscle_of_ne ms _ s hs ?_, hsid, hsrole⟩
      simp [hsid]
    · exact ⟨s, hs, hsid, hsrole⟩
  dsimp only [verify]
  let vs4 := applyHardPreChecks inp (applyKnownFilter inp.muscles).2
  have h1 := applyKnownFilter_inv inp.muscles
  have hu5 : UniqueIds (applyLombard inp (applyKnownFilter inp.muscles).1 vs4).1 :=
    (applyLombard_inv inp (applyKnownFilter inp.muscles).1 vs4 h1.1 h1.2).2
  let ms5 := (applyLombard inp (applyKnownFilter inp.muscles).1 vs4).1
  dsimp only [applyGastroc]
  simp only [hcond, ↓reduceIte]
  cases htrig : (gastrocNeedsFix ms5 || soleusNeedsFix ms5 || inp.hasGastrocRegion || !inp.hasSoleusRegion)
  · simp only [Bool.false_eq_true, ↓reduceIte]
    simp only [Bool.or_eq_false_iff, Bool.not_eq_false'] at htrig
    have hgRegFalse : inp.hasGastrocRegion = false := htrig.1.2
    have hsRegTrue : inp.hasSoleusRegion = true := htrig.2
    have hG : ∀ x ∈ ms5, x.id = "gastrocnemius" → x.role = .stabilizer := by
      intro x hx hxid
      have hg : gastrocNeedsFix ms5 = false := htrig.1.1.1
      unfold gastrocNeedsFix at hg
      cases hfind : findMuscle ms5 "gastrocnemius" with
      | none => exact absurd hxid (findMuscle_none_forall ms5 _ hfind x hx)
      | some g =>
        have hxeq := findMuscle_some_unique ms5 _ g hu5 hfind x hx hxid
        rw [hfind] at hg
        simp only [Bool.or_eq_false_iff, bne_eq_false_iff_eq] at hg
        rw [hxeq]
        exact hg.1
    have hSol : ∃ x ∈ ms5, x.id = "soleus" ∧ x.role = .primary := by
      have hs : soleusNeedsFix ms5 = false := htrig.1.1.2
      unfold soleusNeedsFix at hs
      cases hfind : findMuscle ms5 "soleus" with
      | none =>
        rw [hfind] at hs
        exact nomatch hs
      | some s =>
        rw [hfind] at hs
        simp only [bne_eq_false_iff_eq] at hs
        have ⟨hsmem, hsid⟩ := findMuscle_some_mem ms5 "soleus" s hfind
        exact ⟨s, hsmem, hsid, hs⟩
    refine ⟨hgRegFalse, hsRegTrue, ?_, ?_⟩
    · intro m hm hid
      rw [normalizeMuscles_fst] at hm
      rcases List.mem_map.mp hm with ⟨orig, horig, rfl⟩
      have hrole := hSpinalGastroc ms5 _ hG orig horig hid
      exact ⟨hrole, by simp [normalizeMuscle, hrole, MuscleRole.expectedWeightPm]⟩
    · rcases hSpinalSoleus ms5 _ hSol with ⟨s, hs, hsid, hsrole⟩
      refine ⟨normalizeMuscle s, ?_, hsid, hsrole, ?_⟩
      · rw [normalizeMuscles_fst]
        exact List.mem_map_of_mem hs
      · simp [normalizeMuscle, hsrole, MuscleRole.expectedWeightPm]
  · simp only [↓reduceIte]
    refine ⟨trivial, trivial, ?_, ?_⟩
    · intro m hm hid
      rw [normalizeMuscles_fst] at hm
      rcases List.mem_map.mp hm with ⟨orig, horig, rfl⟩
      have hG : ∀ x ∈ upsertMuscle (upsertMuscle ms5
          { id := "gastrocnemius", role := .stabilizer, weightPm := 0, scorePm := 150 })
          { id := "soleus", role := .primary, weightPm := 1000, scorePm := 1000 },
          x.id = "gastrocnemius" → x.role = .stabilizer := by
        intro x hx hxid
        rcases (mem_upsertMuscle _ _ x).mp hx with rfl | ⟨hx1, _⟩
        · simp at hxid
        · rcases (mem_upsertMuscle _ _ x).mp hx1 with rfl | ⟨_, hne⟩
          · rfl
          · exact absurd hxid hne
      have hrole := hSpinalGastroc _ _ hG orig horig hid
      exact ⟨hrole, by simp [normalizeMuscle, hrole, MuscleRole.expectedWeightPm]⟩
    · have hSol : ∃ x ∈ upsertMuscle (upsertMuscle ms5
          { id := "gastrocnemius", role := .stabilizer, weightPm := 0, scorePm := 150 })
          { id := "soleus", role := .primary, weightPm := 1000, scorePm := 1000 },
          x.id = "soleus" ∧ x.role = .primary :=
        ⟨_, self_mem_upsertMuscle _ _, rfl, rfl⟩
      rcases hSpinalSoleus _ _ hSol with ⟨s, hs, hsid, hsrole⟩
      refine ⟨normalizeMuscle s, ?_, hsid, hsrole, ?_⟩
      · rw [normalizeMuscles_fst]
        exact List.mem_map_of_mem hs
      · simp [normalizeMuscle, hsrole, MuscleRole.expectedWeightPm]

/-- 10. INV-06 soundness: seated knee flexion with hip ≥ 60° and non-shortened ROM yields stretchScore ≥ 3. -/
theorem seated_ham_stretch_holds (inp : VerifyInput)
    (hKneeFlex : actionAt inp.actionsPm 14 ≥ 700)
    (hHip : inp.hipFlexionDeg ≥ 60)
    (hRom : inp.rom ≠ .shortened_partial) :
    (verify inp).stretchScore ≥ 3 :=
  applySeatedHam_sound inp _ hKneeFlex hHip hRom

/-- 11. INV-07 soundness: overhead elbow extension ≥ 750 with shoulder flexion ≥ 75° enforces triceps long head = 1000. -/
theorem triceps_overhead_long_head_holds (inp : VerifyInput)
    (hElbowExt : actionAt inp.actionsPm 10 ≥ 750)
    (hShoulder : inp.shoulderFlexionDeg ≥ 75) :
    (verify inp).tricepsLongHeadRegionPm = 1000 :=
  applyTricepsOverhead_sound inp _ hElbowExt hShoulder

/-- 12. INV-08 soundness: free-standing exercise with torsoAngleDeg ≤ 55 always includes erector-spinae. -/
theorem spinal_stabilization_required_holds (inp : VerifyInput)
    (hFree : inp.supportType = .free_standing)
    (hTorso : inp.torsoAngleDeg ≤ 55) :
    ∃ m ∈ (verify inp).correctedMuscles, m.id = "erector-spinae" := by
  dsimp only [verify]
  rcases applySpinalStab_has_es inp _ _ hFree hTorso with ⟨e, he, heid⟩
  refine ⟨normalizeMuscle e, ?_, heid⟩
  rw [normalizeMuscles_fst]
  exact List.mem_map_of_mem he

/-- 13. INV-09 soundness: free-standing barbell/trap-bar heavy leg movements maintain axialLoadPm ≥ 1000. -/
theorem free_axial_floor_holds (inp : VerifyInput)
    (hFree : inp.supportType = .free_standing)
    (hImpl : inp.implement = .barbell ∨ inp.implement = .trap_bar)
    (hDrive : actionAt inp.actionsPm 13 ≥ 600 ∨ actionAt inp.actionsPm 11 ≥ 600) :
    (verify inp).axialLoadPm ≥ 1000 := by
  dsimp only [verify]
  rw [applyAxialCap_preserves_free inp _ _ hFree]
  exact applyAxialFloor_sound inp _ hFree hImpl hDrive

/-- 14. INV-10 soundness: chest/back-supported or machine-guided exercises cap axialLoadPm ≤ 500. -/
theorem supported_axial_cap_holds (inp : VerifyInput)
    (hSupp : inp.supportType = .chest_or_back_supported ∨ inp.supportType = .machine_guided) :
    (verify inp).axialLoadPm ≤ 500 :=
  applyAxialCap_sound inp _ _ hSupp

/-- 15. Fail-closed verdict coherence: `passed = true` iff `status ≠ .hard_reject_retry`. -/
theorem status_iff_passed (inp : VerifyInput) :
    (verify inp).passed = true ↔ (verify inp).status ≠ .hard_reject_retry := by
  dsimp only [verify]
  cases hasHardReject inp _
  · simp only [Bool.not_false, ↓reduceIte, Bool.false_eq_true, ne_eq, true_iff]
    cases (!List.isEmpty _) <;> simp
  · simp

/-- 16. Zero-violation soundness: a `.valid` status guarantees an empty violations list. -/
theorem valid_implies_zero_violations (inp : VerifyInput)
    (hvalid : (verify inp).status = .valid) :
    (verify inp).violations = [] := by
  dsimp only [verify] at hvalid ⊢
  cases hhr : hasHardReject inp _
  · rw [hhr] at hvalid
    simp only [Bool.false_eq_true, ↓reduceIte] at hvalid
    cases hvs : (if countPrimary _ == 0 then pushUnique _ "INV-15_NO_PRIMARY_MUSCLE" else _) with
    | nil => rfl
    | cons hd tl =>
      rw [hvs] at hvalid
      simp at hvalid
  · rw [hhr] at hvalid
    simp at hvalid

end TyagaVerifier

#print axioms TyagaVerifier.sfr_bounds_always_hold
#print axioms TyagaVerifier.known_muscles_only
#print axioms TyagaVerifier.role_weight_quantized_and_aligned
#print axioms TyagaVerifier.passed_implies_valid_angles
#print axioms TyagaVerifier.passed_implies_no_antagonist_conflict
#print axioms TyagaVerifier.passed_implies_nonempty_kinematics
#print axioms TyagaVerifier.passed_implies_has_primary_muscle
#print axioms TyagaVerifier.lombard_rf_inhibition_holds
#print axioms TyagaVerifier.gastroc_active_insufficiency_holds
#print axioms TyagaVerifier.seated_ham_stretch_holds
#print axioms TyagaVerifier.triceps_overhead_long_head_holds
#print axioms TyagaVerifier.spinal_stabilization_required_holds
#print axioms TyagaVerifier.free_axial_floor_holds
#print axioms TyagaVerifier.supported_axial_cap_holds
#print axioms TyagaVerifier.status_iff_passed
#print axioms TyagaVerifier.valid_implies_zero_violations
