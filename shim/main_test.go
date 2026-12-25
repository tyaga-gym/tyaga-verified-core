package main

import (
	"bytes"
	"encoding/json"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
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

func sampleV2Request() VerifyV2Request {
	actions := make([]int, actionCountV2)
	actions[0] = 900 // shoulder_horizontal_adduction
	return VerifyV2Request{
		BenchAngleDeg:           0,
		ShoulderPlaneDeg:        45,
		TorsoAngleDeg:           0,
		ShoulderFlexionDeg:      0,
		HipFlexionDeg:           0,
		KneeFlexionDeg:          0,
		SupportTypeCode:         2, // lying
		ImplementCode:           0, // barbell
		RomCode:                 0, // full
		AxialLoadPm:             150,
		StretchScore:            2,
		RawSfrBase10:            75,
		RawSfrLong10:            65,
		HasRectusFemorisRegion:  false,
		HasGastrocRegion:        false,
		HasSoleusRegion:         false,
		TricepsLongHeadRegionPm: 0,
		ActionsPm:               actions,
		Muscles: []VerifyV2MuscleInput{
			{ID: "pectoralis-sternal", RoleCode: 0, WeightPm: 1000, ScorePm: 900},
		},
	}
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

func TestParsePoolSizeValidation(t *testing.T) {
	n, err := parsePoolSize("")
	if err != nil || n < 1 || n > 4 {
		t.Fatalf("default pool size invalid: n=%d err=%v", n, err)
	}
	for _, valid := range []string{"1", "4", "32"} {
		if _, err := parsePoolSize(valid); err != nil {
			t.Fatalf("parsePoolSize(%q) unexpected err: %v", valid, err)
		}
	}
	for _, invalid := range []string{"0", "-1", "33", "abc", "1.5"} {
		if _, err := parsePoolSize(invalid); err == nil {
			t.Fatalf("parsePoolSize(%q) must fail", invalid)
		}
	}
}

func TestNewServerResolvesRelativeWorkerPath(t *testing.T) {
	dir := t.TempDir()
	workerPath := filepath.Join(dir, "worker-rel")
	if err := os.WriteFile(workerPath, []byte("#!/bin/sh\nIFS= read -r _\nprintf 'V1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\n'\n"), 0o700); err != nil {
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
	t.Cleanup(srv.Close)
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
	path := makeWorker(t, "while IFS= read -r _; do printf 'V1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\n'; done", true)
	want, err := computeFileSHA256(path)
	if err != nil {
		t.Fatal(err)
	}
	srv, err := NewServerWithPoolSize(path, 2)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(srv.Close)
	req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	res := httptest.NewRecorder()
	srv.Handler().ServeHTTP(res, req)
	if res.Code != http.StatusOK {
		t.Fatalf("healthz status = %d, want 200", res.Code)
	}
	var health struct {
		OK           bool     `json:"ok"`
		Engine       string   `json:"engine"`
		Protocols    []string `json:"protocols"`
		BinarySha256 string   `json:"binarySha256"`
		PoolSize     int      `json:"poolSize"`
		WorkerSpawns int64    `json:"workerSpawns"`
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
	if !reflect.DeepEqual(health.Protocols, []string{"v1", "v2"}) {
		t.Fatalf("healthz protocols = %v, want [v1 v2]", health.Protocols)
	}
	if health.BinarySha256 != want || want == "" {
		t.Fatalf("healthz binarySha256 = %q, want %q", health.BinarySha256, want)
	}
	if health.PoolSize != 2 || health.WorkerSpawns != 0 {
		t.Fatalf("unexpected pool stats before first request: %+v", health)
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

func TestWireV2EncodeParseAndRejectMalformed(t *testing.T) {
	req := sampleV2Request()
	if err := req.Validate(); err != nil {
		t.Fatalf("sampleV2Request invalid: %v", err)
	}
	encoded := req.EncodeWireV2()
	if !strings.HasPrefix(encoded, "V2\t0\t45\t0\t0\t0\t0\t2\t0\t0\t150\t2\t75\t65\t0\t0\t0\t0\t900\t") ||
		!strings.HasSuffix(encoded, "\tpectoralis-sternal:0:1000:900\n") {
		t.Fatalf("unexpected v2 encoding: %q", encoded)
	}

	resp, err := ParseWireV2Response(
		"V2\t1\t1\t150\t3\t75\t65\t0\t0\t1\t1000\t1\tINV-06_SEATED_HAM_STRETCH,INV-07_TRICEPS_OVERHEAD_LONG_HEAD\terector-spinae:2:0,pectoralis-sternal:0:1000\n",
		"rust-v2",
	)
	if err != nil {
		t.Fatalf("unexpected v2 parse error: %v", err)
	}
	if !resp.Passed || resp.Status != "auto_corrected" || resp.PrimaryCount != 1 || len(resp.ViolationCodes) != 2 || len(resp.CorrectedMuscles) != 2 {
		t.Fatalf("unexpected v2 response: %+v", resp)
	}

	bad := []string{
		"",
		"V1\t1\t0\t150\t2\t75\t65\t0\t0\t0\t0\t1\t-\tpectoralis-sternal:0:1000\n",
		// passed=1 with status=2 (hard_reject_retry)
		"V2\t1\t2\t150\t2\t75\t65\t0\t0\t0\t0\t1\tINV-11_IMPOSSIBLE_ANGLES\tpectoralis-sternal:0:1000\n",
		// status=0 with violation
		"V2\t1\t0\t150\t2\t75\t65\t0\t0\t0\t0\t1\tINV-14_SFR_BOUNDS\tpectoralis-sternal:0:1000\n",
		// unknown violation code
		"V2\t1\t1\t150\t2\t75\t65\t0\t0\t0\t0\t1\tINV-99_FAKE\tpectoralis-sternal:0:1000\n",
		// unknown muscle id in corrected output
		"V2\t1\t0\t150\t2\t75\t65\t0\t0\t0\t0\t1\t-\tfake-muscle:0:1000\n",
		// unsorted corrected muscles
		"V2\t1\t0\t150\t2\t75\t65\t0\t0\t0\t0\t1\t-\tpectoralis-sternal:0:1000,erector-spinae:2:0\n",
		// role/weight mismatch
		"V2\t1\t0\t150\t2\t75\t65\t0\t0\t0\t0\t1\t-\tpectoralis-sternal:0:500\n",
		// primaryCount mismatch
		"V2\t1\t0\t150\t2\t75\t65\t0\t0\t0\t0\t2\t-\tpectoralis-sternal:0:1000\n",
		// primaryCount=0 without INV-15
		"V2\t0\t2\t150\t2\t75\t65\t0\t0\t0\t0\t0\tINV-11_IMPOSSIBLE_ANGLES\t-\n",
	}
	for _, wire := range bad {
		if _, err := ParseWireV2Response(wire, "rust-v2"); err == nil {
			t.Errorf("accepted malformed wire v2 record %q", wire)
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
	t.Cleanup(srv.Close)
	for _, endpoint := range []string{"/v1/verify", "/v2/verify"} {
		for _, body := range []string{
			`{`,
			`{"benchAngleDeg":0,"extra":1}`,
			`{"benchAngleDeg":0} {}`,
			`{"benchAngleDeg":0} trailing`,
			`""`,
			`null`,
		} {
			req := httptest.NewRequest(http.MethodPost, endpoint, bytes.NewBufferString(body))
			res := httptest.NewRecorder()
			srv.Handler().ServeHTTP(res, req)
			if res.Code != http.StatusBadRequest {
				t.Errorf("%s body %q status = %d, want 400", endpoint, body, res.Code)
			}
		}
	}
	if _, err := os.Stat(marker); !os.IsNotExist(err) {
		t.Fatalf("worker must not be called on invalid JSON (stat err=%v)", err)
	}
}

func TestHTTPWorkerSuccessReportsRustEngineAndDigest(t *testing.T) {
	path := makeWorker(t, "IFS= read -r _\nprintf 'V1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\n'", true)
	wantDigest, err := computeFileSHA256(path)
	if err != nil {
		t.Fatal(err)
	}
	srv, err := NewServer(path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(srv.Close)
	reqBody, _ := json.Marshal(VerifyRequest{BenchAngleDeg: 0, ShoulderPlaneDeg: 45, TorsoAngleDeg: 45, RawSfrBase10: 65, RawSfrLong10: 50, AxialLoadPm: 150, MuscleScorePm: 500})
	// Run twice to confirm one-shot script works across back-to-back requests too.
	for i := 0; i < 2; i++ {
		req := httptest.NewRequest(http.MethodPost, "/v1/verify", bytes.NewReader(reqBody))
		res := httptest.NewRecorder()
		srv.Handler().ServeHTTP(res, req)
		if res.Code != http.StatusOK {
			t.Fatalf("req %d status = %d, want 200: %s", i, res.Code, res.Body.String())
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
}

func TestHTTPWorkerFailuresFailClosed(t *testing.T) {
	cases := []struct {
		name      string
		script    string
		timeout   time.Duration
		wantErrIn string
	}{
		{name: "nonzero exit", script: "echo boom >&2\nexit 2", wantErrIn: "exit status 2 (stderr=boom)"},
		{name: "malformed stdout", script: "IFS= read -r _\nprintf 'V1\\t1\\t0\\tbad\\n'", wantErrIn: "invalid wire v1 response"},
		{name: "timeout", script: "exec sleep 1", timeout: 100 * time.Millisecond, wantErrIn: "signal: killed"},
		{name: "stdout overflow", script: "IFS= read -r _\nhead -c 5000 /dev/zero | tr '\\0' 'A'\nprintf '\\n'", wantErrIn: "stdout exceeded 4096 bytes"},
		{name: "stderr overflow exit 0", script: "IFS= read -r _\nhead -c 10000 /dev/zero | tr '\\0' 'E' >&2\nprintf 'V1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\n'", wantErrIn: "stderr exceeded 4096 bytes"},
		{name: "unsolicited extra stdout line", script: "IFS= read -r _\nprintf 'V1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\nV1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\n'", wantErrIn: "unexpected extra stdout"},
	}
	reqBody, _ := json.Marshal(VerifyRequest{BenchAngleDeg: 0, ShoulderPlaneDeg: 45, TorsoAngleDeg: 45, RawSfrBase10: 65, RawSfrLong10: 50, AxialLoadPm: 150, MuscleScorePm: 500})
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var logs bytes.Buffer
			origWriter := log.Writer()
			log.SetOutput(&logs)
			t.Cleanup(func() { log.SetOutput(origWriter) })

			path := makeWorker(t, tc.script, true)
			srv, err := NewServerWithPoolSize(path, 1)
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(srv.Close)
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

func TestHTTPRealRustWorkerSmokeAndPersistentPoolReuse(t *testing.T) {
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
	srv, err := NewServerWithPoolSize(workerBin, 4)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(srv.Close)
	handler := srv.Handler()

	// 1. V1 smoke check
	reqBodyV1, _ := json.Marshal(VerifyRequest{
		BenchAngleDeg: -31, ShoulderPlaneDeg: 45, TorsoAngleDeg: 45,
		RawSfrBase10: 5, RawSfrLong10: 99, AxialLoadPm: 500,
		IsSupported: true, IsFreeHeavyLegs: true, IsHighDrive: true,
		AntagonistAPm: 700, AntagonistBPm: 700,
		MuscleScorePm: 750, MuscleRoleCode: 1,
	})
	req := httptest.NewRequest(http.MethodPost, "/v1/verify", bytes.NewReader(reqBodyV1))
	res := httptest.NewRecorder()
	handler.ServeHTTP(res, req)
	if res.Code != http.StatusOK {
		t.Fatalf("v1 status = %d, want 200: %s", res.Code, res.Body.String())
	}
	if got := res.Header().Get("X-Verifier-Engine"); got != "rust-v1" {
		t.Fatalf("v1 engine header = %q, want rust-v1", got)
	}
	if got := res.Header().Get("X-Verifier-Binary-Sha256"); got != wantDigest {
		t.Fatalf("v1 digest header = %q, want %q", got, wantDigest)
	}
	var gotV1 VerifyResponse
	if err := json.Unmarshal(res.Body.Bytes(), &gotV1); err != nil {
		t.Fatalf("decode v1 response: %v", err)
	}
	wantV1 := VerifyResponse{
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
	if gotV1 != wantV1 {
		t.Fatalf("v1 got %+v, want %+v", gotV1, wantV1)
	}

	// 2. V2 smoke check exercising multiple invariants (INV-01, INV-04, INV-08, INV-09, INV-14)
	v2Req := sampleV2Request()
	v2Req.SupportTypeCode = 4 // free_standing
	v2Req.TorsoAngleDeg = 45  // <= 55 triggers INV-08
	v2Req.ImplementCode = 0   // barbell
	v2Req.AxialLoadPm = 500   // < 1000 triggers INV-09 -> 1500
	v2Req.RawSfrBase10 = 120  // triggers INV-14 -> 100
	v2Req.RawSfrLong10 = 110
	v2Req.HasRectusFemorisRegion = true
	v2Req.ActionsPm = make([]int, actionCountV2)
	v2Req.ActionsPm[11] = 800 // hip_extension
	v2Req.ActionsPm[13] = 850 // knee_extension
	v2Req.Muscles = []VerifyV2MuscleInput{
		{ID: "quadriceps-vasti", RoleCode: 0, WeightPm: 1000, ScorePm: 900},
		{ID: "rectus-femoris", RoleCode: 0, WeightPm: 1000, ScorePm: 800},
		{ID: "bogus-hallucination", RoleCode: 1, WeightPm: 500, ScorePm: 600},
	}
	reqBodyV2, _ := json.Marshal(v2Req)
	req2 := httptest.NewRequest(http.MethodPost, "/v2/verify", bytes.NewReader(reqBodyV2))
	res2 := httptest.NewRecorder()
	handler.ServeHTTP(res2, req2)
	if res2.Code != http.StatusOK {
		t.Fatalf("v2 status = %d, want 200: %s", res2.Code, res2.Body.String())
	}
	if got := res2.Header().Get("X-Verifier-Engine"); got != "rust-v2" {
		t.Fatalf("v2 engine header = %q, want rust-v2", got)
	}
	if got := res2.Header().Get("X-Verifier-Binary-Sha256"); got != wantDigest {
		t.Fatalf("v2 digest header = %q, want %q", got, wantDigest)
	}
	var gotV2 VerifyV2Response
	if err := json.Unmarshal(res2.Body.Bytes(), &gotV2); err != nil {
		t.Fatalf("decode v2 response: %v", err)
	}
	if !gotV2.Passed || gotV2.Status != "auto_corrected" || gotV2.AxialLoadPm != 1500 ||
		gotV2.SfrBase10 != 100 || gotV2.SfrLong10 != 100 || gotV2.HasRectusFemorisRegion ||
		gotV2.PrimaryCount != 1 || gotV2.WireProtocolVersion != "v2" || gotV2.Engine != "rust-v2" {
		t.Fatalf("unexpected v2 response: %+v", gotV2)
	}
	wantViols := []string{
		"INV-01_UNKNOWN_MUSCLE_ID",
		"INV-04_BIARTICULAR_RF_INHIBITION",
		"INV-08_SPINAL_STABILIZATION_REQUIRED",
		"INV-09_FREE_AXIAL_FLOOR",
		"INV-14_SFR_BOUNDS",
	}
	if !reflect.DeepEqual(gotV2.ViolationCodes, wantViols) {
		t.Fatalf("v2 violations = %v, want %v", gotV2.ViolationCodes, wantViols)
	}

	// 3. Concurrent + sequential load across 100 mixed V1/V2 requests proving worker reuse (spawns <= poolSize)
	var wg sync.WaitGroup
	errCh := make(chan error, 100)
	for i := 0; i < 100; i++ {
		wg.Add(1)
		i := i
		go func() {
			defer wg.Done()
			var r *http.Request
			if i%2 == 0 {
				r = httptest.NewRequest(http.MethodPost, "/v1/verify", bytes.NewReader(reqBodyV1))
			} else {
				r = httptest.NewRequest(http.MethodPost, "/v2/verify", bytes.NewReader(reqBodyV2))
			}
			rec := httptest.NewRecorder()
			handler.ServeHTTP(rec, r)
			if rec.Code != http.StatusOK {
				errCh <- os.ErrInvalid
			}
		}()
	}
	wg.Wait()
	close(errCh)
	for e := range errCh {
		t.Fatalf("concurrent request failed: %v", e)
	}

	stats := srv.pool.Stats()
	if stats.WorkerSpawns < 1 || stats.WorkerSpawns > int64(stats.PoolSize) {
		t.Fatalf("expected worker reuse with 1 <= workerSpawns <= %d, got %d", stats.PoolSize, stats.WorkerSpawns)
	}
}

func TestPersistentPoolRecoversAfterWorkerFailure(t *testing.T) {
	// Worker answers the first request cleanly, then exits 2 on the second request.
	path := makeWorker(
		t,
		"IFS= read -r _\nprintf 'V1\\t1\\t0\\t65\\t50\\t150\\t500\\t1000\\n'\nIFS= read -r _\necho died-on-second >&2\nexit 2",
		true,
	)
	srv, err := NewServerWithPoolSize(path, 1)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(srv.Close)
	handler := srv.Handler()
	reqBody, _ := json.Marshal(VerifyRequest{BenchAngleDeg: 0, ShoulderPlaneDeg: 45, TorsoAngleDeg: 45, RawSfrBase10: 65, RawSfrLong10: 50, AxialLoadPm: 150, MuscleScorePm: 500})

	// Request 1 succeeds on worker #1.
	res1 := httptest.NewRecorder()
	handler.ServeHTTP(res1, httptest.NewRequest(http.MethodPost, "/v1/verify", bytes.NewReader(reqBody)))
	if res1.Code != http.StatusOK {
		t.Fatalf("req1 status = %d, want 200", res1.Code)
	}

	// Request 2 hits worker #1 which dies -> must fail closed with 503.
	res2 := httptest.NewRecorder()
	handler.ServeHTTP(res2, httptest.NewRequest(http.MethodPost, "/v1/verify", bytes.NewReader(reqBody)))
	if res2.Code != http.StatusServiceUnavailable {
		t.Fatalf("req2 status = %d, want 503", res2.Code)
	}

	// Request 3 must spawn a fresh replacement worker #2 and succeed with 200.
	res3 := httptest.NewRecorder()
	handler.ServeHTTP(res3, httptest.NewRequest(http.MethodPost, "/v1/verify", bytes.NewReader(reqBody)))
	if res3.Code != http.StatusOK {
		t.Fatalf("req3 status = %d, want 200", res3.Code)
	}

	if got := srv.pool.Stats().WorkerSpawns; got != 2 {
		t.Fatalf("workerSpawns = %d, want 2 after one crash replacement", got)
	}
}
