use std::io::{BufRead, BufReader, Write};
use std::process::{Command, Stdio};

fn run(input: &[u8]) -> std::process::Output {
    let mut child = Command::new(env!("CARGO_BIN_EXE_tyaga-verifier-worker"))
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn worker");
    child.stdin.take().unwrap().write_all(input).unwrap();
    child.wait_with_output().unwrap()
}

fn run_args(args: &[&str], input: &[u8]) -> std::process::Output {
    let mut child = Command::new(env!("CARGO_BIN_EXE_tyaga-verifier-worker"))
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn worker");
    child.stdin.take().unwrap().write_all(input).unwrap();
    child.wait_with_output().unwrap()
}

const VALID_V1: &[u8] = b"V1\t30\t45\t45\t80\t70\t500\t0\t0\t0\t699\t699\t419\t0\n";
const VALID_V2: &[u8] = b"V2\t0\t45\t0\t0\t0\t0\t2\t0\t0\t150\t2\t75\t65\t0\t0\t0\t0\t900\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\tpectoralis-sternal:0:1000:900\n";

#[test]
fn cli_writes_one_response_for_one_valid_record() {
    let output = run(VALID_V1);
    assert!(output.status.success());
    assert_eq!(output.stdout, b"V1\t1\t0\t80\t70\t500\t0\t1000\n");
    assert!(output.stderr.is_empty());
}

#[test]
fn cli_writes_one_response_for_one_valid_v2_record() {
    let output = run(VALID_V2);
    assert!(output.status.success());
    assert_eq!(
        output.stdout,
        b"V2\t1\t0\t150\t2\t75\t65\t0\t0\t0\t0\t1\t-\tpectoralis-sternal:0:1000\n"
    );
    assert!(output.stderr.is_empty());
}

#[test]
fn cli_rejects_bad_framing_without_success_stdout() {
    for input in [
        b"".as_slice(),
        b"V1\t30\t45\t45\t80\t70\t500\t0\t0\t0\t699\t699\t419\t0".as_slice(),
        b"V1\t30\t45\t45\t80\t70\t500\t0\t0\t0\t699\t699\t419\t0\nextra\n".as_slice(),
        b"V1\t30\t45\t45\t80\t70\t500\t0\t0\t0\t699\t699\t419\t0\nV1\t30\t45\t45\t80\t70\t500\t0\t0\t0\t699\t699\t419\t0\n".as_slice(),
        &[0xff, b'\n'],
        &vec![b'x'; 4097],
    ] {
        let output = run(input);
        assert!(!output.status.success(), "input was accepted: {input:?}");
        assert!(
            output.stdout.is_empty(),
            "successful-looking stdout: {:?}",
            output.stdout
        );
        assert!(!output.stderr.is_empty());
    }
}

#[test]
fn daemon_streams_multiple_v1_and_v2_records_and_flushes_immediately() {
    let mut child = Command::new(env!("CARGO_BIN_EXE_tyaga-verifier-worker"))
        .arg("--daemon")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn daemon worker");

    let mut stdin = child.stdin.take().unwrap();
    let mut stdout = BufReader::new(child.stdout.take().unwrap());

    for round in 0..5 {
        stdin.write_all(VALID_V1).unwrap();
        stdin.flush().unwrap();
        let mut line = String::new();
        stdout.read_line(&mut line).unwrap();
        assert_eq!(line, "V1\t1\t0\t80\t70\t500\t0\t1000\n", "v1 round {round}");

        stdin.write_all(VALID_V2).unwrap();
        stdin.flush().unwrap();
        line.clear();
        stdout.read_line(&mut line).unwrap();
        assert_eq!(
            line, "V2\t1\t0\t150\t2\t75\t65\t0\t0\t0\t0\t1\t-\tpectoralis-sternal:0:1000\n",
            "v2 round {round}"
        );
    }

    drop(stdin);
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success());
    assert!(output.stderr.is_empty());
}

#[test]
fn daemon_fails_closed_on_malformed_line_overflow_or_bad_args() {
    let bad_second_line = [VALID_V1, b"V1\tbad\n"].concat();
    let output = run_args(&["--daemon"], &bad_second_line);
    assert!(!output.status.success());
    assert_eq!(output.stdout, b"V1\t1\t0\t80\t70\t500\t0\t1000\n");
    assert!(!output.stderr.is_empty());

    let overflow = vec![b'x'; 16385];
    let output_overflow = run_args(&["--daemon"], &overflow);
    assert!(!output_overflow.status.success());
    assert!(output_overflow.stdout.is_empty());
    assert!(!output_overflow.stderr.is_empty());

    let truncated = b"V1\t30\t45\t45\t80\t70\t500\t0\t0\t0\t699\t699\t419\t0";
    let output_trunc = run_args(&["--daemon"], truncated);
    assert!(!output_trunc.status.success());
    assert!(output_trunc.stdout.is_empty());

    let bad_flag = run_args(&["--unknown"], VALID_V1);
    assert!(!bad_flag.status.success());
    assert!(bad_flag.stdout.is_empty());
    assert!(!bad_flag.stderr.is_empty());
}
