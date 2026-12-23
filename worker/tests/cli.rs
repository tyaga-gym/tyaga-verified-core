use std::io::Write;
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

#[test]
fn cli_writes_one_response_for_one_valid_record() {
    let output = run(b"V1\t30\t45\t45\t80\t70\t500\t0\t0\t0\t699\t699\t419\t0\n");
    assert!(output.status.success());
    assert_eq!(output.stdout, b"V1\t1\t0\t80\t70\t500\t0\t1000\n");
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
        assert!(output.stdout.is_empty(), "successful-looking stdout: {:?}", output.stdout);
        assert!(!output.stderr.is_empty());
    }
}
