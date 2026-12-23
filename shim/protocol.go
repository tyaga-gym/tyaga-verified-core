package main

import (
	"fmt"
	"strconv"
	"strings"
)

type VerifyRequest struct {
	BenchAngleDeg    int  `json:"benchAngleDeg"`
	ShoulderPlaneDeg int  `json:"shoulderPlaneDeg"`
	TorsoAngleDeg    int  `json:"torsoAngleDeg"`
	RawSfrBase10     int  `json:"rawSfrBase10"`
	RawSfrLong10     int  `json:"rawSfrLong10"`
	AxialLoadPm      int  `json:"axialLoadPm"`
	IsSupported      bool `json:"isSupported"`
	IsFreeHeavyLegs  bool `json:"isFreeHeavyLegs"`
	IsHighDrive      bool `json:"isHighDrive"`
	AntagonistAPm    int  `json:"antagonistAPm"`
	AntagonistBPm    int  `json:"antagonistBPm"`
	MuscleScorePm    int  `json:"muscleScorePm"`
	MuscleRoleCode   int  `json:"muscleRoleCode"` // 0=primary, 1=assistant, 2=stabilizer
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

// EncodeWireV1 encodes a request into the fixed-field ASCII protocol consumed by the Rust verifier CLI worker.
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

func parseStrictUint(raw string, index, min, max int) (int, error) {
	if raw == "" {
		return 0, fmt.Errorf("field %d is empty", index)
	}
	for i := 0; i < len(raw); i++ {
		if raw[i] < '0' || raw[i] > '9' {
			return 0, fmt.Errorf("field %d must contain only ASCII digits: %q", index, raw)
		}
	}
	v, err := strconv.Atoi(raw)
	if err != nil {
		return 0, fmt.Errorf("field %d overflow: %w", index, err)
	}
	if v < min || v > max {
		return 0, fmt.Errorf("field %d out of range [%d..%d]: %d", index, min, max, v)
	}
	return v, nil
}

func parseBit(raw string, index int) (bool, error) {
	switch raw {
	case "0":
		return false, nil
	case "1":
		return true, nil
	default:
		return false, fmt.Errorf("field %d must be 0 or 1: %q", index, raw)
	}
}

func isQuantizedWeight(v int) bool {
	return v == 0 || v == 500 || v == 1000
}

// ParseWireV1Response strictly validates one LF-terminated V1 response record.
func ParseWireV1Response(line, engine string) (VerifyResponse, error) {
	if len(line) == 0 || line[len(line)-1] != '\n' {
		return VerifyResponse{}, fmt.Errorf("wire v1 response must end with one LF: %q", line)
	}
	record := line[:len(line)-1]
	if strings.ContainsAny(record, "\r\n") {
		return VerifyResponse{}, fmt.Errorf("wire v1 response contains multiple records or CR: %q", line)
	}
	fields := strings.Split(record, "\t")
	if len(fields) != 8 || fields[0] != "V1" {
		return VerifyResponse{}, fmt.Errorf("invalid wire v1 response: %q", line)
	}

	anglesValid, err := parseBit(fields[1], 1)
	if err != nil {
		return VerifyResponse{}, err
	}
	antagonistConflict, err := parseBit(fields[2], 2)
	if err != nil {
		return VerifyResponse{}, err
	}
	sfrBase10, err := parseStrictUint(fields[3], 3, 10, 100)
	if err != nil {
		return VerifyResponse{}, err
	}
	sfrLong10, err := parseStrictUint(fields[4], 4, 10, sfrBase10)
	if err != nil {
		return VerifyResponse{}, err
	}
	axialLoadPm, err := parseStrictUint(fields[5], 5, 0, 2000)
	if err != nil {
		return VerifyResponse{}, err
	}
	quantizedWeightPm, err := parseStrictUint(fields[6], 6, 0, 1000)
	if err != nil {
		return VerifyResponse{}, err
	}
	if !isQuantizedWeight(quantizedWeightPm) {
		return VerifyResponse{}, fmt.Errorf("field 6 must be 0, 500, or 1000: %q", fields[6])
	}
	expectedRoleWeight, err := parseStrictUint(fields[7], 7, 0, 1000)
	if err != nil {
		return VerifyResponse{}, err
	}
	if !isQuantizedWeight(expectedRoleWeight) {
		return VerifyResponse{}, fmt.Errorf("field 7 must be 0, 500, or 1000: %q", fields[7])
	}

	return VerifyResponse{
		AnglesValid:         anglesValid,
		AntagonistConflict:  antagonistConflict,
		SfrBase10:           sfrBase10,
		SfrLong10:           sfrLong10,
		AxialLoadPm:         axialLoadPm,
		QuantizedWeightPm:   quantizedWeightPm,
		ExpectedRoleWeight:  expectedRoleWeight,
		WireProtocolVersion: "v1",
		Engine:              engine,
	}, nil
}
