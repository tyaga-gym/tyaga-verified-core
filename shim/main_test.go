package main

import (
	"bytes"
	"encoding/json"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func makeWorker(t *testing.T, script string, executable bool) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "worker")
	if err := os.WriteFile(path, []byte("#!/bin/sh\n"+script+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	mode := os.FileMode(0o600)
	if executable {
		mode = 0o700
	}
	if err := os.Chmod(path, mode); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestNewServerRequiresConfiguredExecutable(t *testing.T) {
	if _, err := NewServer(""); err == nil {
		t.Fatal("empty worker path must fail startup")
	}
	if _, err := NewServer("   "); err == nil {
		t.Fatal("whitespace-only worker path must fail startup")
	}
	if _, err := NewServer(filepath.Join(t.TempDir(), "missing")); err == nil {
		t.Fatal("missing worker path must fail startup")
	}
	if _, err := NewServer(t.TempDir()); err == nil {
		t.Fatal("directory worker path must fail startup")
	}
	path := makeWorker(t, "exit 0", false)
	if _, err := NewServer(path); err == nil {
		t.Fatal("non-executable worker must fail startup")
	}
}

func TestNewServerResolvesRelativeWorkerPath(t *testing.T) {
	dir := t.TempDir()
	workerPath := filepath.Join(dir, "worker-rel")
	if err := os.WriteFile(workerPath, []byte("#!/bin/sh\ncat >/dev/null\nprintf 'V1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\n'\n"), 0o700); err != nil {
		t.Fatal(err)
	}
	origDir, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Chdir(dir); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chdir(origDir) })

	srv, err := NewServer("worker-rel")
	if err != nil {
		t.Fatalf("NewServer relative path: %v", err)
	}
	if !filepath.IsAbs(srv.workerBin) {
		t.Fatalf("workerBin must be absolute, got %q", srv.workerBin)
	}
	reqBody, _ := json.Marshal(VerifyRequest{RawSfrBase10: 65, RawSfrLong10: 50, AxialLoadPm: 150, MuscleScorePm: 500})
	req := httptest.NewRequest(http.MethodPost, "/v1/verify", bytes.NewReader(reqBody))
	res := httptest.NewRecorder()
	srv.Handler().ServeHTTP(res, req)
	if res.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200: %s", res.Code, res.Body.String())
	}
}

func TestServerPreservesWorkerDigestAndHealthz(t *testing.T) {
	path := makeWorker(t, "cat >/dev/null\nprintf 'V1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\n'", true)
	want, err := computeFileSHA256(path)
	if err != nil {
		t.Fatal(err)
	}
	srv, err := NewServer(path)
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	res := httptest.NewRecorder()
	srv.Handler().ServeHTTP(res, req)
	if res.Code != http.StatusOK {
		t.Fatalf("healthz status = %d, want 200", res.Code)
	}
	var health struct {
		OK           bool   `json:"ok"`
		Engine       string `json:"engine"`
		BinarySha256 string `json:"binarySha256"`
	}
	if err := json.Unmarshal(res.Body.Bytes(), &health); err != nil {
		t.Fatalf("decode healthz: %v", err)
	}
	if !health.OK {
		t.Fatal("healthz ok = false, want true")
	}
	if health.Engine != "rust-v1" {
		t.Fatalf("healthz engine = %q, want rust-v1", health.Engine)
	}
	if health.BinarySha256 != want || want == "" {
		t.Fatalf("healthz binarySha256 = %q, want %q", health.BinarySha256, want)
	}
}

func TestWireV1EncodeAndParseRoundTrip(t *testing.T) {
	req := VerifyRequest{
		BenchAngleDeg: -30, ShoulderPlaneDeg: 90, TorsoAngleDeg: 0,
		RawSfrBase10: 65, RawSfrLong10: 80, AxialLoadPm: 1000,
		IsSupported: true, AntagonistAPm: 750, AntagonistBPm: 700,
		MuscleScorePm: 420, MuscleRoleCode: 1,
	}
	if got := req.EncodeWireV1(); got != "V1\t0\t90\t0\t65\t80\t1000\t1\t0\t0\t750\t700\t420\t1\n" {
		t.Fatalf("unexpected wire encoding: %q", got)
	}
	invalidAngleReq := req
	invalidAngleReq.BenchAngleDeg = -31
	if got := invalidAngleReq.EncodeWireV1(); !strings.HasPrefix(got, "V1\t255\t") {
		t.Fatalf("expected invalid angle sentinel 255, got %q", got)
	}
	resp, err := ParseWireV1Response("V1\t1\t1\t65\t65\t150\t500\t500\n", "rust-v1")
	if err != nil {
		t.Fatalf("unexpected parse error: %v", err)
	}
	want := VerifyResponse{
		AnglesValid:         true,
		AntagonistConflict:  true,
		SfrBase10:           65,
		SfrLong10:           65,
		AxialLoadPm:         150,
		QuantizedWeightPm:   500,
		ExpectedRoleWeight:  500,
		WireProtocolVersion: "v1",
		Engine:              "rust-v1",
	}
	if resp != want {
		t.Fatalf("got %+v, want %+v", resp, want)
	}
}

func TestWireV1RejectsMalformedRecords(t *testing.T) {
	bad := []string{
		"",
		"V1\t1\t0\t65\t50\t150\t500\t1000",
		"V1\t1\t0\t65\t50\t150\t500\t1000\r\n",
		"V2\t1\t0\t65\t50\t150\t500\t1000\n",
		"V1\t1\t0\t65\t50\t150\t500\n",
		"V1\t1\t0\t65\t50\t150\t500\t1000\t0\n",
		"V1\t2\t0\t65\t50\t150\t500\t1000\n",
		"V1\t-1\t0\t65\t50\t150\t500\t1000\n",
		"V1\t1x\t0\t65\t50\t150\t500\t1000\n",
		"V1\t+1\t0\t65\t50\t150\t500\t1000\n",
		"V1\t1\t0\t65 \t50\t150\t500\t1000\n",
		"V1\t1\t0\t9\t50\t150\t500\t1000\n",
		"V1\t1\t0\t101\t50\t150\t500\t1000\n",
		"V1\t1\t0\t65\t9\t150\t500\t1000\n",
		"V1\t1\t0\t50\t51\t150\t500\t1000\n",
		"V1\t1\t0\t65\t50\t2001\t500\t1000\n",
		"V1\t1\t0\t65\t50\t150\t420\t1000\n",
		"V1\t1\t0\t65\t50\t150\t1001\t1000\n",
		"V1\t1\t0\t65\t50\t150\t500\t250\n",
		"V1\t1\t0\t65\t50\t150\t500\t1000\njunk",
		"V1\t1\t0\t65\t50\t150\t500\t1000\nV1\t1\t0\t65\t50\t150\t500\t1000\n",
	}
	for _, wire := range bad {
		if _, err := ParseWireV1Response(wire, "rust-v1"); err == nil {
			t.Errorf("accepted malformed wire record %q", wire)
		}
	}
}

func TestHTTPInvalidAndTrailingJSONWithoutCallingWorker(t *testing.T) {
	marker := filepath.Join(t.TempDir(), "worker-called")
	path := makeWorker(t, "touch '"+marker+"'\nexit 1", true)
	srv, err := NewServer(path)
	if err != nil {
		t.Fatal(err)
	}
	for _, body := range []string{
		`{`,
		`{"benchAngleDeg":0,"extra":1}`,
		`{"benchAngleDeg":0} {}`,
		`{"benchAngleDeg":0} trailing`,
		`""`,
		`null`,
	} {
		req := httptest.NewRequest(http.MethodPost, "/v1/verify", bytes.NewBufferString(body))
		res := httptest.NewRecorder()
		srv.Handler().ServeHTTP(res, req)
		if res.Code != http.StatusBadRequest {
			t.Errorf("body %q status = %d, want 400", body, res.Code)
		}
	}
	if _, err := os.Stat(marker); !os.IsNotExist(err) {
		t.Fatalf("worker must not be called on invalid JSON (stat err=%v)", err)
	}
}

func TestHTTPWorkerSuccessReportsRustEngineAndDigest(t *testing.T) {
	path := makeWorker(t, "cat >/dev/null\nprintf 'V1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\n'", true)
	wantDigest, err := computeFileSHA256(path)
	if err != nil {
		t.Fatal(err)
	}
	srv, err := NewServer(path)
	if err != nil {
		t.Fatal(err)
	}
	reqBody, _ := json.Marshal(VerifyRequest{BenchAngleDeg: 0, ShoulderPlaneDeg: 45, TorsoAngleDeg: 45, RawSfrBase10: 65, RawSfrLong10: 50, AxialLoadPm: 150, MuscleScorePm: 500})
	req := httptest.NewRequest(http.MethodPost, "/v1/verify", bytes.NewReader(reqBody))
	res := httptest.NewRecorder()
	srv.Handler().ServeHTTP(res, req)
	if res.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200: %s", res.Code, res.Body.String())
	}
	if got := res.Header().Get("X-Verifier-Engine"); got != "rust-v1" {
		t.Fatalf("engine header = %q, want rust-v1", got)
	}
	if got := res.Header().Get("X-Verifier-Binary-Sha256"); got != wantDigest || got == "" {
		t.Fatalf("binary digest header = %q, want %q", got, wantDigest)
	}
	var got VerifyResponse
	if err := json.Unmarshal(res.Body.Bytes(), &got); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if got.Engine != "rust-v1" || got.WireProtocolVersion != "v1" {
		t.Fatalf("unexpected response metadata: %+v", got)
	}
}

func TestHTTPWorkerFailuresFailClosed(t *testing.T) {
	cases := []struct {
		name      string
		script    string
		timeout   time.Duration
		wantErrIn string
	}{
		{name: "nonzero exit", script: "echo boom >&2\nexit 2", wantErrIn: "exit status 2 (stderr=boom)"},
		{name: "malformed stdout", script: "cat >/dev/null\nprintf 'V1\\t1\\t0\\tbad\\n'", wantErrIn: "invalid wire v1 response"},
		{name: "timeout", script: "exec sleep 1", timeout: 100 * time.Millisecond, wantErrIn: "signal: killed"},
		{name: "stdout overflow", script: "cat >/dev/null\nprintf 'V1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\n'\nhead -c 5000 /dev/zero | tr '\\0' 'A'", wantErrIn: "stdout exceeded 4096 bytes"},
		{name: "stderr overflow exit 0", script: "cat >/dev/null\nhead -c 10000 /dev/zero | tr '\\0' 'E' >&2\nprintf 'V1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\n'", wantErrIn: "stderr exceeded 4096 bytes"},
	}
	reqBody, _ := json.Marshal(VerifyRequest{BenchAngleDeg: 0, ShoulderPlaneDeg: 45, TorsoAngleDeg: 45, RawSfrBase10: 65, RawSfrLong10: 50, AxialLoadPm: 150, MuscleScorePm: 500})
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var logs bytes.Buffer
			origWriter := log.Writer()
			log.SetOutput(&logs)
			t.Cleanup(func() { log.SetOutput(origWriter) })

			path := makeWorker(t, tc.script, true)
			srv, err := NewServer(path)
			if err != nil {
				t.Fatal(err)
			}
			if tc.timeout > 0 {
				srv.workerTimeout = tc.timeout
			}
			req := httptest.NewRequest(http.MethodPost, "/v1/verify", bytes.NewReader(reqBody))
			res := httptest.NewRecorder()
			srv.Handler().ServeHTTP(res, req)
			if res.Code != http.StatusServiceUnavailable {
				t.Fatalf("status = %d, want 503: %s", res.Code, res.Body.String())
			}
			if got := res.Header().Get("X-Verifier-Engine"); got != "" {
				t.Fatalf("failed response must not advertise engine %q", got)
			}
			if got := res.Header().Get("X-Verifier-Binary-Sha256"); got != "" {
				t.Fatalf("failed response must not advertise binary digest %q", got)
			}
			logLine := strings.TrimSpace(logs.String())
			var entry struct {
				Event string `json:"event"`
				Err   string `json:"err"`
			}
			// Strip Go log timestamp prefix before parsing the JSON payload.
			idx := strings.IndexByte(logLine, '{')
			if idx < 0 {
				t.Fatalf("expected JSON log line, got %q", logLine)
			}
			if err := json.Unmarshal([]byte(logLine[idx:]), &entry); err != nil {
				t.Fatalf("log line is not valid JSON (%q): %v", logLine[idx:], err)
			}
			if entry.Event != "verifier_worker_error" || !strings.Contains(entry.Err, tc.wantErrIn) {
				t.Fatalf("got log entry %+v, want event=verifier_worker_error containing %q", entry, tc.wantErrIn)
			}
		})
	}
}

func TestHTTPRealRustWorkerSmoke(t *testing.T) {
	workerBin := os.Getenv("VERIFIER_WORKER_BIN")
	if workerBin == "" {
		workerBin = filepath.Join("..", "worker", "target", "release", "tyaga-verifier-worker")
	}
	if _, err := os.Stat(workerBin); err != nil {
		t.Skipf("real Rust worker not built at %s: %v", workerBin, err)
	}
	wantDigest, err := computeFileSHA256(workerBin)
	if err != nil {
		t.Fatal(err)
	}
	srv, err := NewServer(workerBin)
	if err != nil {
		t.Fatal(err)
	}
	reqBody, _ := json.Marshal(VerifyRequest{
		BenchAngleDeg: -31, ShoulderPlaneDeg: 45, TorsoAngleDeg: 45,
		RawSfrBase10: 5, RawSfrLong10: 99, AxialLoadPm: 500,
		IsSupported: true, IsFreeHeavyLegs: true, IsHighDrive: true,
		AntagonistAPm: 700, AntagonistBPm: 700,
		MuscleScorePm: 750, MuscleRoleCode: 1,
	})
	req := httptest.NewRequest(http.MethodPost, "/v1/verify", bytes.NewReader(reqBody))
	res := httptest.NewRecorder()
	srv.Handler().ServeHTTP(res, req)
	if res.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200: %s", res.Code, res.Body.String())
	}
	if got := res.Header().Get("X-Verifier-Engine"); got != "rust-v1" {
		t.Fatalf("engine header = %q, want rust-v1", got)
	}
	if got := res.Header().Get("X-Verifier-Binary-Sha256"); got != wantDigest {
		t.Fatalf("digest header = %q, want %q", got, wantDigest)
	}
	var got VerifyResponse
	if err := json.Unmarshal(res.Body.Bytes(), &got); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	want := VerifyResponse{
		AnglesValid:         false,
		AntagonistConflict:  true,
		SfrBase10:           10,
		SfrLong10:           10,
		AxialLoadPm:         150,
		QuantizedWeightPm:   1000,
		ExpectedRoleWeight:  500,
		WireProtocolVersion: "v1",
		Engine:              "rust-v1",
	}
	if got != want {
		t.Fatalf("got %+v, want %+v", got, want)
	}
}
