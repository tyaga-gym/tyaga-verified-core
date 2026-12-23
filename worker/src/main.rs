use std::io::{self, Read, Write};

const MAX_RECORD_BYTES: usize = 4096;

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

fn parse_request(input: &[u8]) -> Result<Request, String> {
    if input.len() > MAX_RECORD_BYTES {
        return Err("record exceeds size limit".to_string());
    }
    if input.is_empty() || input.last() != Some(&b'\n') {
        return Err("record must end with one newline".to_string());
    }
    if input[..input.len() - 1].contains(&b'\n') || input.contains(&b'\r') {
        return Err("multiple records or invalid line ending".to_string());
    }
    let record = std::str::from_utf8(&input[..input.len() - 1])
        .map_err(|_| "record is not valid UTF-8".to_string())?;
    let fields: Vec<&str> = record.split('\t').collect();
    if fields.len() != 14 || fields[0] != "V1" {
        return Err("expected V1 plus exactly 13 fields".to_string());
    }

    fn number<T>(value: &str, index: usize, max: u64) -> Result<T, String>
    where
        T: TryFrom<u64>,
    {
        if value.is_empty() || !value.bytes().all(|byte| byte.is_ascii_digit()) {
            return Err(format!("field {index} must be unsigned decimal digits"));
        }
        let parsed = value
            .parse::<u64>()
            .map_err(|_| format!("field {index} overflows"))?;
        if parsed > max {
            return Err(format!("field {index} is out of range"));
        }
        T::try_from(parsed).map_err(|_| format!("field {index} is out of range"))
    }
    fn bit(value: &str, index: usize) -> Result<bool, String> {
        match value {
            "0" => Ok(false),
            "1" => Ok(true),
            _ => Err(format!("field {index} must be 0 or 1")),
        }
    }

    let bench_plus_30 = number::<u8>(fields[1], 1, 255)?;
    if bench_plus_30 > 210 && bench_plus_30 != 255 {
        return Err("field 1 is out of range".to_string());
    }
    Ok(Request {
        bench_plus_30,
        shoulder_plane_deg: number(fields[2], 2, 180)?,
        torso_angle_deg: number(fields[3], 3, 180)?,
        raw_sfr_base10: number(fields[4], 4, 255)?,
        raw_sfr_long10: number(fields[5], 5, 255)?,
        axial_load_pm: number(fields[6], 6, 2000)?,
        is_supported: bit(fields[7], 7)?,
        is_free_heavy_legs: bit(fields[8], 8)?,
        is_high_drive: bit(fields[9], 9)?,
        antagonist_a_pm: number(fields[10], 10, 1000)?,
        antagonist_b_pm: number(fields[11], 11, 1000)?,
        muscle_score_pm: number(fields[12], 12, 1000)?,
        muscle_role_code: number(fields[13], 13, 2)?,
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
        quantized_weight_pm: if request.muscle_score_pm >= 750 {
            1000
        } else if request.muscle_score_pm >= 420 {
            500
        } else {
            0
        },
        expected_role_weight: match request.muscle_role_code {
            0 => 1000,
            1 => 500,
            _ => 0,
        },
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

fn run() -> Result<(), String> {
    let mut input = Vec::new();
    io::stdin()
        .take((MAX_RECORD_BYTES + 1) as u64)
        .read_to_end(&mut input)
        .map_err(|e| format!("read stdin: {e}"))?;
    let request = parse_request(&input)?;
    let output = serialize(&verify(&request));
    io::stdout()
        .write_all(output.as_bytes())
        .and_then(|_| io::stdout().flush())
        .map_err(|e| format!("write stdout: {e}"))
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
            valid.replace("\n", "\t0\n"),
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
}
