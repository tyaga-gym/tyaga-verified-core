use std::collections::{BTreeMap, BTreeSet};
use std::io::{self, BufRead, BufReader, BufWriter, Read, Write};

const MAX_RECORD_BYTES_V1: usize = 4096;
const MAX_RECORD_BYTES_V2: usize = 16384;
const ACTION_COUNT: usize = 20;
const MAX_MUSCLES_V2: usize = 64;
const MAX_MUSCLE_ID_LEN: usize = 64;

const SUPPORT_MACHINE_GUIDED: u8 = 0;
const SUPPORT_CHEST_OR_BACK_SUPPORTED: u8 = 1;
const SUPPORT_FREE_STANDING: u8 = 4;

const IMPLEMENT_BARBELL: u8 = 0;
const IMPLEMENT_TRAP_BAR: u8 = 6;

const ROM_SHORTENED_PARTIAL: u8 = 2;

const ROLE_PRIMARY: u8 = 0;
const ROLE_ASSISTANT: u8 = 1;
const ROLE_STABILIZER: u8 = 2;

const STATUS_VALID: u8 = 0;
const STATUS_AUTO_CORRECTED: u8 = 1;
const STATUS_HARD_REJECT_RETRY: u8 = 2;

const ACT_SHOULDER_HORIZ_ADD: usize = 0;
const ACT_SHOULDER_FLEXION: usize = 1;
const ACT_SHOULDER_EXT_SAGITTAL: usize = 2;
const ACT_SHOULDER_ADD_FRONTAL: usize = 3;
const ACT_SHOULDER_ABDUCTION: usize = 4;
const ACT_SHOULDER_HORIZ_ABD: usize = 5;
const ACT_ELBOW_FLEXION: usize = 9;
const ACT_ELBOW_EXTENSION: usize = 10;
const ACT_HIP_EXTENSION: usize = 11;
const ACT_KNEE_EXTENSION: usize = 13;
const ACT_KNEE_FLEXION: usize = 14;
const ACT_ANKLE_PLANTARFLEXION: usize = 15;
const ACT_TRUNK_FLEXION: usize = 16;
const ACT_SPINAL_ISO_EXTENSION: usize = 19;

const ANTAGONIST_PAIRS: [(usize, usize); 6] = [
    (ACT_ELBOW_FLEXION, ACT_ELBOW_EXTENSION),
    (ACT_KNEE_EXTENSION, ACT_KNEE_FLEXION),
    (ACT_SHOULDER_HORIZ_ADD, ACT_SHOULDER_HORIZ_ABD),
    (ACT_SHOULDER_FLEXION, ACT_SHOULDER_EXT_SAGITTAL),
    (ACT_SHOULDER_ABDUCTION, ACT_SHOULDER_ADD_FRONTAL),
    (ACT_TRUNK_FLEXION, ACT_SPINAL_ISO_EXTENSION),
];

// Sorted ASCII order for binary_search (matches ANATOMICAL_MUSCLES_V4 in KinematicTypesV4.ts).
const ANATOMICAL_MUSCLES_V4: [&str; 35] = [
    "adductor-magnus",
    "biceps-brachii",
    "biceps-femoris-long",
    "biceps-femoris-short",
    "brachialis",
    "brachioradialis",
    "deltoid-anterior",
    "deltoid-middle",
    "deltoid-posterior",
    "erector-spinae",
    "gastrocnemius",
    "gluteus-maximus",
    "gluteus-medius",
    "infraspinatus",
    "latissimus-dorsi",
    "obliques",
    "pectoralis-abdominal",
    "pectoralis-clavicular",
    "pectoralis-sternal",
    "quadriceps-vasti",
    "rectus-abdominis",
    "rectus-femoris",
    "rhomboids",
    "semimembranosus",
    "semitendinosus",
    "serratus-anterior",
    "soleus",
    "supraspinatus",
    "teres-major",
    "teres-minor",
    "tibialis-anterior",
    "trapezius-lower",
    "trapezius-middle",
    "trapezius-upper",
    "triceps-brachii",
];

#[derive(Debug, PartialEq, Eq)]
struct Request {
    bench_plus_30: u8,
    shoulder_plane_deg: u8,
    torso_angle_deg: u8,
    raw_sfr_base10: u8,
    raw_sfr_long10: u8,
    axial_load_pm: u16,
    is_supported: bool,
    is_free_heavy_legs: bool,
    is_high_drive: bool,
    antagonist_a_pm: u16,
    antagonist_b_pm: u16,
    muscle_score_pm: u16,
    muscle_role_code: u8,
}

#[derive(Debug, PartialEq, Eq)]
struct Response {
    angles_valid: bool,
    antagonist_conflict: bool,
    sfr_base10: u8,
    sfr_long10: u8,
    axial_load_pm: u16,
    quantized_weight_pm: u16,
    expected_role_weight: u16,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct MuscleInputV2 {
    id: String,
    role_code: u8,
    weight_pm: u16,
    score_pm: u16,
}

#[derive(Debug, PartialEq, Eq)]
struct RequestV2 {
    bench_angle_deg: i16,
    shoulder_plane_deg: i16,
    torso_angle_deg: i16,
    shoulder_flexion_deg: i16,
    hip_flexion_deg: i16,
    knee_flexion_deg: i16,
    support_type: u8,
    implement: u8,
    rom: u8,
    axial_load_pm: u16,
    stretch_score: u8,
    sfr_base10: u8,
    sfr_long10: u8,
    has_rectus_femoris_region: bool,
    has_gastroc_region: bool,
    has_soleus_region: bool,
    triceps_long_head_region_pm: u16,
    actions_pm: [u16; ACTION_COUNT],
    muscles: Vec<MuscleInputV2>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct CorrectedMuscleV2 {
    id: String,
    role_code: u8,
    weight_pm: u16,
}

#[derive(Debug, PartialEq, Eq)]
struct ResponseV2 {
    passed: bool,
    status: u8,
    axial_load_pm: u16,
    stretch_score: u8,
    sfr_base10: u8,
    sfr_long10: u8,
    has_rectus_femoris_region: bool,
    has_gastroc_region: bool,
    has_soleus_region: bool,
    triceps_long_head_region_pm: u16,
    primary_count: u8,
    violation_codes: Vec<&'static str>,
    corrected_muscles: Vec<CorrectedMuscleV2>,
}

#[derive(Debug, Clone, Copy)]
struct MuscleState {
    role_code: u8,
    weight_pm: u16,
    score_pm: u16,
}

fn validate_record_framing(input: &[u8], max_bytes: usize) -> Result<&str, String> {
    if input.len() > max_bytes {
        return Err("record exceeds size limit".to_string());
    }
    if input.is_empty() || input.last() != Some(&b'\n') {
        return Err("record must end with one newline".to_string());
    }
    if input[..input.len() - 1].contains(&b'\n') || input.contains(&b'\r') {
        return Err("multiple records or invalid line ending".to_string());
    }
    std::str::from_utf8(&input[..input.len() - 1])
        .map_err(|_| "record is not valid UTF-8".to_string())
}

fn parse_uint<T>(value: &str, index: usize, min: u64, max: u64) -> Result<T, String>
where
    T: TryFrom<u64>,
{
    if value.is_empty() || !value.bytes().all(|byte| byte.is_ascii_digit()) {
        return Err(format!("field {index} must be unsigned decimal digits"));
    }
    let parsed = value
        .parse::<u64>()
        .map_err(|_| format!("field {index} overflows"))?;
    if !(min..=max).contains(&parsed) {
        return Err(format!("field {index} is out of range"));
    }
    T::try_from(parsed).map_err(|_| format!("field {index} is out of range"))
}

fn parse_signed_i16(value: &str, index: usize, min: i16, max: i16) -> Result<i16, String> {
    if value.is_empty() || value == "-0" {
        return Err(format!("field {index} must be a canonical signed integer"));
    }
    let digits = value.strip_prefix('-').unwrap_or(value);
    if digits.is_empty() || !digits.bytes().all(|byte| byte.is_ascii_digit()) {
        return Err(format!("field {index} must be a canonical signed integer"));
    }
    let parsed = value
        .parse::<i16>()
        .map_err(|_| format!("field {index} overflows"))?;
    if !(min..=max).contains(&parsed) {
        return Err(format!("field {index} is out of range"));
    }
    Ok(parsed)
}

fn parse_bit(value: &str, index: usize) -> Result<bool, String> {
    match value {
        "0" => Ok(false),
        "1" => Ok(true),
        _ => Err(format!("field {index} must be 0 or 1")),
    }
}

fn is_valid_muscle_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= MAX_MUSCLE_ID_LEN
        && id
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_' || b == b'-')
}

fn is_known_muscle(id: &str) -> bool {
    ANATOMICAL_MUSCLES_V4.binary_search(&id).is_ok()
}

fn expected_role_weight(role_code: u8) -> u16 {
    match role_code {
        ROLE_PRIMARY => 1000,
        ROLE_ASSISTANT => 500,
        _ => 0,
    }
}

fn quantize_score_pm(score_pm: u16) -> u16 {
    if score_pm >= 750 {
        1000
    } else if score_pm >= 420 {
        500
    } else {
        0
    }
}

fn parse_request(input: &[u8]) -> Result<Request, String> {
    let record = validate_record_framing(input, MAX_RECORD_BYTES_V1)?;
    let fields: Vec<&str> = record.split('\t').collect();
    if fields.len() != 14 || fields[0] != "V1" {
        return Err("expected V1 plus exactly 13 fields".to_string());
    }

    let bench_plus_30 = parse_uint::<u8>(fields[1], 1, 0, 255)?;
    if bench_plus_30 > 210 && bench_plus_30 != 255 {
        return Err("field 1 is out of range".to_string());
    }
    Ok(Request {
        bench_plus_30,
        shoulder_plane_deg: parse_uint(fields[2], 2, 0, 180)?,
        torso_angle_deg: parse_uint(fields[3], 3, 0, 180)?,
        raw_sfr_base10: parse_uint(fields[4], 4, 0, 255)?,
        raw_sfr_long10: parse_uint(fields[5], 5, 0, 255)?,
        axial_load_pm: parse_uint(fields[6], 6, 0, 2000)?,
        is_supported: parse_bit(fields[7], 7)?,
        is_free_heavy_legs: parse_bit(fields[8], 8)?,
        is_high_drive: parse_bit(fields[9], 9)?,
        antagonist_a_pm: parse_uint(fields[10], 10, 0, 1000)?,
        antagonist_b_pm: parse_uint(fields[11], 11, 0, 1000)?,
        muscle_score_pm: parse_uint(fields[12], 12, 0, 1000)?,
        muscle_role_code: parse_uint(fields[13], 13, 0, 2)?,
    })
}

fn parse_request_v2(input: &[u8]) -> Result<RequestV2, String> {
    let record = validate_record_framing(input, MAX_RECORD_BYTES_V2)?;
    let fields: Vec<&str> = record.split('\t').collect();
    if fields.len() != 39 || fields[0] != "V2" {
        return Err("expected V2 plus exactly 38 fields".to_string());
    }

    let bench_angle_deg = parse_signed_i16(fields[1], 1, -360, 360)?;
    let shoulder_plane_deg = parse_signed_i16(fields[2], 2, -360, 360)?;
    let torso_angle_deg = parse_signed_i16(fields[3], 3, -360, 360)?;
    let shoulder_flexion_deg = parse_signed_i16(fields[4], 4, -360, 360)?;
    let hip_flexion_deg = parse_signed_i16(fields[5], 5, -360, 360)?;
    let knee_flexion_deg = parse_signed_i16(fields[6], 6, -360, 360)?;

    let support_type = parse_uint::<u8>(fields[7], 7, 0, 4)?;
    let implement = parse_uint::<u8>(fields[8], 8, 0, 7)?;
    let rom = parse_uint::<u8>(fields[9], 9, 0, 2)?;

    let axial_load_pm = parse_uint::<u16>(fields[10], 10, 0, 2000)?;
    let stretch_score = parse_uint::<u8>(fields[11], 11, 1, 3)?;
    let sfr_base10 = parse_uint::<u8>(fields[12], 12, 0, 255)?;
    let sfr_long10 = parse_uint::<u8>(fields[13], 13, 0, 255)?;
    let has_rectus_femoris_region = parse_bit(fields[14], 14)?;
    let has_gastroc_region = parse_bit(fields[15], 15)?;
    let has_soleus_region = parse_bit(fields[16], 16)?;
    let triceps_long_head_region_pm = parse_uint::<u16>(fields[17], 17, 0, 1000)?;
    if !matches!(triceps_long_head_region_pm, 0 | 500 | 1000) {
        return Err("field 17 must be 0, 500, or 1000".to_string());
    }

    let mut actions_pm = [0u16; ACTION_COUNT];
    for (idx, slot) in actions_pm.iter_mut().enumerate() {
        let field_idx = 18 + idx;
        *slot = parse_uint::<u16>(fields[field_idx], field_idx, 0, 1000)?;
    }

    let mut muscles = Vec::new();
    let muscles_field = fields[38];
    if muscles_field != "-" {
        if muscles_field.is_empty() {
            return Err("field 38 must be '-' or comma-separated muscles".to_string());
        }
        let mut seen = BTreeSet::new();
        for (i, entry) in muscles_field.split(',').enumerate() {
            if i >= MAX_MUSCLES_V2 {
                return Err(format!("field 38 exceeds max {MAX_MUSCLES_V2} muscles"));
            }
            let parts: Vec<&str> = entry.split(':').collect();
            if parts.len() != 4 {
                return Err(format!("field 38 muscle entry {i} must have 4 parts"));
            }
            let id = parts[0];
            if !is_valid_muscle_id(id) {
                return Err(format!("field 38 muscle entry {i} has invalid id"));
            }
            if !seen.insert(id) {
                return Err(format!("field 38 has duplicate muscle id: {id}"));
            }
            let role_code = parse_uint::<u8>(parts[1], 38, 0, 2)?;
            let weight_pm = parse_uint::<u16>(parts[2], 38, 0, 2000)?;
            let score_pm = parse_uint::<u16>(parts[3], 38, 0, 1000)?;
            muscles.push(MuscleInputV2 {
                id: id.to_string(),
                role_code,
                weight_pm,
                score_pm,
            });
        }
    }

    Ok(RequestV2 {
        bench_angle_deg,
        shoulder_plane_deg,
        torso_angle_deg,
        shoulder_flexion_deg,
        hip_flexion_deg,
        knee_flexion_deg,
        support_type,
        implement,
        rom,
        axial_load_pm,
        stretch_score,
        sfr_base10,
        sfr_long10,
        has_rectus_femoris_region,
        has_gastroc_region,
        has_soleus_region,
        triceps_long_head_region_pm,
        actions_pm,
        muscles,
    })
}

fn verify(request: &Request) -> Response {
    let sfr_base10 = request.raw_sfr_base10.clamp(10, 100);
    let sfr_long10 = request.raw_sfr_long10.clamp(10, sfr_base10);
    let mut axial_load_pm = request.axial_load_pm;
    if request.is_free_heavy_legs && axial_load_pm < 1000 {
        axial_load_pm = if request.is_high_drive { 1500 } else { 1000 };
    }
    if request.is_supported && axial_load_pm > 500 {
        axial_load_pm = 150;
    }
    Response {
        angles_valid: request.bench_plus_30 <= 120
            && request.shoulder_plane_deg <= 90
            && request.torso_angle_deg <= 90,
        antagonist_conflict: request.antagonist_a_pm >= 700 && request.antagonist_b_pm >= 700,
        sfr_base10,
        sfr_long10,
        axial_load_pm,
        quantized_weight_pm: quantize_score_pm(request.muscle_score_pm),
        expected_role_weight: expected_role_weight(request.muscle_role_code),
    }
}

fn push_unique(violations: &mut Vec<&'static str>, code: &'static str) {
    if !violations.contains(&code) {
        violations.push(code);
    }
}

fn verify_v2(req: &RequestV2) -> ResponseV2 {
    let mut violations: Vec<&'static str> = Vec::new();
    let mut has_hard_reject = false;
    let mut muscles: BTreeMap<String, MuscleState> = BTreeMap::new();

    let mut axial_load_pm = req.axial_load_pm;
    let mut stretch_score = req.stretch_score;
    let mut sfr_base10 = req.sfr_base10;
    let mut sfr_long10 = req.sfr_long10;
    let mut has_rf_region = req.has_rectus_femoris_region;
    let mut has_gastroc_region = req.has_gastroc_region;
    let mut has_soleus_region = req.has_soleus_region;
    let mut triceps_long_head_region_pm = req.triceps_long_head_region_pm;

    // INV-01: Drop unknown muscle IDs outside the 35 ANATOMICAL_MUSCLES_V4 dictionary.
    for m in &req.muscles {
        if !is_known_muscle(&m.id) {
            push_unique(&mut violations, "INV-01_UNKNOWN_MUSCLE_ID");
            continue;
        }
        muscles.insert(
            m.id.clone(),
            MuscleState {
                role_code: m.role_code,
                weight_pm: m.weight_pm,
                score_pm: m.score_pm,
            },
        );
    }

    // INV-02: Forbid simultaneous primary antagonists (>= 0.7) in the same joint.
    for &(a, b) in &ANTAGONIST_PAIRS {
        if req.actions_pm[a] >= 700 && req.actions_pm[b] >= 700 {
            push_unique(&mut violations, "INV-02_ANTAGONIST_CONFLICT");
            has_hard_reject = true;
        }
    }

    // INV-03: Require at least one joint action with weight >= 0.5.
    let max_action = req.actions_pm.iter().copied().max().unwrap_or(0);
    if max_action < 500 {
        push_unique(&mut violations, "INV-03_EMPTY_KINEMATICS");
        has_hard_reject = true;
    }

    // INV-11: Anatomical angle bounds.
    if !(-30..=90).contains(&req.bench_angle_deg)
        || !(0..=90).contains(&req.shoulder_plane_deg)
        || !(0..=90).contains(&req.torso_angle_deg)
    {
        push_unique(&mut violations, "INV-11_IMPOSSIBLE_ANGLES");
        has_hard_reject = true;
    }

    // INV-04: Lombard's paradox — rectus-femoris inhibition under hip_extension >= 0.35 & knee_extension >= 0.5.
    if req.actions_pm[ACT_HIP_EXTENSION] >= 350 && req.actions_pm[ACT_KNEE_EXTENSION] >= 500 {
        let rf_needs_fix = muscles
            .get("rectus-femoris")
            .is_some_and(|rf| rf.role_code != ROLE_STABILIZER || rf.weight_pm > 0);
        if rf_needs_fix || has_rf_region {
            push_unique(&mut violations, "INV-04_BIARTICULAR_RF_INHIBITION");
            muscles.insert(
                "rectus-femoris".to_string(),
                MuscleState {
                    role_code: ROLE_STABILIZER,
                    weight_pm: 0,
                    score_pm: 250,
                },
            );
            has_rf_region = false;
        }
    }

    // INV-05: Gastrocnemius active insufficiency at kneeFlexionDeg >= 65.
    if req.actions_pm[ACT_ANKLE_PLANTARFLEXION] >= 500 && req.knee_flexion_deg >= 65 {
        let gastroc_needs_fix = muscles
            .get("gastrocnemius")
            .is_some_and(|g| g.role_code != ROLE_STABILIZER || g.weight_pm > 0);
        let soleus_needs_fix = muscles
            .get("soleus")
            .is_none_or(|s| s.role_code != ROLE_PRIMARY);
        if gastroc_needs_fix || soleus_needs_fix || has_gastroc_region || !has_soleus_region {
            push_unique(&mut violations, "INV-05_GASTROC_ACTIVE_INSUFFICIENCY");
            muscles.insert(
                "gastrocnemius".to_string(),
                MuscleState {
                    role_code: ROLE_STABILIZER,
                    weight_pm: 0,
                    score_pm: 150,
                },
            );
            muscles.insert(
                "soleus".to_string(),
                MuscleState {
                    role_code: ROLE_PRIMARY,
                    weight_pm: 1000,
                    score_pm: 1000,
                },
            );
            has_gastroc_region = false;
            has_soleus_region = true;
        }
    }

    // INV-06: Seated hamstring stretch consistency.
    if req.actions_pm[ACT_KNEE_FLEXION] >= 700
        && req.hip_flexion_deg >= 60
        && req.rom != ROM_SHORTENED_PARTIAL
        && stretch_score < 3
    {
        push_unique(&mut violations, "INV-06_SEATED_HAM_STRETCH");
        stretch_score = 3;
    }

    // INV-07: Overhead triceps long head specificity.
    if req.actions_pm[ACT_ELBOW_EXTENSION] >= 750
        && req.shoulder_flexion_deg >= 75
        && triceps_long_head_region_pm != 1000
    {
        push_unique(&mut violations, "INV-07_TRICEPS_OVERHEAD_LONG_HEAD");
        triceps_long_head_region_pm = 1000;
    }

    // INV-08: Mandatory erector-spinae stabilization for free-standing torsoAngleDeg <= 55.
    if req.support_type == SUPPORT_FREE_STANDING
        && req.torso_angle_deg <= 55
        && !muscles.contains_key("erector-spinae")
    {
        push_unique(&mut violations, "INV-08_SPINAL_STABILIZATION_REQUIRED");
        muscles.insert(
            "erector-spinae".to_string(),
            MuscleState {
                role_code: ROLE_STABILIZER,
                weight_pm: 0,
                score_pm: 350,
            },
        );
    }

    // INV-09: Free-standing barbell/trap-bar heavy legs axial load floor.
    if req.support_type == SUPPORT_FREE_STANDING
        && (req.implement == IMPLEMENT_BARBELL || req.implement == IMPLEMENT_TRAP_BAR)
        && (req.actions_pm[ACT_KNEE_EXTENSION] >= 600 || req.actions_pm[ACT_HIP_EXTENSION] >= 600)
        && axial_load_pm < 1000
    {
        push_unique(&mut violations, "INV-09_FREE_AXIAL_FLOOR");
        axial_load_pm = if req.actions_pm[ACT_KNEE_EXTENSION] >= 800
            || req.actions_pm[ACT_HIP_EXTENSION] >= 800
        {
            1500
        } else {
            1000
        };
    }

    // INV-10: Supported / machine-guided axial load cap.
    if (req.support_type == SUPPORT_CHEST_OR_BACK_SUPPORTED
        || req.support_type == SUPPORT_MACHINE_GUIDED)
        && axial_load_pm > 500
    {
        push_unique(&mut violations, "INV-10_SUPPORTED_AXIAL_CAP");
        axial_load_pm = 150;
    }

    // INV-12 & INV-13: Weight quantization to {0, 500, 1000} and role <-> weight alignment.
    for state in muscles.values_mut() {
        let valid_weight = matches!(state.weight_pm, 0 | 500 | 1000);
        if !valid_weight {
            push_unique(&mut violations, "INV-12_WEIGHT_QUANTIZATION");
            state.weight_pm = quantize_score_pm(state.score_pm);
        }
        let expected = expected_role_weight(state.role_code);
        if state.weight_pm != expected {
            push_unique(&mut violations, "INV-13_ROLE_WEIGHT_MISMATCH");
            state.weight_pm = expected;
        }
    }

    // INV-14: SFR bounds and monotonicity: 1.0 <= sfrLongLevers <= sfrBase <= 10.0.
    let clamped_base = sfr_base10.clamp(10, 100);
    let clamped_long = sfr_long10.clamp(10, clamped_base);
    if clamped_base != sfr_base10 || clamped_long != sfr_long10 {
        push_unique(&mut violations, "INV-14_SFR_BOUNDS");
        sfr_base10 = clamped_base;
        sfr_long10 = clamped_long;
    }

    let mut primary_count: u8 = 0;
    let mut corrected_muscles = Vec::with_capacity(muscles.len());
    for (id, state) in muscles {
        if state.role_code == ROLE_PRIMARY {
            primary_count += 1;
        }
        corrected_muscles.push(CorrectedMuscleV2 {
            id,
            role_code: state.role_code,
            weight_pm: state.weight_pm,
        });
    }

    // INV-15: At least one primary muscle required.
    if primary_count == 0 {
        push_unique(&mut violations, "INV-15_NO_PRIMARY_MUSCLE");
        has_hard_reject = true;
    }

    let status = if has_hard_reject {
        STATUS_HARD_REJECT_RETRY
    } else if !violations.is_empty() {
        STATUS_AUTO_CORRECTED
    } else {
        STATUS_VALID
    };

    ResponseV2 {
        passed: !has_hard_reject,
        status,
        axial_load_pm,
        stretch_score,
        sfr_base10,
        sfr_long10,
        has_rectus_femoris_region: has_rf_region,
        has_gastroc_region,
        has_soleus_region,
        triceps_long_head_region_pm,
        primary_count,
        violation_codes: violations,
        corrected_muscles,
    }
}

fn serialize(response: &Response) -> String {
    format!(
        "V1\t{}\t{}\t{}\t{}\t{}\t{}\t{}\n",
        u8::from(response.angles_valid),
        u8::from(response.antagonist_conflict),
        response.sfr_base10,
        response.sfr_long10,
        response.axial_load_pm,
        response.quantized_weight_pm,
        response.expected_role_weight,
    )
}

fn serialize_v2(response: &ResponseV2) -> String {
    let violations_field = if response.violation_codes.is_empty() {
        "-".to_string()
    } else {
        response.violation_codes.join(",")
    };
    let muscles_field = if response.corrected_muscles.is_empty() {
        "-".to_string()
    } else {
        response
            .corrected_muscles
            .iter()
            .map(|m| format!("{}:{}:{}", m.id, m.role_code, m.weight_pm))
            .collect::<Vec<_>>()
            .join(",")
    };
    format!(
        "V2\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\n",
        u8::from(response.passed),
        response.status,
        response.axial_load_pm,
        response.stretch_score,
        response.sfr_base10,
        response.sfr_long10,
        u8::from(response.has_rectus_femoris_region),
        u8::from(response.has_gastroc_region),
        u8::from(response.has_soleus_region),
        response.triceps_long_head_region_pm,
        response.primary_count,
        violations_field,
        muscles_field,
    )
}

fn process_record(input: &[u8]) -> Result<String, String> {
    if input.starts_with(b"V1\t") {
        let request = parse_request(input)?;
        Ok(serialize(&verify(&request)))
    } else if input.starts_with(b"V2\t") {
        let request = parse_request_v2(input)?;
        Ok(serialize_v2(&verify_v2(&request)))
    } else {
        // Still validate basic framing/size so callers get clear diagnostics.
        let _ = validate_record_framing(input, MAX_RECORD_BYTES_V1)?;
        Err("expected V1 or V2 record prefix".to_string())
    }
}

fn read_bounded_line<R: BufRead>(
    reader: &mut R,
    buf: &mut Vec<u8>,
    max_bytes: usize,
) -> Result<bool, String> {
    buf.clear();
    loop {
        let available = reader.fill_buf().map_err(|e| format!("read stdin: {e}"))?;
        if available.is_empty() {
            if buf.is_empty() {
                return Ok(false);
            }
            return Err("record must end with one newline".to_string());
        }
        if let Some(pos) = available.iter().position(|&b| b == b'\n') {
            let take = pos + 1;
            if buf.len() + take > max_bytes {
                return Err("record exceeds size limit".to_string());
            }
            buf.extend_from_slice(&available[..take]);
            reader.consume(take);
            return Ok(true);
        }
        if buf.len() + available.len() > max_bytes {
            return Err("record exceeds size limit".to_string());
        }
        let len = available.len();
        buf.extend_from_slice(available);
        reader.consume(len);
    }
}

fn run_single_shot() -> Result<(), String> {
    let mut input = Vec::new();
    io::stdin()
        .take((MAX_RECORD_BYTES_V2 + 1) as u64)
        .read_to_end(&mut input)
        .map_err(|e| format!("read stdin: {e}"))?;
    let output = process_record(&input)?;
    io::stdout()
        .write_all(output.as_bytes())
        .and_then(|_| io::stdout().flush())
        .map_err(|e| format!("write stdout: {e}"))
}

fn run_daemon() -> Result<(), String> {
    let stdin = io::stdin();
    let stdout = io::stdout();
    let mut reader = BufReader::new(stdin.lock());
    let mut writer = BufWriter::new(stdout.lock());
    let mut line = Vec::with_capacity(512);

    while read_bounded_line(&mut reader, &mut line, MAX_RECORD_BYTES_V2)? {
        let output = process_record(&line)?;
        writer
            .write_all(output.as_bytes())
            .and_then(|_| writer.flush())
            .map_err(|e| format!("write stdout: {e}"))?;
    }
    Ok(())
}

fn run() -> Result<(), String> {
    let args: Vec<String> = std::env::args().collect();
    match args.len() {
        1 => run_single_shot(),
        2 if args[1] == "--daemon" => run_daemon(),
        _ => Err("unsupported arguments; expected no flags or --daemon".to_string()),
    }
}

fn main() {
    if let Err(error) = run() {
        let _ = writeln!(io::stderr(), "verifier worker: {error}");
        std::process::exit(2);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn request_line(fields: &str) -> Vec<u8> {
        format!("V1\t{fields}\n").into_bytes()
    }

    fn default_request() -> Request {
        Request {
            bench_plus_30: 30,
            shoulder_plane_deg: 45,
            torso_angle_deg: 45,
            raw_sfr_base10: 80,
            raw_sfr_long10: 70,
            axial_load_pm: 500,
            is_supported: false,
            is_free_heavy_legs: false,
            is_high_drive: false,
            antagonist_a_pm: 699,
            antagonist_b_pm: 699,
            muscle_score_pm: 419,
            muscle_role_code: 0,
        }
    }

    fn default_request_v2() -> RequestV2 {
        let mut actions_pm = [0u16; ACTION_COUNT];
        actions_pm[ACT_SHOULDER_HORIZ_ADD] = 900;
        RequestV2 {
            bench_angle_deg: 0,
            shoulder_plane_deg: 45,
            torso_angle_deg: 0,
            shoulder_flexion_deg: 0,
            hip_flexion_deg: 0,
            knee_flexion_deg: 0,
            support_type: 2, // lying
            implement: 0,    // barbell
            rom: 0,          // full
            axial_load_pm: 150,
            stretch_score: 2,
            sfr_base10: 75,
            sfr_long10: 65,
            has_rectus_femoris_region: false,
            has_gastroc_region: false,
            has_soleus_region: false,
            triceps_long_head_region_pm: 0,
            actions_pm,
            muscles: vec![MuscleInputV2 {
                id: "pectoralis-sternal".to_string(),
                role_code: ROLE_PRIMARY,
                weight_pm: 1000,
                score_pm: 900,
            }],
        }
    }

    fn encode_v2(req: &RequestV2) -> Vec<u8> {
        let actions: Vec<String> = req.actions_pm.iter().map(u16::to_string).collect();
        let muscles = if req.muscles.is_empty() {
            "-".to_string()
        } else {
            req.muscles
                .iter()
                .map(|m| format!("{}:{}:{}:{}", m.id, m.role_code, m.weight_pm, m.score_pm))
                .collect::<Vec<_>>()
                .join(",")
        };
        format!(
            "V2\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\n",
            req.bench_angle_deg,
            req.shoulder_plane_deg,
            req.torso_angle_deg,
            req.shoulder_flexion_deg,
            req.hip_flexion_deg,
            req.knee_flexion_deg,
            req.support_type,
            req.implement,
            req.rom,
            req.axial_load_pm,
            req.stretch_score,
            req.sfr_base10,
            req.sfr_long10,
            u8::from(req.has_rectus_femoris_region),
            u8::from(req.has_gastroc_region),
            u8::from(req.has_soleus_region),
            req.triceps_long_head_region_pm,
            actions.join("\t"),
            muscles,
        )
        .into_bytes()
    }

    #[test]
    fn anatomical_muscle_dictionary_is_sorted_and_complete() {
        assert_eq!(ANATOMICAL_MUSCLES_V4.len(), 35);
        for window in ANATOMICAL_MUSCLES_V4.windows(2) {
            assert!(
                window[0] < window[1],
                "muscles not sorted: {} >= {}",
                window[0],
                window[1]
            );
        }
        for m in ANATOMICAL_MUSCLES_V4 {
            assert!(is_known_muscle(m));
        }
        assert!(!is_known_muscle("biceps-fake"));
    }

    #[test]
    fn parses_golden_request_record() {
        let request = parse_request(&request_line(
            "0\t90\t0\t65\t80\t1000\t1\t0\t0\t750\t700\t420\t1",
        ));
        assert_eq!(
            request,
            Ok(Request {
                bench_plus_30: 0,
                shoulder_plane_deg: 90,
                torso_angle_deg: 0,
                raw_sfr_base10: 65,
                raw_sfr_long10: 80,
                axial_load_pm: 1000,
                is_supported: true,
                is_free_heavy_legs: false,
                is_high_drive: false,
                antagonist_a_pm: 750,
                antagonist_b_pm: 700,
                muscle_score_pm: 420,
                muscle_role_code: 1,
            })
        );
    }

    #[test]
    fn emits_golden_response_record() {
        let output = serialize(&verify(&default_request()));
        assert_eq!(output, "V1\t1\t0\t80\t70\t500\t0\t1000\n");
    }

    #[test]
    fn checks_angle_boundaries_and_255_invalid_sentinel() {
        for value in [0, 120] {
            let mut request = default_request();
            request.bench_plus_30 = value;
            assert!(verify(&request).angles_valid, "bench offset {value}");
        }
        for value in [121, 210, 255] {
            let mut request = default_request();
            request.bench_plus_30 = value;
            assert!(!verify(&request).angles_valid, "bench offset {value}");
        }
        for value in [90, 91] {
            let mut request = default_request();
            request.shoulder_plane_deg = value;
            assert_eq!(verify(&request).angles_valid, value == 90);
            request.shoulder_plane_deg = 45;
            request.torso_angle_deg = value;
            assert_eq!(verify(&request).angles_valid, value == 90);
        }
    }

    #[test]
    fn applies_antagonist_threshold_on_both_sides() {
        for a in [699, 700] {
            for b in [699, 700] {
                let mut request = default_request();
                request.antagonist_a_pm = a;
                request.antagonist_b_pm = b;
                assert_eq!(verify(&request).antagonist_conflict, a == 700 && b == 700);
            }
        }
    }

    #[test]
    fn clamps_every_sfr_u8_pair_exhaustively() {
        for base in u8::MIN..=u8::MAX {
            for long in u8::MIN..=u8::MAX {
                let mut request = default_request();
                request.raw_sfr_base10 = base;
                request.raw_sfr_long10 = long;
                let expected_base = base.clamp(10, 100);
                let expected_long = long.clamp(10, expected_base);
                let response = verify(&request);
                assert_eq!(
                    (response.sfr_base10, response.sfr_long10),
                    (expected_base, expected_long)
                );
            }
        }
    }

    #[test]
    fn applies_axial_floor_then_supported_cap() {
        let mut request = default_request();
        request.is_free_heavy_legs = true;
        request.axial_load_pm = 999;
        assert_eq!(verify(&request).axial_load_pm, 1000);
        request.is_high_drive = true;
        assert_eq!(verify(&request).axial_load_pm, 1500);
        request.axial_load_pm = 1000;
        assert_eq!(verify(&request).axial_load_pm, 1000);
        request.is_high_drive = false;
        request.axial_load_pm = 500;
        request.is_supported = true;
        assert_eq!(verify(&request).axial_load_pm, 150);
        request.axial_load_pm = 500;
        request.is_free_heavy_legs = false;
        assert_eq!(verify(&request).axial_load_pm, 500);
        request.axial_load_pm = 501;
        assert_eq!(verify(&request).axial_load_pm, 150);
        request.is_free_heavy_legs = true;
        request.is_high_drive = true;
        request.axial_load_pm = 0;
        assert_eq!(verify(&request).axial_load_pm, 150);
    }

    #[test]
    fn quantizes_weight_at_both_thresholds() {
        for (score, expected) in [(419, 0), (420, 500), (749, 500), (750, 1000)] {
            let mut request = default_request();
            request.muscle_score_pm = score;
            assert_eq!(verify(&request).quantized_weight_pm, expected);
        }
    }

    #[test]
    fn maps_each_role_weight_code() {
        for (role, expected) in [(0, 1000), (1, 500), (2, 0)] {
            let mut request = default_request();
            request.muscle_role_code = role;
            assert_eq!(verify(&request).expected_role_weight, expected);
        }
    }

    #[test]
    fn rejects_malformed_tags_counts_bits_sign_overflow_trailing_and_utf8() {
        let valid = "V1\t30\t45\t45\t80\t70\t500\t0\t0\t0\t699\t699\t419\t0\n";
        for bad in [
            valid.replace("V1", "V2"),
            "V1\t30\t45\t45\t80\t70\t500\t0\t0\t0\t699\t699\t419\n".to_string(),
            valid.replace('\n', "\t0\n"),
            valid.replace("\t0\t0\t0\t699", "\t2\t0\t0\t699"),
            valid.replace("\t30\t", "\t-30\t"),
            valid.replace("\t30\t", "\t+30\t"),
            valid.replace("\t30\t", "\t999999999999999999999\t"),
            format!("{valid}junk"),
        ] {
            assert!(parse_request(bad.as_bytes()).is_err(), "accepted {bad:?}");
        }
        assert!(parse_request(&[0xff, b'\n']).is_err());
    }

    #[test]
    fn rejects_values_outside_the_go_validator_ranges() {
        let baseline = [
            "30", "45", "45", "80", "70", "500", "0", "0", "0", "699", "699", "419", "0",
        ];
        for (index, invalid) in [
            (0, "211"),
            (1, "181"),
            (2, "181"),
            (3, "256"),
            (4, "256"),
            (5, "2001"),
            (9, "1001"),
            (10, "1001"),
            (11, "1001"),
            (12, "3"),
        ] {
            let mut fields = baseline;
            fields[index] = invalid;
            assert!(
                parse_request(request_line(&fields.join("\t")).as_slice()).is_err(),
                "accepted field {index}={invalid}"
            );
        }
    }

    #[test]
    fn v2_parses_and_verifies_valid_baseline() {
        let req = default_request_v2();
        let encoded = encode_v2(&req);
        let parsed = parse_request_v2(&encoded).expect("parse valid v2");
        assert_eq!(parsed, req);
        let resp = verify_v2(&parsed);
        assert!(resp.passed);
        assert_eq!(resp.status, STATUS_VALID);
        assert!(resp.violation_codes.is_empty());
        assert_eq!(resp.primary_count, 1);
        assert_eq!(
            serialize_v2(&resp),
            "V2\t1\t0\t150\t2\t75\t65\t0\t0\t0\t0\t1\t-\tpectoralis-sternal:0:1000\n"
        );
    }

    #[test]
    fn v2_covers_all_15_invariants() {
        // INV-01: unknown muscle dropped
        {
            let mut req = default_request_v2();
            req.muscles.push(MuscleInputV2 {
                id: "hallucinated-muscle".to_string(),
                role_code: ROLE_PRIMARY,
                weight_pm: 1000,
                score_pm: 900,
            });
            let res = verify_v2(&req);
            assert!(res.passed);
            assert_eq!(res.status, STATUS_AUTO_CORRECTED);
            assert_eq!(res.violation_codes, vec!["INV-01_UNKNOWN_MUSCLE_ID"]);
            assert_eq!(res.corrected_muscles.len(), 1);
        }

        // INV-02: all 6 antagonist pairs
        for (a, b) in ANTAGONIST_PAIRS {
            let mut req = default_request_v2();
            req.actions_pm = [0u16; ACTION_COUNT];
            req.actions_pm[a] = 700;
            req.actions_pm[b] = 700;
            let res = verify_v2(&req);
            assert!(!res.passed, "pair ({a}, {b}) must hard reject");
            assert_eq!(res.status, STATUS_HARD_REJECT_RETRY);
            assert!(res.violation_codes.contains(&"INV-02_ANTAGONIST_CONFLICT"));
        }

        // INV-03: empty kinematics (max < 500)
        {
            let mut req = default_request_v2();
            req.actions_pm = [499u16; ACTION_COUNT];
            let res = verify_v2(&req);
            assert!(!res.passed);
            assert!(res.violation_codes.contains(&"INV-03_EMPTY_KINEMATICS"));
        }

        // INV-04: Lombard's paradox
        {
            let mut req = default_request_v2();
            req.actions_pm[ACT_HIP_EXTENSION] = 350;
            req.actions_pm[ACT_KNEE_EXTENSION] = 500;
            req.has_rectus_femoris_region = true;
            req.muscles.push(MuscleInputV2 {
                id: "rectus-femoris".to_string(),
                role_code: ROLE_PRIMARY,
                weight_pm: 1000,
                score_pm: 800,
            });
            let res = verify_v2(&req);
            assert!(res.passed);
            assert!(!res.has_rectus_femoris_region);
            assert!(res
                .violation_codes
                .contains(&"INV-04_BIARTICULAR_RF_INHIBITION"));
            assert!(res.corrected_muscles.contains(&CorrectedMuscleV2 {
                id: "rectus-femoris".to_string(),
                role_code: ROLE_STABILIZER,
                weight_pm: 0,
            }));
        }

        // INV-05: Gastroc active insufficiency
        {
            let mut req = default_request_v2();
            req.actions_pm[ACT_ANKLE_PLANTARFLEXION] = 500;
            req.knee_flexion_deg = 65;
            req.has_gastroc_region = true;
            req.muscles = vec![MuscleInputV2 {
                id: "gastrocnemius".to_string(),
                role_code: ROLE_PRIMARY,
                weight_pm: 1000,
                score_pm: 900,
            }];
            let res = verify_v2(&req);
            assert!(res.passed);
            assert!(!res.has_gastroc_region);
            assert!(res.has_soleus_region);
            assert!(res
                .violation_codes
                .contains(&"INV-05_GASTROC_ACTIVE_INSUFFICIENCY"));
            assert_eq!(res.primary_count, 1);
            assert!(res.corrected_muscles.contains(&CorrectedMuscleV2 {
                id: "soleus".to_string(),
                role_code: ROLE_PRIMARY,
                weight_pm: 1000,
            }));
        }

        // INV-06: Seated hamstring stretch
        {
            let mut req = default_request_v2();
            req.actions_pm[ACT_KNEE_FLEXION] = 700;
            req.hip_flexion_deg = 60;
            req.stretch_score = 2;
            let res = verify_v2(&req);
            assert_eq!(res.stretch_score, 3);
            assert!(res.violation_codes.contains(&"INV-06_SEATED_HAM_STRETCH"));
        }

        // INV-07: Overhead triceps long head
        {
            let mut req = default_request_v2();
            req.actions_pm[ACT_ELBOW_EXTENSION] = 750;
            req.shoulder_flexion_deg = 75;
            req.triceps_long_head_region_pm = 500;
            let res = verify_v2(&req);
            assert_eq!(res.triceps_long_head_region_pm, 1000);
            assert!(res
                .violation_codes
                .contains(&"INV-07_TRICEPS_OVERHEAD_LONG_HEAD"));
        }

        // INV-08: Erector spinae stabilization
        {
            let mut req = default_request_v2();
            req.support_type = SUPPORT_FREE_STANDING;
            req.torso_angle_deg = 55;
            let res = verify_v2(&req);
            assert!(res
                .violation_codes
                .contains(&"INV-08_SPINAL_STABILIZATION_REQUIRED"));
            assert!(res.corrected_muscles.contains(&CorrectedMuscleV2 {
                id: "erector-spinae".to_string(),
                role_code: ROLE_STABILIZER,
                weight_pm: 0,
            }));
        }

        // INV-09 & INV-10: Axial floor & supported cap
        {
            let mut req = default_request_v2();
            req.support_type = SUPPORT_FREE_STANDING;
            req.torso_angle_deg = 80;
            req.implement = IMPLEMENT_BARBELL;
            req.actions_pm[ACT_KNEE_EXTENSION] = 800;
            req.axial_load_pm = 500;
            let res = verify_v2(&req);
            assert_eq!(res.axial_load_pm, 1500);
            assert!(res.violation_codes.contains(&"INV-09_FREE_AXIAL_FLOOR"));

            req.support_type = SUPPORT_MACHINE_GUIDED;
            req.axial_load_pm = 1000;
            let res_cap = verify_v2(&req);
            assert_eq!(res_cap.axial_load_pm, 150);
            assert!(res_cap
                .violation_codes
                .contains(&"INV-10_SUPPORTED_AXIAL_CAP"));
        }

        // INV-11: Impossible angles
        {
            let mut req = default_request_v2();
            req.bench_angle_deg = -31;
            let res = verify_v2(&req);
            assert!(!res.passed);
            assert!(res.violation_codes.contains(&"INV-11_IMPOSSIBLE_ANGLES"));
        }

        // INV-12 & INV-13: Weight quantization and role mismatch
        {
            let mut req = default_request_v2();
            req.muscles = vec![MuscleInputV2 {
                id: "pectoralis-sternal".to_string(),
                role_code: ROLE_PRIMARY,
                weight_pm: 333,
                score_pm: 200,
            }];
            let res = verify_v2(&req);
            assert!(res.passed);
            assert!(res.violation_codes.contains(&"INV-12_WEIGHT_QUANTIZATION"));
            assert!(res.violation_codes.contains(&"INV-13_ROLE_WEIGHT_MISMATCH"));
            assert_eq!(res.corrected_muscles[0].weight_pm, 1000);
        }

        // INV-14: SFR bounds
        {
            let mut req = default_request_v2();
            req.sfr_base10 = 120;
            req.sfr_long10 = 110;
            let res = verify_v2(&req);
            assert_eq!((res.sfr_base10, res.sfr_long10), (100, 100));
            assert!(res.violation_codes.contains(&"INV-14_SFR_BOUNDS"));
        }

        // INV-15: No primary muscle
        {
            let mut req = default_request_v2();
            req.muscles = vec![MuscleInputV2 {
                id: "pectoralis-sternal".to_string(),
                role_code: ROLE_STABILIZER,
                weight_pm: 0,
                score_pm: 200,
            }];
            let res = verify_v2(&req);
            assert!(!res.passed);
            assert_eq!(res.primary_count, 0);
            assert!(res.violation_codes.contains(&"INV-15_NO_PRIMARY_MUSCLE"));
        }
    }

    #[test]
    fn v2_rejects_malformed_inputs_and_duplicate_muscles() {
        let mut req = default_request_v2();
        req.muscles.push(MuscleInputV2 {
            id: "pectoralis-sternal".to_string(),
            role_code: ROLE_PRIMARY,
            weight_pm: 1000,
            score_pm: 900,
        });
        assert!(parse_request_v2(&encode_v2(&req)).is_err());

        let bad_neg_zero = encode_v2(&default_request_v2());
        let bad_str = String::from_utf8(bad_neg_zero)
            .unwrap()
            .replacen("V2\t0\t", "V2\t-0\t", 1);
        assert!(parse_request_v2(bad_str.as_bytes()).is_err());
    }

    #[test]
    fn bounded_line_reader_enforces_limit_and_eof() {
        let data = b"V1\ta\nV2\tb\n";
        let mut reader = BufReader::new(&data[..]);
        let mut buf = Vec::new();
        assert_eq!(read_bounded_line(&mut reader, &mut buf, 16), Ok(true));
        assert_eq!(buf, b"V1\ta\n");
        assert_eq!(read_bounded_line(&mut reader, &mut buf, 16), Ok(true));
        assert_eq!(buf, b"V2\tb\n");
        assert_eq!(read_bounded_line(&mut reader, &mut buf, 16), Ok(false));

        let truncated = b"V1\ta";
        let mut reader2 = BufReader::new(&truncated[..]);
        assert!(read_bounded_line(&mut reader2, &mut buf, 16).is_err());

        let too_long = b"12345678901234567\n";
        let mut reader3 = BufReader::new(&too_long[..]);
        assert!(read_bounded_line(&mut reader3, &mut buf, 16).is_err());
    }
}
