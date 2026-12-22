package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestReferenceVerifyInvariants(t *testing.T) {
	cases := []struct {
		name string
		req  VerifyRequest
		want VerifyResponse
	}{
		{
			name: "sfr clamped and monotonic",
			req:  VerifyRequest{BenchAngleDeg: 0, ShoulderPlaneDeg: 45, TorsoAngleDeg: 80, RawSfrBase10: 5, RawSfrLong10: 99, AxialLoadPm: 500, MuscleScorePm: 800, MuscleRoleCode: 0},
			want: VerifyResponse{AnglesValid: true, AntagonistConflict: false, SfrBase10: 10, SfrLong10: 10, AxialLoadPm: 500, QuantizedWeightPm: 1000, ExpectedRoleWeight: 1000, WireProtocolVersion: "v1", Engine: "go-reference-fallback"},
		},
		{
			name: "sfr upper bound and supported axial cap",
			req:  VerifyRequest{BenchAngleDeg: 30, ShoulderPlaneDeg: 50, TorsoAngleDeg: 45, RawSfrBase10: 120, RawSfrLong10: 110, AxialLoadPm: 1500, IsSupported: true, MuscleScorePm: 500, MuscleRoleCode: 1},
			want: VerifyResponse{AnglesValid: true, AntagonistConflict: false, SfrBase10: 100, SfrLong10: 100, AxialLoadPm: 150, QuantizedWeightPm: 500, ExpectedRoleWeight: 500, WireProtocolVersion: "v1", Engine: "go-reference-fallback"},
		},
		{
			name: "antagonist conflict and free axial floor",
			req:  VerifyRequest{BenchAngleDeg: -31, ShoulderPlaneDeg: 45, TorsoAngleDeg: 45, RawSfrBase10: 70, RawSfrLong10: 80, AxialLoadPm: 500, IsFreeHeavyLegs: true, IsHighDrive: true, AntagonistAPm: 700, AntagonistBPm: 800, MuscleScorePm: 419, MuscleRoleCode: 2},
			want: VerifyResponse{AnglesValid: false, AntagonistConflict: true, SfrBase10: 70, SfrLong10: 70, AxialLoadPm: 1500, QuantizedWeightPm: 0, ExpectedRoleWeight: 0, WireProtocolVersion: "v1", Engine: "go-reference-fallback"},
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if err := tc.req.Validate(); err != nil {
				t.Fatalf("unexpected validation error: %v", err)
			}
			got := ReferenceVerify(tc.req)
			if got != tc.want {
				t.Fatalf("got %+v, want %+v", got, tc.want)
			}
		})
	}
}

func TestWireV1RoundTrip(t *testing.T) {
	req := VerifyRequest{
		BenchAngleDeg: -30, ShoulderPlaneDeg: 90, TorsoAngleDeg: 0,
		RawSfrBase10: 65, RawSfrLong10: 80, AxialLoadPm: 1000,
		IsSupported: true, AntagonistAPm: 750, AntagonistBPm: 700,
		MuscleScorePm: 420, MuscleRoleCode: 1,
	}
	wire := req.EncodeWireV1()
	if wire != "V1\t0\t90\t0\t65\t80\t1000\t1\t0\t0\t750\t700\t420\t1\n" {
		t.Fatalf("unexpected wire encoding: %q", wire)
	}
	resp, err := ParseWireV1Response("V1\t1\t1\t65\t65\t150\t500\t500\n", "rattle-v1")
	if err != nil {
		t.Fatalf("unexpected parse error: %v", err)
	}
	if !resp.AnglesValid || !resp.AntagonistConflict || resp.SfrLong10 != 65 || resp.AxialLoadPm != 150 {
		t.Fatalf("unexpected parsed response: %+v", resp)
	}
}

func TestHTTPVerifyRejectsUnknownFields(t *testing.T) {
	srv, err := NewServer("")
	if err != nil {
		t.Fatalf("NewServer: %v", err)
	}
	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()

	res, err := http.Post(ts.URL+"/v1/verify", "application/json", bytes.NewBufferString(`{"benchAngleDeg":0,"extra":1}`))
	if err != nil {
		t.Fatalf("POST: %v", err)
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400, got %d", res.StatusCode)
	}

	okBody, _ := json.Marshal(VerifyRequest{RawSfrBase10: 80, RawSfrLong10: 95, MuscleScorePm: 760})
	res2, err := http.Post(ts.URL+"/v1/verify", "application/json", bytes.NewReader(okBody))
	if err != nil {
		t.Fatalf("POST valid: %v", err)
	}
	defer res2.Body.Close()
	if res2.StatusCode != http.StatusOK {
		t.Fatalf("expected 200, got %d", res2.StatusCode)
	}
	if got := res2.Header.Get("X-Verifier-Engine"); got != "go-reference-fallback" {
		t.Fatalf("unexpected engine header: %q", got)
	}
}
