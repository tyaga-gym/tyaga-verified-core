package main

import (
	"fmt"
	"strings"
)

type VerifyRequest struct {
	BenchAngleDeg       int  `json:"benchAngleDeg"`
	ShoulderPlaneDeg    int  `json:"shoulderPlaneDeg"`
	TorsoAngleDeg       int  `json:"torsoAngleDeg"`
	RawSfrBase10        int  `json:"rawSfrBase10"`
	RawSfrLong10        int  `json:"rawSfrLong10"`
	AxialLoadPm         int  `json:"axialLoadPm"`
	IsSupported         bool `json:"isSupported"`
	IsFreeHeavyLegs     bool `json:"isFreeHeavyLegs"`
	IsHighDrive         bool `json:"isHighDrive"`
	AntagonistAPm       int  `json:"antagonistAPm"`
	AntagonistBPm       int  `json:"antagonistBPm"`
	MuscleScorePm       int  `json:"muscleScorePm"`
	MuscleRoleCode      int  `json:"muscleRoleCode"` // 0=primary, 1=assistant, 2=stabilizer
}

type VerifyResponse struct {
	AnglesValid         bool   `json:"anglesValid"`
	AntagonistConflict  bool   `json:"antagonistConflict"`
	SfrBase10           int    `json:"sfrBase10"`
	SfrLong10           int    `json:"sfrLong10"`
	AxialLoadPm         int    `json:"axialLoadPm"`
	QuantizedWeightPm   int    `json:"quantizedWeightPm"`
	ExpectedRoleWeight  int    `json:"expectedRoleWeight"`
	WireProtocolVersion string `json:"wireProtocolVersion"`
	Engine              string `json:"engine"`
}

func boolBit(b bool) int {
	if b {
		return 1
	}
	return 0
}

func (r VerifyRequest) Validate() error {
	if r.BenchAngleDeg < -180 || r.BenchAngleDeg > 180 {
		return fmt.Errorf("benchAngleDeg out of range: %d", r.BenchAngleDeg)
	}
	if r.ShoulderPlaneDeg < 0 || r.ShoulderPlaneDeg > 180 {
		return fmt.Errorf("shoulderPlaneDeg out of range: %d", r.ShoulderPlaneDeg)
	}
	if r.TorsoAngleDeg < 0 || r.TorsoAngleDeg > 180 {
		return fmt.Errorf("torsoAngleDeg out of range: %d", r.TorsoAngleDeg)
	}
	if r.RawSfrBase10 < 0 || r.RawSfrBase10 > 255 || r.RawSfrLong10 < 0 || r.RawSfrLong10 > 255 {
		return fmt.Errorf("sfr values must fit u8 (0..255)")
	}
	if r.AxialLoadPm < 0 || r.AxialLoadPm > 2000 {
		return fmt.Errorf("axialLoadPm out of range: %d", r.AxialLoadPm)
	}
	if r.AntagonistAPm < 0 || r.AntagonistAPm > 1000 || r.AntagonistBPm < 0 || r.AntagonistBPm > 1000 {
		return fmt.Errorf("antagonist weights must be in 0..1000")
	}
	if r.MuscleScorePm < 0 || r.MuscleScorePm > 1000 {
		return fmt.Errorf("muscleScorePm must be in 0..1000")
	}
	if r.MuscleRoleCode < 0 || r.MuscleRoleCode > 2 {
		return fmt.Errorf("muscleRoleCode must be 0, 1, or 2")
	}
	return nil
}

// EncodeWireV1 encodes a request into the fixed-field ASCII protocol consumed by the Rattle CLI worker.
func (r VerifyRequest) EncodeWireV1() string {
	benchOffset := r.BenchAngleDeg + 30
	if benchOffset < 0 {
		benchOffset = 255
	}
	return fmt.Sprintf(
		"V1\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\n",
		benchOffset,
		r.ShoulderPlaneDeg,
		r.TorsoAngleDeg,
		r.RawSfrBase10,
		r.RawSfrLong10,
		r.AxialLoadPm,
		boolBit(r.IsSupported),
		boolBit(r.IsFreeHeavyLegs),
		boolBit(r.IsHighDrive),
		r.AntagonistAPm,
		r.AntagonistBPm,
		r.MuscleScorePm,
		r.MuscleRoleCode,
	)
}

func ParseWireV1Response(line, engine string) (VerifyResponse, error) {
	fields := strings.Split(strings.TrimSpace(line), "\t")
	if len(fields) != 8 || fields[0] != "V1" {
		return VerifyResponse{}, fmt.Errorf("invalid wire v1 response: %q", line)
	}
	var vals [7]int
	for i := 0; i < 7; i++ {
		if _, err := fmt.Sscanf(fields[i+1], "%d", &vals[i]); err != nil {
			return VerifyResponse{}, fmt.Errorf("invalid field %d: %w", i+1, err)
		}
	}
	return VerifyResponse{
		AnglesValid:         vals[0] == 1,
		AntagonistConflict:  vals[1] == 1,
		SfrBase10:           vals[2],
		SfrLong10:           vals[3],
		AxialLoadPm:         vals[4],
		QuantizedWeightPm:   vals[5],
		ExpectedRoleWeight:  vals[6],
		WireProtocolVersion: "v1",
		Engine:              engine,
	}, nil
}

// ReferenceVerify mirrors crates/verifier/src/lib.rt verbatim as a safe fallback
// when the Rattle Linux binary is not mounted (e.g., local macOS dev without Docker).
func ReferenceVerify(r VerifyRequest) VerifyResponse {
	benchOffset := r.BenchAngleDeg + 30
	anglesValid := benchOffset >= 0 && benchOffset <= 120 && r.ShoulderPlaneDeg <= 90 && r.TorsoAngleDeg <= 90
	antagonistConflict := r.AntagonistAPm >= 700 && r.AntagonistBPm >= 700

	sfrBase := r.RawSfrBase10
	if sfrBase < 10 {
		sfrBase = 10
	} else if sfrBase > 100 {
		sfrBase = 100
	}
	sfrLong := r.RawSfrLong10
	if sfrLong < 10 {
		sfrLong = 10
	} else if sfrLong > sfrBase {
		sfrLong = sfrBase
	}

	axial := r.AxialLoadPm
	if r.IsFreeHeavyLegs && axial < 1000 {
		if r.IsHighDrive {
			axial = 1500
		} else {
			axial = 1000
		}
	}
	if r.IsSupported && axial > 500 {
		axial = 150
	}

	quantized := 0
	if r.MuscleScorePm >= 750 {
		quantized = 1000
	} else if r.MuscleScorePm >= 420 {
		quantized = 500
	}

	roleWeight := 0
	if r.MuscleRoleCode == 0 {
		roleWeight = 1000
	} else if r.MuscleRoleCode == 1 {
		roleWeight = 500
	}

	return VerifyResponse{
		AnglesValid:         anglesValid,
		AntagonistConflict:  antagonistConflict,
		SfrBase10:           sfrBase,
		SfrLong10:           sfrLong,
		AxialLoadPm:         axial,
		QuantizedWeightPm:   quantized,
		ExpectedRoleWeight:  roleWeight,
		WireProtocolVersion: "v1",
		Engine:              "go-reference-fallback",
	}
}
