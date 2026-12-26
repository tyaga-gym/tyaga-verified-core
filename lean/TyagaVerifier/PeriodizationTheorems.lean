import TyagaVerifier.PeriodizationSpec

namespace TyagaVerifier

/-!
# Formal Soundness & Safety Theorems for Periodization, Progression & Autoregulation

28 universally quantified theorems proved in Lean 4 without `sorry`, `admit`, or external libraries
(standard axioms `[propext, Classical.choice, Quot.sound]` only).
-/

/-- 1. DUP v2 staggered stimulus matrix never schedules heavy `S` squat and `S` deadlift in the same week. -/
theorem staggered_stimulus_no_heavy_legs_deadlift_overlap (w : Fin 3) :
    ¬ ((v2Stimulus .legs1 w = .S ∨ v2Stimulus .legs2 w = .S) ∧ v2Stimulus .pull1 w = .S) := by
  have h0 : ¬ ((v2Stimulus .legs1 ⟨0, by decide⟩ = .S ∨ v2Stimulus .legs2 ⟨0, by decide⟩ = .S) ∧ v2Stimulus .pull1 ⟨0, by decide⟩ = .S) := by decide
  have h1 : ¬ ((v2Stimulus .legs1 ⟨1, by decide⟩ = .S ∨ v2Stimulus .legs2 ⟨1, by decide⟩ = .S) ∧ v2Stimulus .pull1 ⟨1, by decide⟩ = .S) := by decide
  have h2 : ¬ ((v2Stimulus .legs1 ⟨2, by decide⟩ = .S ∨ v2Stimulus .legs2 ⟨2, by decide⟩ = .S) ∧ v2Stimulus .pull1 ⟨2, by decide⟩ = .S) := by decide
  rcases w with ⟨i, hi⟩
  match i with
  | 0 => exact h0
  | 1 => exact h1
  | 2 => exact h2
  | n + 3 => omega

/-- 2. DUP v2 staggered stimulus matrix never schedules heavy `S` bench and `S` OHP in the same week. -/
theorem staggered_stimulus_no_heavy_press_overlap (w : Fin 3) :
    ¬ (v2Stimulus .push1 w = .S ∧ v2Stimulus .push2 w = .S) := by
  have h0 : ¬ (v2Stimulus .push1 ⟨0, by decide⟩ = .S ∧ v2Stimulus .push2 ⟨0, by decide⟩ = .S) := by decide
  have h1 : ¬ (v2Stimulus .push1 ⟨1, by decide⟩ = .S ∧ v2Stimulus .push2 ⟨1, by decide⟩ = .S) := by decide
  have h2 : ¬ (v2Stimulus .push1 ⟨2, by decide⟩ = .S ∧ v2Stimulus .push2 ⟨2, by decide⟩ = .S) := by decide
  rcases w with ⟨i, hi⟩
  match i with
  | 0 => exact h0
  | 1 => exact h1
  | 2 => exact h2
  | n + 3 => omega

/-- 3. Every DUP v2 day covers all three stimuli `{H, M, S}` across a 3-week wave. -/
theorem staggered_stimulus_covers_all_three (d : LaidDay) (s : LaidStimulus) :
    ∃ w : Fin 3, v2Stimulus d w = s := by
  cases d <;> cases s
  · exact ⟨⟨0, by decide⟩, rfl⟩
  · exact ⟨⟨2, by decide⟩, rfl⟩
  · exact ⟨⟨1, by decide⟩, rfl⟩
  · exact ⟨⟨2, by decide⟩, rfl⟩
  · exact ⟨⟨1, by decide⟩, rfl⟩
  · exact ⟨⟨0, by decide⟩, rfl⟩
  · exact ⟨⟨1, by decide⟩, rfl⟩
  · exact ⟨⟨2, by decide⟩, rfl⟩
  · exact ⟨⟨0, by decide⟩, rfl⟩
  · exact ⟨⟨1, by decide⟩, rfl⟩
  · exact ⟨⟨0, by decide⟩, rfl⟩
  · exact ⟨⟨2, by decide⟩, rfl⟩
  · exact ⟨⟨0, by decide⟩, rfl⟩
  · exact ⟨⟨2, by decide⟩, rfl⟩
  · exact ⟨⟨1, by decide⟩, rfl⟩
  · exact ⟨⟨2, by decide⟩, rfl⟩
  · exact ⟨⟨0, by decide⟩, rfl⟩
  · exact ⟨⟨1, by decide⟩, rfl⟩

private theorem mem_dedupNat_iff (l : List Nat) (x : Nat) :
    x ∈ dedupNat l ↔ x ∈ l := by
  induction l with
  | nil => simp [dedupNat]
  | cons y ys ih =>
    unfold dedupNat
    cases he : ys.elem y
    · simp only [Bool.false_eq_true, ↓reduceIte, List.mem_cons, ih]
    · simp only [↓reduceIte, List.mem_cons, ih]
      have hy : y ∈ ys := List.elem_iff.mp he
      constructor
      · intro hx; exact Or.inr hx
      · intro hx; rcases hx with rfl | hys
        · exact hy
        · exact hys

private theorem dedupNat_nodup (l : List Nat) : (dedupNat l).Nodup := by
  induction l with
  | nil => simp [dedupNat]
  | cons y ys ih =>
    unfold dedupNat
    cases he : ys.elem y
    · simp only [Bool.false_eq_true, ↓reduceIte, List.nodup_cons]
      refine ⟨?_, ih⟩
      intro hmem
      have hy : y ∈ ys := (mem_dedupNat_iff ys y).mp hmem
      have : ys.elem y = true := List.elem_iff.mpr hy
      rw [this] at he
      cases he
    · simp only [↓reduceIte]
      exact ih

private theorem isDeloadWeek_dedupNat (deloads : List Nat) (raw : Nat) :
    isDeloadWeek (dedupNat deloads) raw = isDeloadWeek deloads raw := by
  unfold isDeloadWeek
  cases h : deloads.elem raw
  · apply Bool.eq_false_iff.mpr
    intro hmem
    have h1 : raw ∈ dedupNat deloads := List.elem_iff.mp hmem
    have h2 : raw ∈ deloads := (mem_dedupNat_iff deloads raw).mp h1
    have h3 : deloads.elem raw = true := List.elem_iff.mpr h2
    rw [h3] at h
    cases h
  · have h1 : raw ∈ deloads := List.elem_iff.mp h
    have h2 : raw ∈ dedupNat deloads := (mem_dedupNat_iff deloads raw).mpr h1
    exact List.elem_iff.mpr h2

private theorem deloadsBefore_zero (deloads : List Nat) :
    deloadsBefore deloads 0 = 0 := by
  unfold deloadsBefore
  induction deloads with
  | nil => rfl
  | cons d rest ih =>
    simp only [List.filter_cons, Nat.not_lt_zero, decide_false, Bool.false_eq_true, ↓reduceIte]
    exact ih

private theorem deloadsBefore_mono (deloads : List Nat) {a b : Nat} (h : a ≤ b) :
    deloadsBefore deloads a ≤ deloadsBefore deloads b := by
  unfold deloadsBefore
  induction deloads with
  | nil => simp
  | cons d rest ih =>
    simp only [List.filter_cons]
    by_cases ha : d < a
    · have hb : d < b := Nat.lt_of_lt_of_le ha h
      simp [ha, hb]
      omega
    · by_cases hb : d < b
      · simp [ha, hb]
        omega
      · simp [ha, hb]
        exact ih

private theorem filter_lt_succ_of_not_mem (d : Nat) (rest : List Nat) (hnd : d ∉ rest) :
    rest.filter (fun w => decide (w < d + 1)) = rest.filter (fun w => decide (w < d)) := by
  induction rest with
  | nil => rfl
  | cons x xs ih =>
    simp only [List.mem_cons, not_or] at hnd
    have hlt : decide (x < d + 1) = decide (x < d) := by
      by_cases h1 : x < d
      · have h2 : x < d + 1 := Nat.lt_succ_of_lt h1
        simp [h1, h2]
      · have h2 : ¬ (x < d + 1) := by omega
        simp [h1, h2]
    simp only [List.filter_cons, hlt]
    cases decide (x < d)
    · simp only [Bool.false_eq_true, ↓reduceIte]
      exact ih hnd.2
    · simp only [↓reduceIte, ih hnd.2]

private theorem deloadsBefore_step_le (deloads : List Nat) (hnd : deloads.Nodup) (raw : Nat) :
    deloadsBefore deloads (raw + 1) ≤ deloadsBefore deloads raw + 1 := by
  unfold deloadsBefore
  induction deloads with
  | nil => simp
  | cons d rest ih =>
    simp only [List.nodup_cons] at hnd
    simp only [List.filter_cons]
    by_cases h1 : d < raw
    · have h2 : d < raw + 1 := Nat.lt_succ_of_lt h1
      simp [h1, h2]
      have ih' := ih hnd.2
      omega
    · by_cases h2 : d < raw + 1
      · have hdeq : d = raw := by omega
        subst hdeq
        simp [h1, h2]
        rw [filter_lt_succ_of_not_mem d rest hnd.1]
        omega
      · simp [h1, h2]
        exact ih hnd.2

private theorem deloadsBefore_step_nonDeload (deloads : List Nat) (raw : Nat)
    (hnd : isDeloadWeek deloads raw = false) :
    deloadsBefore deloads (raw + 1) = deloadsBefore deloads raw := by
  unfold isDeloadWeek at hnd
  unfold deloadsBefore
  induction deloads with
  | nil => rfl
  | cons d rest ih =>
    simp only [List.elem_cons] at hnd
    cases heq : (raw == d)
    · simp only [heq] at hnd
      have hne : d ≠ raw := fun hd => Bool.false_ne_true (heq.symm.trans (beq_iff_eq.mpr hd.symm))
      have ih' := ih hnd
      have hlt : decide (d < raw + 1) = decide (d < raw) := by
        by_cases h1 : d < raw
        · have h2 : d < raw + 1 := Nat.lt_succ_of_lt h1
          simp [h1, h2]
        · have h2 : ¬ (d < raw + 1) := by omega
          simp [h1, h2]
      simp only [List.filter_cons, hlt]
      cases decide (d < raw)
      · simp only [Bool.false_eq_true, ↓reduceIte]
        exact ih'
      · simp only [↓reduceIte, List.length_cons]
        omega
    · simp [heq] at hnd

private theorem deloadsBefore_step_deload (deloads : List Nat) (raw : Nat)
    (hd : isDeloadWeek deloads raw = true) :
    deloadsBefore deloads (raw + 1) ≥ deloadsBefore deloads raw + 1 := by
  unfold isDeloadWeek at hd
  unfold deloadsBefore
  induction deloads with
  | nil => simp at hd
  | cons d rest ih =>
    simp only [List.elem_cons] at hd
    cases heq : (raw == d)
    · simp only [heq] at hd
      have ih' := ih hd
      simp only [List.filter_cons]
      by_cases h1 : d < raw
      · have h2 : d < raw + 1 := Nat.lt_succ_of_lt h1
        simp [h1, h2]
        omega
      · by_cases h2 : d < raw + 1
        · simp [h1, h2]
          omega
        · simp [h1, h2]
          exact ih'
    · have hdr : d = raw := (beq_iff_eq.mp heq).symm
      subst hdr
      have h1 : ¬ (d < d) := Nat.lt_irrefl d
      have h2 : d < d + 1 := Nat.lt_succ_self d
      have hmono := deloadsBefore_mono rest (show d ≤ d + 1 by omega)
      unfold deloadsBefore at hmono
      simp only [List.filter_cons, h1, h2, decide_false, decide_true, Bool.false_eq_true, ↓reduceIte,
        List.length_cons]
      omega

private theorem deloadsBefore_le_length (deloads : List Nat) (raw : Nat) :
    deloadsBefore deloads raw ≤ deloads.length := by
  unfold deloadsBefore
  exact List.length_filter_le _ _

private theorem rawWeekScan_spec (deloads : List Nat) (hNodup : deloads.Nodup) (target : Nat) :
    ∀ (fuel passed raw : Nat),
      passed ≤ target →
      raw = passed + deloadsBefore deloads raw →
      fuel ≥ (deloads.length - deloadsBefore deloads raw) + (target - passed) + 1 →
      let res := rawWeekScan deloads target fuel passed raw
      isDeloadWeek deloads res = false ∧
      res = target + deloadsBefore deloads res ∧
      res ≥ raw := by
  intro fuel
  induction fuel with
  | zero =>
    intro passed raw _ _ hfuel
    omega
  | succ k ih =>
    intro passed raw hle hinv hfuel
    dsimp only [rawWeekScan]
    cases hdel : isDeloadWeek deloads raw
    · simp only [Bool.false_eq_true, ↓reduceIte]
      by_cases hhit : passed == target
      · have hpeq : passed = target := beq_iff_eq.mp hhit
        subst hpeq
        simp only [hhit, ↓reduceIte]
        exact ⟨hdel, hinv, Nat.le_refl _⟩
      · have hplt : passed < target := by
          have hpne : passed ≠ target := fun heq => hhit (beq_iff_eq.mpr heq)
          omega
        simp only [hhit, Bool.false_eq_true, ↓reduceIte]
        have hstep := deloadsBefore_step_nonDeload deloads raw hdel
        have hinv' : raw + 1 = (passed + 1) + deloadsBefore deloads (raw + 1) := by omega
        have hlen := deloadsBefore_le_length deloads (raw + 1)
        have hfuel' : k ≥ (deloads.length - deloadsBefore deloads (raw + 1)) + (target - (passed + 1)) + 1 := by
          omega
        have ⟨h1, h2, h3⟩ := ih (passed + 1) (raw + 1) hplt hinv' hfuel'
        exact ⟨h1, h2, by omega⟩
    · simp only [↓reduceIte]
      have hstep := deloadsBefore_step_deload deloads raw hdel
      have hleStep := deloadsBefore_step_le deloads hNodup raw
      have hinv' : raw + 1 = passed + deloadsBefore deloads (raw + 1) := by omega
      have hlen := deloadsBefore_le_length deloads (raw + 1)
      have hfuel' : k ≥ (deloads.length - deloadsBefore deloads (raw + 1)) + (target - passed) + 1 := by
        omega
      have ⟨h1, h2, h3⟩ := ih passed (raw + 1) hle hinv' hfuel'
      exact ⟨h1, h2, by omega⟩

/-- 4. UNCONDITIONAL schedule safety: `rawWeekStart` NEVER lands on a deload week for ANY `deloads` (even with `0 ∈ deloads`, consecutive deloads, or duplicates) and ANY `target : Nat`. -/
theorem rawWeekStart_not_deload (deloads : List Nat) (target : Nat) :
    isDeloadWeek deloads (rawWeekStart deloads target) = false := by
  rw [← isDeloadWeek_dedupNat]
  unfold rawWeekStart
  dsimp only
  cases hempty : (dedupNat deloads).isEmpty
  · simp only [Bool.false_eq_true, ↓reduceIte]
    have hb0 := deloadsBefore_zero (dedupNat deloads)
    exact (rawWeekScan_spec (dedupNat deloads) (dedupNat_nodup deloads) target
      ((dedupNat deloads).length + target + 2) 0 0 (Nat.zero_le _) (by omega) (by omega)).1
  · have heq : dedupNat deloads = [] := List.isEmpty_iff.mp hempty
    simp [heq, isDeloadWeek]

/-- 5. UNCONDITIONAL bijection: every working week `w < 9` (including `w = 0`) maps back to itself via `weekPosition deloads (rawWeekStart deloads w) = w`. -/
theorem rawWeekStart_preserves_working_weeks (deloads : List Nat) (w : Nat) (hw : w < 9) :
    weekPosition deloads (rawWeekStart deloads w) = w := by
  unfold rawWeekStart weekPosition LAID_WEEKS
  dsimp only
  by_cases hempty : (dedupNat deloads).isEmpty = true
  · have heq : dedupNat deloads = [] := List.isEmpty_iff.mp hempty
    simp [heq, isDeloadWeek, deloadsBefore]
    omega
  · have hne : (dedupNat deloads).isEmpty = false := Bool.eq_false_iff.mpr hempty
    simp only [hne, Bool.false_eq_true, ↓reduceIte]
    have hb0 := deloadsBefore_zero (dedupNat deloads)
    have ⟨h1, h2, _⟩ := rawWeekScan_spec (dedupNat deloads) (dedupNat_nodup deloads) w
      ((dedupNat deloads).length + w + 2) 0 0 (Nat.zero_le _) (by omega) (by omega)
    simp only [h1, Bool.false_eq_true, ↓reduceIte]
    omega

/-- 6. Monotonicity in RIR: higher reserve (`rir2 ≥ rir1`) NEVER disqualifies an accessory upgrade (`upgradeAllowed`). -/
theorem upgradeAllowed_rir_monotone
    (nm ns tr comp hasRir : Bool) (rir1 rir2 targetRir : Nat)
    (hok : upgradeAllowedBool nm ns tr comp hasRir rir1 targetRir = true)
    (hle : rir1 ≤ rir2) :
    upgradeAllowedBool nm ns tr comp hasRir rir2 targetRir = true := by
  unfold upgradeAllowedBool at hok ⊢
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hok ⊢
  exact ⟨hok.1, Nat.le_trans hok.2 hle⟩

/-- 7. Zero RIR (`actualRirTenths = 0`) never satisfies `upgradeAllowed`. -/
theorem upgradeAllowed_zero_rir_rejected
    (nm ns tr comp : Bool) (targetRir : Nat) :
    upgradeAllowedBool nm ns tr comp true 0 targetRir = false := by
  unfold upgradeAllowedBool
  simp

/-- 8. Week-1 baseline comparability: unprescribed non-percentage sets (`targetLoadCg = 0`, `tmPresent = false`) with `actualLoadCg > 0` are comparable. -/
theorem loadComparable_week1_baseline
    (isLoadable : Bool) (actualLoadCg : Nat) (hpos : actualLoadCg > 0) :
    loadComparableBool true false isLoadable 0 actualLoadCg = isLoadable := by
  unfold loadComparableBool
  have hne : (actualLoadCg == 0) = false := beq_false_of_ne (by omega)
  simp [hne, hpos]

/-- 9. `EquipmentStepPolicy.classifyJumpCg` ALWAYS respects the physiological rep cap. -/
theorem classifyJump_respects_repCap
    (deltaCg baselineCg baseRepMin baseRepMax repCap : Nat)
    (hRange : 1 ≤ baseRepMin ∧ baseRepMin ≤ baseRepMax ∧ baseRepMax ≤ repCap) :
    (classifyJumpCg deltaCg baselineCg baseRepMin baseRepMax repCap).effectiveRepMax ≤ repCap := by
  unfold classifyJumpCg
  rcases hRange with ⟨h1, h2, h3⟩
  have hcm : max 1 baseRepMin = baseRepMin := Nat.max_eq_right h1
  have hcx : max baseRepMin baseRepMax = baseRepMax := Nat.max_eq_right h2
  have hcc : max baseRepMax repCap = repCap := Nat.max_eq_right h3
  dsimp only
  rw [hcm, hcx, hcc]
  repeat' split
  all_goals (simp only; omega)

/-- 10. Physiological rep cap invariant: `adaptAuxSetTarget` NEVER exceeds `repCap` (eliminates 200-rep runaway bug). -/
theorem adaptAux_respects_repCap
    (loadMode : LoadMode)
    (repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount : Nat)
    (allowProgress upgradeAllowed hasExplicitRir : Bool)
    (actualRirTenths : Nat)
    (notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex : Bool)
    (hRange : repMin ≤ baseRepMax ∧ baseRepMax ≤ repCap) :
    (adaptAuxSetTarget loadMode repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount
      allowProgress upgradeAllowed hasExplicitRir actualRirTenths
      notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex).2.1 ≤ repCap := by
  unfold adaptAuxSetTarget
  rcases hRange with ⟨h1, h2⟩
  have hcc : max baseRepMax repCap = repCap := Nat.max_eq_right h2
  dsimp only
  rw [hcc]
  repeat' split
  all_goals (simp only; omega)

/-- 11. Non-wave double progression NEVER clamps achieved clean reps (`repMin ≤ prevReps ≤ repCap`, including `15+`) down when weight stays unchanged. -/
theorem adaptAux_no_rep_regression_at_same_load
    (loadMode : LoadMode)
    (repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount : Nat)
    (allowProgress upgradeAllowed hasExplicitRir : Bool)
    (actualRirTenths : Nat)
    (notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex : Bool)
    (hAllow : allowProgress = true)
    (hRir : hasExplicitRir = true ∧ actualRirTenths ≥ 10)
    (hClean : notSuppressed = true ∧ notShortRest = true)
    (hPrev : prevReps ≥ repMin ∧ prevReps ≤ repCap ∧ baseRepMax ≤ repCap)
    (hSameLoad :
      (adaptAuxSetTarget loadMode repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount
        allowProgress upgradeAllowed hasExplicitRir actualRirTenths
        notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex).1 = prevLoadCg) :
    (adaptAuxSetTarget loadMode repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount
      allowProgress upgradeAllowed hasExplicitRir actualRirTenths
      notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex).2.1 ≥ prevReps := by
  unfold adaptAuxSetTarget at hSameLoad ⊢
  dsimp only at hSameLoad ⊢
  rcases hRir with ⟨hExp, hRir10⟩
  rcases hClean with ⟨hNSup, hNShort⟩
  rcases hPrev with ⟨hPrevGe, hPrevLe, hMaxLe⟩
  have hcc : max baseRepMax repCap = repCap := Nat.max_eq_right hMaxLe
  rw [hcc] at hSameLoad ⊢
  split at hSameLoad
  · next hGroup =>
    simp only [hGroup, ↓reduceIte]
    split at hSameLoad
    · next hLad =>
      simp only [hLad, ↓reduceIte]
      split at hSameLoad
      · next hSet0 =>
        simp only [hSet0, ↓reduceIte] at hSameLoad ⊢
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hSet0
        cases loadMode <;> simp [isHarderStep] at hSet0 <;> omega
      · next hNotSet0 =>
        simp only [hNotSet0, Bool.false_eq_true, ↓reduceIte]
        omega
    · next hNotLad =>
      simp only [hNotLad, Bool.false_eq_true, ↓reduceIte]
      split at hSameLoad
      · next hCanJump =>
        simp only [hCanJump, ↓reduceIte] at hSameLoad ⊢
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hCanJump
        cases loadMode <;> simp [isHarderStep] at hCanJump <;> omega
      · next hNoJump =>
        simp only [hNoJump, Bool.false_eq_true, ↓reduceIte]
        omega
  · next hNotGroup =>
    simp only [hNotGroup, Bool.false_eq_true, ↓reduceIte]
    have hNotEarly :
        (isEarlyIndex && decide (prevReps < repMin) && hasExplicitRir &&
          decide (actualRirTenths == 0) && trustedRest && comparable) = false := by
      have hnz : (actualRirTenths == 0) = false := beq_false_of_ne (by omega)
      simp [hnz]
    simp only [hNotEarly, Bool.false_eq_true, ↓reduceIte]
    split
    · next hStepUp =>
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hStepUp
      simp only
      omega
    · next hNotStepUp =>
      have hKeep :
          (allowProgress && decide (prevReps ≥ repMin) && hasExplicitRir &&
            decide (actualRirTenths ≥ 10) && notSuppressed && notShortRest) = true := by
        simp [hAllow, hPrevGe, hExp, hRir10, hNSup, hNShort]
      simp only [hKeep, ↓reduceIte]
      omega

/-- 12. Whenever `adaptAuxSetTarget` makes load strictly harder (higher weight for external/addedBw, or LOWER assistance for `assistedBw`), target reps ALWAYS reset to `repMin`. -/
theorem adaptAux_harder_step_resets_to_repMin
    (loadMode : LoadMode)
    (repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount : Nat)
    (allowProgress upgradeAllowed hasExplicitRir : Bool)
    (actualRirTenths : Nat)
    (notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex : Bool)
    (hLowerNotHarder : isHarderStep loadMode prevLoadCg lowerLoadCg = false)
    (hHarder :
      isHarderStep loadMode prevLoadCg
        (adaptAuxSetTarget loadMode repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount
          allowProgress upgradeAllowed hasExplicitRir actualRirTenths
          notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex).1 = true) :
    (adaptAuxSetTarget loadMode repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount
      allowProgress upgradeAllowed hasExplicitRir actualRirTenths
      notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex).2.1 = repMin := by
  have hSelfFalse : isHarderStep loadMode prevLoadCg prevLoadCg = false := by
    cases loadMode <;> simp [isHarderStep]
  unfold adaptAuxSetTarget at hHarder ⊢
  dsimp only at hHarder ⊢
  split at hHarder
  · next h1 =>
    simp only [h1, ↓reduceIte]
    split at hHarder
    · next h2 =>
      simp only [h2, ↓reduceIte]
      split at hHarder
      · next h3 => simp [h3]
      · next h3 => simp [hSelfFalse] at hHarder
    · next h2 =>
      simp only [h2]
      split at hHarder
      · next h3 => simp [h3]
      · next h3 => simp [hSelfFalse] at hHarder
  · next h1 =>
    simp only [h1]
    split at hHarder
    · simp [hLowerNotHarder] at hHarder
    · split at hHarder
      · simp [hSelfFalse] at hHarder
      · split at hHarder
        · simp [hSelfFalse] at hHarder
        · simp [hSelfFalse] at hHarder

/-- 13. `assisted_bodyweight` duality: when `adaptAuxSetTarget` progresses an assisted exercise (`lowerLoadCg ≥ prevLoadCg`), assistance strictly decreases (`outLoad < prevLoadCg`), net effective load `bw - outLoad` strictly increases, and reps reset to `repMin`. -/
theorem assisted_upgrade_strictly_lowers_assistance
    (repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount bwCg : Nat)
    (allowProgress upgradeAllowed hasExplicitRir : Bool)
    (actualRirTenths : Nat)
    (notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex : Bool)
    (hLowerGe : prevLoadCg ≤ lowerLoadCg)
    (hPrevLeBw : prevLoadCg ≤ bwCg)
    (hMoved :
      (adaptAuxSetTarget .assistedBw repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount
        allowProgress upgradeAllowed hasExplicitRir actualRirTenths
        notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex).1 < prevLoadCg) :
    let res := adaptAuxSetTarget .assistedBw repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount
      allowProgress upgradeAllowed hasExplicitRir actualRirTenths
      notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex
    res.1 < prevLoadCg ∧ bwCg - res.1 > bwCg - prevLoadCg ∧ res.2.1 = repMin := by
  have hL : isHarderStep .assistedBw prevLoadCg lowerLoadCg = false := by
    simp [isHarderStep]; omega
  have hH : isHarderStep .assistedBw prevLoadCg
      (adaptAuxSetTarget .assistedBw repMin baseRepMax repCap prevReps prevLoadCg nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount
        allowProgress upgradeAllowed hasExplicitRir actualRirTenths
        notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex).1 = true := by
    simp [isHarderStep, hMoved]
  have hReps := adaptAux_harder_step_resets_to_repMin .assistedBw repMin baseRepMax repCap prevReps prevLoadCg
    nextStepLoadCg deltaCg baselineCg lowerLoadCg setIndex workingCount allowProgress upgradeAllowed hasExplicitRir
    actualRirTenths notSuppressed notShortRest trustedRest comparable groupReady isEarlyIndex hL hH
  exact ⟨hMoved, by omega, hReps⟩

/-- 14. Piecewise-rational `PW_45` factor is monotonically non-decreasing in effective reps. -/
theorem pw45Factor10_mono {a b : Nat} (hle : a ≤ b) :
    pw45Factor10 a ≤ pw45Factor10 b := by
  unfold pw45Factor10
  split <;> split <;> omega

/-- 15. `PW_45` factor is strictly positive (`≥ 900`). -/
theorem pw45Factor10_pos (r10 : Nat) : pw45Factor10 r10 ≥ 900 := by
  unfold pw45Factor10
  split <;> omega

private theorem clampWaveRatio_bounds (num den : Nat) (hDen : den > 0) :
    let r := clampWaveRatio num den
    r.2 > 0 ∧ 18 * r.2 ≤ 25 * r.1 ∧ 4 * r.1 ≤ 5 * r.2 := by
  unfold clampWaveRatio
  split
  · dsimp only; omega
  · split
    · dsimp only; omega
    · dsimp only; omega

private theorem clampWaveRatio_le_one (num den : Nat) (hDen : den > 0) (hle : num ≤ den) :
    let r := clampWaveRatio num den
    r.2 > 0 ∧ r.1 ≤ r.2 := by
  unfold clampWaveRatio
  split
  · dsimp only; omega
  · split
    · dsimp only; omega
    · dsimp only; omega

private theorem waveLoadSnap_mul_le (prevCg num den step minLoadCg : Nat) :
    waveLoadSnap prevCg num den step minLoadCg * den ≤ max (prevCg * num) (prevCg * den) := by
  unfold waveLoadSnap
  dsimp only
  let floorCg := (prevCg * num) / (den * step) * step
  let minBounded := if (decide (minLoadCg > 0) && decide (floorCg < minLoadCg)) = true then minLoadCg else floorCg
  change (if (decide (minBounded * den ≤ prevCg * num) && decide (25 * minBounded ≥ 18 * prevCg)) = true then
      minBounded
    else if (decide (25 * floorCg ≥ 18 * prevCg) && decide (floorCg * den ≤ prevCg * num)) = true then
      floorCg
    else prevCg) * den ≤ max (prevCg * num) (prevCg * den)
  by_cases h1 : (decide (minBounded * den ≤ prevCg * num) && decide (25 * minBounded ≥ 18 * prevCg)) = true
  · simp only [h1, ↓reduceIte]
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h1
    omega
  · simp only [h1, Bool.false_eq_true, ↓reduceIte]
    by_cases h2 : (decide (25 * floorCg ≥ 18 * prevCg) && decide (floorCg * den ≤ prevCg * num)) = true
    · simp only [h2, ↓reduceIte]
      simp only [Bool.and_eq_true, decide_eq_true_eq] at h2
      omega
    · simp only [h2, Bool.false_eq_true, ↓reduceIte]
      omega

/-- 16. Zero IEEE-754 drift in `waveLoad`: at equal effective reps (`effPrev10 = effTarg10`) and step-aligned `prevCg = k * stepCg`, `waveLoadSpec` returns `prevCg` EXACTLY. -/
theorem waveLoad_identity_at_equal_eff
    (k stepCg prevReps rir10 targetReps targetRir10 minLoadCg : Nat)
    (hStepPos : stepCg > 0)
    (hMinLe : minLoadCg ≤ k * stepCg)
    (hEqEff : min 220 (prevReps * 10 + min rir10 40) = max 10 (targetReps * 10 + targetRir10)) :
    (waveLoadSpec (k * stepCg) prevReps rir10 targetReps targetRir10 stepCg minLoadCg).2.2 = k * stepCg := by
  unfold waveLoadSpec
  dsimp only
  have hStepMax : max 1 stepCg = stepCg := Nat.max_eq_right hStepPos
  rw [hStepMax, hEqEff]
  let f := pw45Factor10 (max 10 (targetReps * 10 + targetRir10))
  have hfPos : f > 0 := by
    have := pw45Factor10_pos (max 10 (targetReps * 10 + targetRir10))
    omega
  have hNum : (if (rir10 == 0 && decide (f > f)) = true then f else f) = f := by simp
  have hRatio : clampWaveRatio f f = (f, f) := by
    unfold clampWaveRatio
    have hLo : ¬ (25 * f < 18 * f) := by omega
    have hHi : ¬ (4 * f > 5 * f) := by omega
    simp [hLo, hHi]
  change waveLoadSnap (k * stepCg)
    (clampWaveRatio (if (rir10 == 0 && decide (f > f)) = true then f else f) f).1
    (clampWaveRatio (if (rir10 == 0 && decide (f > f)) = true then f else f) f).2
    stepCg minLoadCg = k * stepCg
  rw [hNum, hRatio]
  unfold waveLoadSnap
  dsimp only
  have hDiv : k * stepCg * f / (f * stepCg) = k := by
    have hMul : k * stepCg * f = k * (f * stepCg) := by
      calc k * stepCg * f = k * (stepCg * f) := Nat.mul_assoc k stepCg f
        _ = k * (f * stepCg) := by rw [Nat.mul_comm stepCg f]
    rw [hMul]
    exact Nat.mul_div_cancel k (Nat.mul_pos hfPos hStepPos)
  rw [hDiv]
  have hMinCond : (decide (minLoadCg > 0) && decide (k * stepCg < minLoadCg)) = false := by
    by_cases hm : minLoadCg > 0 <;> simp [hm] <;> omega
  simp only [hMinCond, Bool.false_eq_true, ↓reduceIte]
  have hB2 : 25 * (k * stepCg) ≥ 18 * (k * stepCg) := by omega
  simp [hB2]

/-- 17. `waveLoad` failure safety: at `rir10 = 0`, `waveLoadSpec` NEVER increases load above `prevCg`. -/
theorem waveLoad_failure_never_increases
    (prevCg prevReps targetReps targetRir10 stepCg minLoadCg : Nat) :
    (waveLoadSpec prevCg prevReps 0 targetReps targetRir10 stepCg minLoadCg).2.2 ≤ prevCg := by
  unfold waveLoadSpec
  dsimp only
  let rawNum := pw45Factor10 (min 220 (prevReps * 10 + min 0 40))
  let den := pw45Factor10 (max 10 (targetReps * 10 + targetRir10))
  have hDenPos : den > 0 := by
    have := pw45Factor10_pos (max 10 (targetReps * 10 + targetRir10))
    omega
  let num := if (0 == 0 && decide (rawNum > den)) = true then den else rawNum
  have hNumLe : num ≤ den := by
    show (if (0 == 0 && decide (rawNum > den)) = true then den else rawNum) ≤ den
    by_cases hgt : rawNum > den <;> simp [hgt] <;> omega
  have ⟨hrDenPos, hrLe⟩ := clampWaveRatio_le_one num den hDenPos hNumLe
  have hSnap := waveLoadSnap_mul_le prevCg (clampWaveRatio num den).1 (clampWaveRatio num den).2 (max 1 stepCg) minLoadCg
  have hProdLe : prevCg * (clampWaveRatio num den).1 ≤ prevCg * (clampWaveRatio num den).2 :=
    Nat.mul_le_mul_left prevCg hrLe
  have hMaxEq : max (prevCg * (clampWaveRatio num den).1) (prevCg * (clampWaveRatio num den).2) =
      prevCg * (clampWaveRatio num den).2 := Nat.max_eq_right hProdLe
  rw [hMaxEq] at hSnap
  exact Nat.le_of_mul_le_mul_right hSnap hrDenPos

/-- 18. `waveLoad` upper clamp invariant: `waveLoadSpec` NEVER exceeds `+25%` of `prevCg` (`4 * out ≤ 5 * prevCg`). -/
theorem waveLoad_within_upper_clamp
    (prevCg prevReps rir10 targetReps targetRir10 stepCg minLoadCg : Nat) :
    4 * (waveLoadSpec prevCg prevReps rir10 targetReps targetRir10 stepCg minLoadCg).2.2 ≤ 5 * prevCg := by
  unfold waveLoadSpec
  dsimp only
  let rawNum := pw45Factor10 (min 220 (prevReps * 10 + min rir10 40))
  let den := pw45Factor10 (max 10 (targetReps * 10 + targetRir10))
  have hDenPos : den > 0 := by
    have := pw45Factor10_pos (max 10 (targetReps * 10 + targetRir10))
    omega
  let num := if (rir10 == 0 && decide (rawNum > den)) = true then den else rawNum
  have ⟨hrDenPos, _, hrHi⟩ := clampWaveRatio_bounds num den hDenPos
  have hSnap := waveLoadSnap_mul_le prevCg (clampWaveRatio num den).1 (clampWaveRatio num den).2 (max 1 stepCg) minLoadCg
  let out := waveLoadSnap prevCg (clampWaveRatio num den).1 (clampWaveRatio num den).2 (max 1 stepCg) minLoadCg
  have h4Mul : 4 * (out * (clampWaveRatio num den).2) ≤ 4 * max (prevCg * (clampWaveRatio num den).1) (prevCg * (clampWaveRatio num den).2) :=
    Nat.mul_le_mul_left 4 hSnap
  have hCase1 : 4 * (prevCg * (clampWaveRatio num den).1) ≤ 5 * prevCg * (clampWaveRatio num den).2 := by
    have h1 := Nat.mul_le_mul_left prevCg hrHi
    calc 4 * (prevCg * (clampWaveRatio num den).1) = prevCg * (4 * (clampWaveRatio num den).1) := by rw [Nat.mul_left_comm]
      _ ≤ prevCg * (5 * (clampWaveRatio num den).2) := h1
      _ = 5 * prevCg * (clampWaveRatio num den).2 := by rw [Nat.mul_left_comm, Nat.mul_assoc]
  have hCase2 : 4 * (prevCg * (clampWaveRatio num den).2) ≤ 5 * prevCg * (clampWaveRatio num den).2 := by
    have h1 : 4 * prevCg ≤ 5 * prevCg := by omega
    have h2 := Nat.mul_le_mul_right (clampWaveRatio num den).2 h1
    simpa [Nat.mul_assoc] using h2
  have hBound : 4 * max (prevCg * (clampWaveRatio num den).1) (prevCg * (clampWaveRatio num den).2) ≤
      5 * prevCg * (clampWaveRatio num den).2 := by
    by_cases hle : prevCg * (clampWaveRatio num den).1 ≤ prevCg * (clampWaveRatio num den).2
    · rw [Nat.max_eq_right hle]; exact hCase2
    · rw [Nat.max_eq_left (Nat.le_of_not_ge hle)]; exact hCase1
  have hFinal : (4 * out) * (clampWaveRatio num den).2 ≤ (5 * prevCg) * (clampWaveRatio num den).2 := by
    calc (4 * out) * (clampWaveRatio num den).2 = 4 * (out * (clampWaveRatio num den).2) := Nat.mul_assoc 4 out _
      _ ≤ 5 * prevCg * (clampWaveRatio num den).2 := Nat.le_trans h4Mul hBound
  exact Nat.le_of_mul_le_mul_right hFinal hrDenPos

/-- 19. 5-state `restAdvice` safety: `short`, `long`, and Set 2+ `unknown` rest NEVER allow an automatic weight-increase button. -/
theorem restAdvice_blocks_short_long_unknown
    (state : RestState) (isPercentLift : Bool) (rir10 jumpDeltaCg baselineCg : Nat)
    (hState : state = .short ∨ state = .long ∨ state = .unknown) :
    restAdviceAllowsAutoIncrease state isPercentLift rir10 jumpDeltaCg baselineCg = false := by
  unfold restAdviceAllowsAutoIncrease
  rcases hState with rfl | rfl | rfl <;> cases isPercentLift <;> rfl

/-- 20. 5-state `restAdvice` jump cap: whenever an automatic intra-session weight increase is allowed, the step never exceeds `15%`. -/
theorem restAdvice_intra_jump_bounded_15pct
    (state : RestState) (isPercentLift : Bool) (rir10 jumpDeltaCg baselineCg : Nat)
    (hok : restAdviceAllowsAutoIncrease state isPercentLift rir10 jumpDeltaCg baselineCg = true) :
    jumpDeltaCg * 1000 ≤ 150 * baselineCg ∧ isPercentLift = false ∧ rir10 ≥ 20 := by
  unfold restAdviceAllowsAutoIncrease at hok
  cases isPercentLift
  · simp only [Bool.false_eq_true, ↓reduceIte] at hok
    cases state
    · simp only [Bool.and_eq_true, decide_eq_true_eq] at hok
      exact ⟨hok.2, rfl, hok.1.1.1⟩
    · simp only [Bool.and_eq_true, decide_eq_true_eq] at hok
      exact ⟨hok.2, rfl, hok.1.1.1⟩
    · cases hok
    · cases hok
    · cases hok
  · simp at hok

/-- 21. TM hysteresis: a single positive session (`posStreak = 0`, `!isCycleEndTest`) NEVER triggers an immediate TM increase. -/
theorem tmUpdate_single_session_no_immediate_increase
    (pDelta100 : Int) (negStreak : Nat) :
    (evaluateTmUpdateSpec pDelta100 0 negStreak false).status ≠ .increased := by
  unfold evaluateTmUpdateSpec
  dsimp only
  by_cases h1 : pDelta100 ≥ 150
  · simp [h1]
  · by_cases h2 : pDelta100 < -250
    · simp [h1, h2]
    · by_cases h3 : pDelta100 < -100
      · simp only [h1, h2, h3, ↓reduceIte]
        by_cases h4 : negStreak + 1 ≥ 2 <;> simp [h4]
      · simp [h1, h2, h3]

/-- 22. TM update status and change-percentage direction are strictly coherent. -/
theorem tmUpdate_direction_coherent
    (pDelta100 : Int) (posStreak negStreak : Nat) (isCycleEndTest : Bool) :
    let res := evaluateTmUpdateSpec pDelta100 posStreak negStreak isCycleEndTest
    (res.status = .increased → res.changePctBp > 0) ∧
    (res.status = .decreased → res.changePctBp < 0) ∧
    ((res.status = .hold ∨ res.status = .pending_increase ∨ res.status = .pending_decrease) →
      res.changePctBp = 0) := by
  unfold evaluateTmUpdateSpec
  dsimp only
  by_cases h1 : pDelta100 ≥ 150
  · simp only [h1, ↓reduceIte]
    by_cases h2 : (isCycleEndTest || decide (posStreak + 1 ≥ 2)) = true
    · by_cases h3 : pDelta100 ≥ 300 <;> (simp_all; try omega)
    · by_cases h3 : pDelta100 ≥ 300 <;> (simp_all; try omega)
  · by_cases h2 : pDelta100 < -250
    · simp [h1, h2]
    · by_cases h3 : pDelta100 < -100
      · simp only [h1, h2, h3, ↓reduceIte]
        by_cases h4 : negStreak + 1 ≥ 2 <;> simp [h4]
      · simp [h1, h2, h3]

/-- 23. DUP v2 TM state-machine vetoes: `JointGuard` or a manual reset (`resetWeek ≥ fromWeek`) unconditionally blocks any TM change. -/
theorem v2Tm_jointGuard_and_reset_veto
    (fromWeek : Nat) (inDeload hasOldStage : Bool) (oldStageHalfKg : Nat) (hasPreviousPair : Bool)
    (resetWeek : Int) (jointGuardBlocked fatigueBlocked : Bool) (confirmedDir : ConfirmedDir)
    (needsConfirmation automatic deficit : Bool) (minGainBp minDelta100 : Int)
    (currentTmHalfKg maxJumpBp : Nat) (peakJumpBlocked : Bool)
    (hVeto : jointGuardBlocked = true ∨ resetWeek ≥ (fromWeek : Int)) :
    (v2TmLiftDecisionSpec fromWeek inDeload hasOldStage oldStageHalfKg hasPreviousPair resetWeek
      jointGuardBlocked fatigueBlocked confirmedDir needsConfirmation automatic deficit
      minGainBp minDelta100 currentTmHalfKg maxJumpBp peakJumpBlocked).1 = .unchanged := by
  unfold v2TmLiftDecisionSpec
  rcases hVeto with hJG | hRst
  · simp [hJG]
  · by_cases hJG : jointGuardBlocked = true
    · simp [hJG]
    · by_cases hDel : (inDeload && !hasOldStage) = true
      · simp [hJG, hDel]
      · simp [hJG, hDel, hRst]

/-- 24. DUP v2 TM deficit & fatigue safety: in calorie deficit with `< 3%` gain (`minGainBp < 300`) OR active fatigue veto (`fatigueBlocked`), a new TM increase cannot fire. -/
theorem v2Tm_deficit_and_fatigue_block_new_increase
    (fromWeek : Nat) (inDeload hasOldStage : Bool) (oldStageHalfKg : Nat)
    (resetWeek : Int) (jointGuardBlocked fatigueBlocked : Bool) (confirmedDir : ConfirmedDir)
    (needsConfirmation automatic deficit : Bool) (minGainBp minDelta100 : Int)
    (currentTmHalfKg maxJumpBp : Nat) (peakJumpBlocked : Bool)
    (hBlock : fatigueBlocked = true ∨ (deficit = true ∧ minGainBp < 300)) :
    (v2TmLiftDecisionSpec fromWeek inDeload hasOldStage oldStageHalfKg false resetWeek
      jointGuardBlocked fatigueBlocked confirmedDir needsConfirmation automatic deficit
      minGainBp minDelta100 currentTmHalfKg maxJumpBp peakJumpBlocked).1 ≠ .increased := by
  unfold v2TmLiftDecisionSpec
  dsimp only
  split
  · simp
  · split
    · simp
    · split
      · simp
      · cases confirmedDir
        · simp
        · dsimp only
          split
          · simp
          · rcases hBlock with hF | ⟨hD, hG⟩
            · simp [hF]
            · simp [hD, hG]
        · dsimp only
          split <;> simp

/-- 25. DUP v2 TM peak-week guard: on `fromWeek = 6`, if a rounded schedule weight would jump `> 3.5%` (`peakJumpBlocked = true`), TM never increases. -/
theorem v2Tm_peakWeek_guard
    (inDeload hasOldStage : Bool) (oldStageHalfKg : Nat) (hasPreviousPair : Bool)
    (resetWeek : Int) (jointGuardBlocked fatigueBlocked : Bool) (confirmedDir : ConfirmedDir)
    (needsConfirmation automatic deficit : Bool) (minGainBp minDelta100 : Int)
    (currentTmHalfKg maxJumpBp : Nat) :
    (v2TmLiftDecisionSpec 6 inDeload hasOldStage oldStageHalfKg hasPreviousPair resetWeek
      jointGuardBlocked fatigueBlocked confirmedDir needsConfirmation automatic deficit
      minGainBp minDelta100 currentTmHalfKg maxJumpBp true).1 ≠ .increased := by
  unfold v2TmLiftDecisionSpec
  dsimp only
  split
  · simp
  · split
    · simp
    · split
      · simp
      · cases confirmedDir
        · simp
        · dsimp only
          split
          · simp
          · split
            · simp
            · split
              · simp
              · simp
        · dsimp only
          split <;> simp

/-- 26. Detraining multipliers decrease monotonically while `rirFloor` increases monotonically with gap days. -/
theorem detraining_monotone {g1 g2 : Nat} (hle : g1 ≤ g2) :
    let d1 := evaluateDetrainingSpec g1
    let d2 := evaluateDetrainingSpec g2
    d2.weightMultPm ≤ d1.weightMultPm ∧
    d2.volMultPm ≤ d1.volMultPm ∧
    d1.rirFloor ≤ d2.rirFloor := by
  unfold evaluateDetrainingSpec
  repeat' split
  all_goals (simp only; omega)

/-- 27. Square-root-free intra-session deadzone stays silent AND widens monotonically as `targetReps` increases. -/
theorem intra_deadzone_silent_and_monotone
    (remainingSets r1 r2 : Nat) (dev100 : Int) (hle : r1 ≤ r2) :
    ((intraStatusAndStopSet remainingSets r1 dev100).1 = .deadzone →
      (intraStatusAndStopSet remainingSets r1 dev100).2.1 = false ∧
      (intraStatusAndStopSet remainingSets r1 dev100).2.2 = false) ∧
    ((intraStatusAndStopSet remainingSets r1 dev100).1 = .deadzone →
      (intraStatusAndStopSet remainingSets r2 dev100).1 = .deadzone) := by
  have hScale : max 10 r1 ≤ max 10 r2 := by omega
  constructor
  · intro hdz
    unfold intraStatusAndStopSet at hdz ⊢
    split at hdz
    · next hrem => simp [hrem]
    · next hrem =>
      simp only [hrem]
      dsimp only at hdz ⊢
      split at hdz
      · next hpos =>
        simp only [hpos, ↓reduceIte]
        split at hdz
        · cases hdz
        · next hlt => simp [hlt]
      · next hneg =>
        simp only [hneg, ↓reduceIte]
        split at hdz
        · next hlow => simp [hlow]
        · next hnlow =>
          split at hdz
          · cases hdz
          · cases hdz
  · intro hdz
    unfold intraStatusAndStopSet at hdz ⊢
    split at hdz
    · next hrem => simp [hrem]
    · next hrem =>
      simp only [hrem]
      dsimp only at hdz ⊢
      split at hdz
      · next hpos =>
        simp only [hpos, ↓reduceIte]
        split at hdz
        · cases hdz
        · next hlt =>
          have hlt2 : ¬ (10 * dev100.natAbs * dev100.natAbs ≥ 250 * 250 * max 10 r2) := by
            have hmul : 250 * 250 * max 10 r1 ≤ 250 * 250 * max 10 r2 := Nat.mul_le_mul_left _ hScale
            omega
          simp [hlt2]
      · next hneg =>
        simp only [hneg, ↓reduceIte]
        split at hdz
        · next hlow =>
          have hlow2 : 10 * dev100.natAbs * dev100.natAbs ≤ 100 * 100 * max 10 r2 := by
            have hmul : 100 * 100 * max 10 r1 ≤ 100 * 100 * max 10 r2 := Nat.mul_le_mul_left _ hScale
            exact Nat.le_trans hlow hmul
          simp [hlow2]
        · split at hdz
          · cases hdz
          · cases hdz

/-- 28. Stop-Set safety invariant: `dropLastSet = true` fires IF AND ONLY IF status is `severe_drop` and `remainingSets ≥ 2`. -/
theorem stopSet_safety_invariant
    (remainingSets targetReps : Nat) (dev100 : Int) :
    (intraStatusAndStopSet remainingSets targetReps dev100).2.2 = true ↔
    ((intraStatusAndStopSet remainingSets targetReps dev100).1 = .severe_drop ∧ remainingSets ≥ 2) := by
  unfold intraStatusAndStopSet
  constructor
  · intro hDrop
    split at hDrop
    · simp at hDrop
    · next hrem =>
      simp only [hrem]
      dsimp only at hDrop ⊢
      split at hDrop
      · next hpos =>
        split at hDrop <;> simp at hDrop
      · next hneg =>
        simp only [hneg, ↓reduceIte]
        split at hDrop
        · simp at hDrop
        · next hnlow =>
          simp only [hnlow, ↓reduceIte]
          split at hDrop
          · next hsev =>
            simp only [hsev, ↓reduceIte]
            simp only [decide_eq_true_eq] at hDrop
            exact ⟨rfl, hDrop⟩
          · simp at hDrop
  · intro ⟨hSev, hRem2⟩
    split at hSev
    · cases hSev
    · next hrem =>
      simp only [hrem]
      dsimp only at hSev ⊢
      split at hSev
      · split at hSev <;> cases hSev
      · next hneg =>
        simp only [hneg, ↓reduceIte]
        split at hSev
        · cases hSev
        · next hnlow =>
          simp only [hnlow, ↓reduceIte]
          split at hSev
          · next hsev =>
            simp [hsev, hRem2]
          · cases hSev

/-- 29. `evaluateV3` short-rest protection: on `setNumber ≥ 2` outside circuits, a first short-rest underperformance NEVER reduces load and NEVER triggers Stop-Set. -/
theorem v3_short_rest_first_hit_blocks_drop_and_stopSet
    (setNumber remainingSets : Nat) (isMixedSevere : Bool)
    (hSet : setNumber ≥ 2) :
    v3IntraAllowsLoadDrop .short setNumber false isMixedSevere 0 = false ∧
    v3IntraAllowsStopSet .short setNumber remainingSets false = false := by
  unfold v3IntraAllowsLoadDrop v3IntraAllowsStopSet
  have h2 : decide (setNumber ≥ 2) = true := decide_eq_true hSet
  constructor
  · simp [h2]
  · by_cases hrem : remainingSets < 2 <;> simp [hrem, h2]

/-- 30. `evaluateV3` cold-gap safety: pauses > 12 min (`coldGap`) NEVER reduce load, NEVER trigger Stop-Set, and NEVER raise load. -/
theorem v3_cold_gap_never_drops_or_stopSets_or_bumps
    (setNumber remainingSets : Nat) (isCircuit isMixedSevere hasJointPain : Bool) (consecDrops : Nat) :
    v3IntraAllowsLoadDrop .coldGap setNumber isCircuit isMixedSevere consecDrops = false ∧
    v3IntraAllowsStopSet .coldGap setNumber remainingSets isCircuit = false ∧
    v3IntraAllowsLoadIncrease .coldGap setNumber hasJointPain = false := by
  refine ⟨rfl, ?_, ?_⟩
  · unfold v3IntraAllowsStopSet
    by_cases hrem : remainingSets < 2 <;> simp [hrem]
  · unfold v3IntraAllowsLoadIncrease
    cases hasJointPain <;> rfl

/-- 31. `evaluateV3` Super-Rest Guard & P0 JointGuard veto: `extended`, `superLong`, `coldGap` or active joint pain NEVER allow intra-session weight bumps. -/
theorem v3_super_rest_guard_and_joint_veto
    (rc : V3RestClass) (setNumber : Nat) (hasJointPain : Bool)
    (hVeto : rc = .extended ∨ rc = .superLong ∨ rc = .coldGap ∨ hasJointPain = true) :
    v3IntraAllowsLoadIncrease rc setNumber hasJointPain = false := by
  unfold v3IntraAllowsLoadIncrease
  rcases hVeto with rfl | rfl | rfl | rfl
  · cases hasJointPain <;> rfl
  · cases hasJointPain <;> rfl
  · cases hasJointPain <;> rfl
  · simp

/-- 32. `ConflictArbiter` P0 dominance: critical safety (`P0`) is NEVER gated by low confidence and strictly outranks `P1..P4`. -/
theorem arbiter_p0_never_gated_and_outranks_lower
    (confA confB : Nat) (b : ArbiterPriority) (hb : b ≠ .P0) :
    arbiterEligible .P0 confA = true ∧
    arbiterHigherPriority .P0 b confA confB = true ∧
    arbiterHigherPriority b .P0 confB confA = false := by
  refine ⟨rfl, ?_, ?_⟩
  · unfold arbiterHigherPriority ArbiterPriority.rank
    cases b
    · exact absurd rfl hb
    · simp
    · simp
    · simp
    · simp
  · unfold arbiterHigherPriority ArbiterPriority.rank
    cases b
    · exact absurd rfl hb
    · simp
    · simp
    · simp
    · simp

/-- 33. `ConflictArbiter` confidence gating: non-`P0` candidates below 45% confidence are strictly suppressed. -/
theorem arbiter_low_confidence_gated
    (p : ArbiterPriority) (conf : Nat) (hp : p ≠ .P0) (hlow : conf < 45) :
    arbiterEligible p conf = false := by
  unfold arbiterEligible
  have hpFalse : (p == .P0) = false := beq_false_of_ne hp
  have hcFalse : decide (conf ≥ 45) = false := decide_eq_false (by omega)
  simp [hpFalse, hcFalse]

#print axioms staggered_stimulus_no_heavy_legs_deadlift_overlap
#print axioms staggered_stimulus_no_heavy_press_overlap
#print axioms staggered_stimulus_covers_all_three
#print axioms rawWeekStart_not_deload
#print axioms rawWeekStart_preserves_working_weeks
#print axioms upgradeAllowed_rir_monotone
#print axioms upgradeAllowed_zero_rir_rejected
#print axioms loadComparable_week1_baseline
#print axioms classifyJump_respects_repCap
#print axioms adaptAux_respects_repCap
#print axioms adaptAux_no_rep_regression_at_same_load
#print axioms adaptAux_harder_step_resets_to_repMin
#print axioms assisted_upgrade_strictly_lowers_assistance
#print axioms pw45Factor10_mono
#print axioms pw45Factor10_pos
#print axioms waveLoad_identity_at_equal_eff
#print axioms waveLoad_failure_never_increases
#print axioms waveLoad_within_upper_clamp
#print axioms restAdvice_blocks_short_long_unknown
#print axioms restAdvice_intra_jump_bounded_15pct
#print axioms tmUpdate_single_session_no_immediate_increase
#print axioms tmUpdate_direction_coherent
#print axioms v2Tm_jointGuard_and_reset_veto
#print axioms v2Tm_deficit_and_fatigue_block_new_increase
#print axioms v2Tm_peakWeek_guard
#print axioms detraining_monotone
#print axioms intra_deadzone_silent_and_monotone
#print axioms stopSet_safety_invariant
#print axioms v3_short_rest_first_hit_blocks_drop_and_stopSet
#print axioms v3_cold_gap_never_drops_or_stopSets_or_bumps
#print axioms v3_super_rest_guard_and_joint_veto
#print axioms arbiter_p0_never_gated_and_outranks_lower
#print axioms arbiter_low_confidence_gated

end TyagaVerifier
