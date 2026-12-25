package main

import (
	"fmt"
	"strconv"
	"strings"
)

const (
	actionCountV2  = 20
	maxMusclesV2   = 64
	maxMuscleIDLen = 64
)

var knownAnatomicalMusclesV4 = map[string]struct{}{
	"adductor-magnus":       {},
	"biceps-brachii":        {},
	"biceps-femoris-long":   {},
	"biceps-femoris-short":  {},
	"brachialis":            {},
	"brachioradialis":       {},
	"deltoid-anterior":      {},
	"deltoid-middle":        {},
	"deltoid-posterior":     {},
	"erector-spinae":        {},
	"gastrocnemius":         {},
	"gluteus-maximus":       {},
	"gluteus-medius":        {},
	"infraspinatus":         {},
	"latissimus-dorsi":      {},
	"obliques":              {},
	"pectoralis-abdominal":  {},
	"pectoralis-clavicular": {},
	"pectoralis-sternal":    {},
	"quadriceps-vasti":      {},
	"rectus-abdominis":      {},
	"rectus-femoris":        {},
	"rhomboids":             {},
	"semimembranosus":       {},
	"semitendinosus":        {},
	"serratus-anterior":     {},
	"soleus":                {},
	"supraspinatus":         {},
	"teres-major":           {},
	"teres-minor":           {},
	"tibialis-anterior":     {},
	"trapezius-lower":       {},
	"trapezius-middle":      {},
	"trapezius-upper":       {},
	"triceps-brachii":       {},
}

var knownViolationHardReject = map[string]bool{
	"INV-01_UNKNOWN_MUSCLE_ID":           false,
	"INV-02_ANTAGONIST_CONFLICT":         true,
	"INV-03_EMPTY_KINEMATICS":            true,
	"INV-04_BIARTICULAR_RF_INHIBITION":   false,
	"INV-05_GASTROC_ACTIVE_INSUFFICIENCY": false,
	"INV-06_SEATED_HAM_STRETCH":          false,
	"INV-07_TRICEPS_OVERHEAD_LONG_HEAD":  false,
	"INV-08_SPINAL_STABILIZATION_REQUIRED": false,
	"INV-09_FREE_AXIAL_FLOOR":            false,
	"INV-10_SUPPORTED_AXIAL_CAP":         false,
	"INV-11_IMPOSSIBLE_ANGLES":           true,
	"INV-12_WEIGHT_QUANTIZATION":         false,
	"INV-13_ROLE_WEIGHT_MISMATCH":        false,
	"INV-14_SFR_BOUNDS":                  false,
	"INV-15_NO_PRIMARY_MUSCLE":           true,
}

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

type VerifyV2MuscleInput struct {
	ID       string `json:"id"`
	RoleCode int    `json:"roleCode"` // 0=primary, 1=assistant, 2=stabilizer
	WeightPm int    `json:"weightPm"` // 0..2000
	ScorePm  int    `json:"scorePm"`  // 0..1000
}

type VerifyV2Request struct {
	BenchAngleDeg           int                   `json:"benchAngleDeg"`
	ShoulderPlaneDeg        int                   `json:"shoulderPlaneDeg"`
	TorsoAngleDeg           int                   `json:"torsoAngleDeg"`
	ShoulderFlexionDeg      int                   `json:"shoulderFlexionDeg"`
	HipFlexionDeg           int                   `json:"hipFlexionDeg"`
	KneeFlexionDeg          int                   `json:"kneeFlexionDeg"`
	SupportTypeCode         int                   `json:"supportTypeCode"` // 0..4
	ImplementCode           int                   `json:"implementCode"`   // 0..7
	RomCode                 int                   `json:"romCode"`         // 0..2
	AxialLoadPm             int                   `json:"axialLoadPm"`     // 0..2000
	StretchScore            int                   `json:"stretchScore"`    // 1..3
	RawSfrBase10            int                   `json:"rawSfrBase10"`    // 0..255
	RawSfrLong10            int                   `json:"rawSfrLong10"`    // 0..255
	HasRectusFemorisRegion  bool                  `json:"hasRectusFemorisRegion"`
	HasGastrocRegion        bool                  `json:"hasGastrocRegion"`
	HasSoleusRegion         bool                  `json:"hasSoleusRegion"`
	TricepsLongHeadRegionPm int                   `json:"tricepsLongHeadRegionPm"` // 0, 500, 1000
	ActionsPm               []int                 `json:"actionsPm"`               // len 20, each 0..1000
	Muscles                 []VerifyV2MuscleInput `json:"muscles"`                 // len 0..64
}

type VerifyV2CorrectedMuscle struct {
	ID       string `json:"id"`
	RoleCode int    `json:"roleCode"`
	WeightPm int    `json:"weightPm"`
}

type VerifyV2Response struct {
	Passed                  bool                      `json:"passed"`
	Status                  string                    `json:"status"`
	AxialLoadPm             int                       `json:"axialLoadPm"`
	StretchScore            int                       `json:"stretchScore"`
	SfrBase10               int                       `json:"sfrBase10"`
	SfrLong10               int                       `json:"sfrLong10"`
	HasRectusFemorisRegion  bool                      `json:"hasRectusFemorisRegion"`
	HasGastrocRegion        bool                      `json:"hasGastrocRegion"`
	HasSoleusRegion         bool                      `json:"hasSoleusRegion"`
	TricepsLongHeadRegionPm int                       `json:"tricepsLongHeadRegionPm"`
	PrimaryCount            int                       `json:"primaryCount"`
	ViolationCodes          []string                  `json:"violationCodes"`
	CorrectedMuscles        []VerifyV2CorrectedMuscle `json:"correctedMuscles"`
	WireProtocolVersion     string                    `json:"wireProtocolVersion"`
	Engine                  string                    `json:"engine"`
}

func boolBit(b bool) int {
	if b {
		return 1
	}
	return 0
}

func isValidMuscleID(id string) bool {
	if len(id) == 0 || len(id) > maxMuscleIDLen {
		return false
	}
	for i := 0; i < len(id); i++ {
		c := id[i]
		isLower := c >= 'a' && c <= 'z'
		isDigit := c >= '0' && c <= '9'
		if !isLower && !isDigit && c != '_' && c != '-' {
			return false
		}
	}
	return true
}

func expectedRoleWeightForCode(roleCode int) int {
	switch roleCode {
	case 0:
		return 1000
	case 1:
		return 500
	default:
		return 0
	}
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

func (r VerifyV2Request) Validate() error {
	for _, pair := range []struct {
		name string
		val  int
	}{
		{"benchAngleDeg", r.BenchAngleDeg},
		{"shoulderPlaneDeg", r.ShoulderPlaneDeg},
		{"torsoAngleDeg", r.TorsoAngleDeg},
		{"shoulderFlexionDeg", r.ShoulderFlexionDeg},
		{"hipFlexionDeg", r.HipFlexionDeg},
		{"kneeFlexionDeg", r.KneeFlexionDeg},
	} {
		if pair.val < -360 || pair.val > 360 {
			return fmt.Errorf("%s out of range [-360..360]: %d", pair.name, pair.val)
		}
	}
	if r.SupportTypeCode < 0 || r.SupportTypeCode > 4 {
		return fmt.Errorf("supportTypeCode out of range [0..4]: %d", r.SupportTypeCode)
	}
	if r.ImplementCode < 0 || r.ImplementCode > 7 {
		return fmt.Errorf("implementCode out of range [0..7]: %d", r.ImplementCode)
	}
	if r.RomCode < 0 || r.RomCode > 2 {
		return fmt.Errorf("romCode out of range [0..2]: %d", r.RomCode)
	}
	if r.AxialLoadPm < 0 || r.AxialLoadPm > 2000 {
		return fmt.Errorf("axialLoadPm out of range [0..2000]: %d", r.AxialLoadPm)
	}
	if r.StretchScore < 1 || r.StretchScore > 3 {
		return fmt.Errorf("stretchScore out of range [1..3]: %d", r.StretchScore)
	}
	if r.RawSfrBase10 < 0 || r.RawSfrBase10 > 255 || r.RawSfrLong10 < 0 || r.RawSfrLong10 > 255 {
		return fmt.Errorf("sfr values must fit u8 (0..255)")
	}
	if !isQuantizedWeight(r.TricepsLongHeadRegionPm) {
		return fmt.Errorf("tricepsLongHeadRegionPm must be 0, 500, or 1000: %d", r.TricepsLongHeadRegionPm)
	}
	if len(r.ActionsPm) != actionCountV2 {
		return fmt.Errorf("actionsPm must have exactly %d entries, got %d", actionCountV2, len(r.ActionsPm))
	}
	for i, w := range r.ActionsPm {
		if w < 0 || w > 1000 {
			return fmt.Errorf("actionsPm[%d] out of range [0..1000]: %d", i, w)
		}
	}
	if len(r.Muscles) > maxMusclesV2 {
		return fmt.Errorf("muscles exceeds max %d entries: %d", maxMusclesV2, len(r.Muscles))
	}
	seen := make(map[string]struct{}, len(r.Muscles))
	for i, m := range r.Muscles {
		if !isValidMuscleID(m.ID) {
			return fmt.Errorf("muscles[%d].id is invalid: %q", i, m.ID)
		}
		if _, dup := seen[m.ID]; dup {
			return fmt.Errorf("muscles[%d].id is duplicated: %q", i, m.ID)
		}
		seen[m.ID] = struct{}{}
		if m.RoleCode < 0 || m.RoleCode > 2 {
			return fmt.Errorf("muscles[%d].roleCode must be 0, 1, or 2: %d", i, m.RoleCode)
		}
		if m.WeightPm < 0 || m.WeightPm > 2000 {
			return fmt.Errorf("muscles[%d].weightPm out of range [0..2000]: %d", i, m.WeightPm)
		}
		if m.ScorePm < 0 || m.ScorePm > 1000 {
			return fmt.Errorf("muscles[%d].scorePm out of range [0..1000]: %d", i, m.ScorePm)
		}
	}
	return nil
}

// EncodeWireV1 encodes a request into the fixed-field ASCII protocol consumed by the Rust verifier worker.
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

// EncodeWireV2 encodes a full 15-invariant request into the wire-v2 ASCII protocol.
func (r VerifyV2Request) EncodeWireV2() string {
	var b strings.Builder
	b.Grow(256 + len(r.Muscles)*32)
	fmt.Fprintf(
		&b,
		"V2\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d",
		r.BenchAngleDeg,
		r.ShoulderPlaneDeg,
		r.TorsoAngleDeg,
		r.ShoulderFlexionDeg,
		r.HipFlexionDeg,
		r.KneeFlexionDeg,
		r.SupportTypeCode,
		r.ImplementCode,
		r.RomCode,
		r.AxialLoadPm,
		r.StretchScore,
		r.RawSfrBase10,
		r.RawSfrLong10,
		boolBit(r.HasRectusFemorisRegion),
		boolBit(r.HasGastrocRegion),
		boolBit(r.HasSoleusRegion),
		r.TricepsLongHeadRegionPm,
	)
	for _, w := range r.ActionsPm {
		b.WriteByte('\t')
		b.WriteString(strconv.Itoa(w))
	}
	b.WriteByte('\t')
	if len(r.Muscles) == 0 {
		b.WriteByte('-')
	} else {
		for i, m := range r.Muscles {
			if i > 0 {
				b.WriteByte(',')
			}
			fmt.Fprintf(&b, "%s:%d:%d:%d", m.ID, m.RoleCode, m.WeightPm, m.ScorePm)
		}
	}
	b.WriteByte('\n')
	return b.String()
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

// ParseWireV2Response strictly validates one LF-terminated V2 response record.
func ParseWireV2Response(line, engine string) (VerifyV2Response, error) {
	if len(line) == 0 || line[len(line)-1] != '\n' {
		return VerifyV2Response{}, fmt.Errorf("wire v2 response must end with one LF: %q", line)
	}
	record := line[:len(line)-1]
	if strings.ContainsAny(record, "\r\n") {
		return VerifyV2Response{}, fmt.Errorf("wire v2 response contains multiple records or CR: %q", line)
	}
	fields := strings.Split(record, "\t")
	if len(fields) != 14 || fields[0] != "V2" {
		return VerifyV2Response{}, fmt.Errorf("invalid wire v2 response: %q", line)
	}

	passed, err := parseBit(fields[1], 1)
	if err != nil {
		return VerifyV2Response{}, err
	}
	statusCode, err := parseStrictUint(fields[2], 2, 0, 2)
	if err != nil {
		return VerifyV2Response{}, err
	}
	var status string
	switch statusCode {
	case 0:
		status = "valid"
	case 1:
		status = "auto_corrected"
	default:
		status = "hard_reject_retry"
	}
	if passed != (statusCode != 2) {
		return VerifyV2Response{}, fmt.Errorf("inconsistent passed=%v and status=%s", passed, status)
	}

	axialLoadPm, err := parseStrictUint(fields[3], 3, 0, 2000)
	if err != nil {
		return VerifyV2Response{}, err
	}
	stretchScore, err := parseStrictUint(fields[4], 4, 1, 3)
	if err != nil {
		return VerifyV2Response{}, err
	}
	sfrBase10, err := parseStrictUint(fields[5], 5, 10, 100)
	if err != nil {
		return VerifyV2Response{}, err
	}
	sfrLong10, err := parseStrictUint(fields[6], 6, 10, sfrBase10)
	if err != nil {
		return VerifyV2Response{}, err
	}
	hasRF, err := parseBit(fields[7], 7)
	if err != nil {
		return VerifyV2Response{}, err
	}
	hasGastroc, err := parseBit(fields[8], 8)
	if err != nil {
		return VerifyV2Response{}, err
	}
	hasSoleus, err := parseBit(fields[9], 9)
	if err != nil {
		return VerifyV2Response{}, err
	}
	tricepsLongHeadPm, err := parseStrictUint(fields[10], 10, 0, 1000)
	if err != nil {
		return VerifyV2Response{}, err
	}
	if !isQuantizedWeight(tricepsLongHeadPm) {
		return VerifyV2Response{}, fmt.Errorf("field 10 must be 0, 500, or 1000: %q", fields[10])
	}
	primaryCount, err := parseStrictUint(fields[11], 11, 0, len(knownAnatomicalMusclesV4))
	if err != nil {
		return VerifyV2Response{}, err
	}

	violationCodes := []string{}
	hasHardViolation := false
	hasNoPrimaryViolation := false
	if fields[12] != "-" {
		if fields[12] == "" {
			return VerifyV2Response{}, fmt.Errorf("field 12 violation codes cannot be empty")
		}
		seenViol := make(map[string]struct{})
		for _, code := range strings.Split(fields[12], ",") {
			hard, ok := knownViolationHardReject[code]
			if !ok {
				return VerifyV2Response{}, fmt.Errorf("unknown violation code in wire v2 response: %q", code)
			}
			if _, dup := seenViol[code]; dup {
				return VerifyV2Response{}, fmt.Errorf("duplicate violation code in wire v2 response: %q", code)
			}
			seenViol[code] = struct{}{}
			if hard {
				hasHardViolation = true
			}
			if code == "INV-15_NO_PRIMARY_MUSCLE" {
				hasNoPrimaryViolation = true
			}
			violationCodes = append(violationCodes, code)
		}
	}
	switch statusCode {
	case 0:
		if len(violationCodes) != 0 {
			return VerifyV2Response{}, fmt.Errorf("status=valid cannot have violations: %v", violationCodes)
		}
	case 1:
		if len(violationCodes) == 0 || hasHardViolation {
			return VerifyV2Response{}, fmt.Errorf("status=auto_corrected inconsistent with violations: %v", violationCodes)
		}
	case 2:
		if !hasHardViolation {
			return VerifyV2Response{}, fmt.Errorf("status=hard_reject_retry missing hard violation: %v", violationCodes)
		}
	}

	correctedMuscles := []VerifyV2CorrectedMuscle{}
	countedPrimary := 0
	if fields[13] != "-" {
		if fields[13] == "" {
			return VerifyV2Response{}, fmt.Errorf("field 13 corrected muscles cannot be empty")
		}
		prevID := ""
		for i, entry := range strings.Split(fields[13], ",") {
			parts := strings.Split(entry, ":")
			if len(parts) != 3 {
				return VerifyV2Response{}, fmt.Errorf("invalid corrected muscle entry %d: %q", i, entry)
			}
			id := parts[0]
			if _, ok := knownAnatomicalMusclesV4[id]; !ok {
				return VerifyV2Response{}, fmt.Errorf("unknown corrected muscle id: %q", id)
			}
			if prevID != "" && id <= prevID {
				return VerifyV2Response{}, fmt.Errorf("corrected muscles must be strictly sorted ascending: %q after %q", id, prevID)
			}
			prevID = id
			roleCode, err := parseStrictUint(parts[1], 13, 0, 2)
			if err != nil {
				return VerifyV2Response{}, err
			}
			weightPm, err := parseStrictUint(parts[2], 13, 0, 1000)
			if err != nil {
				return VerifyV2Response{}, err
			}
			if weightPm != expectedRoleWeightForCode(roleCode) {
				return VerifyV2Response{}, fmt.Errorf("corrected muscle %q weight %d mismatches role %d", id, weightPm, roleCode)
			}
			if roleCode == 0 {
				countedPrimary++
			}
			correctedMuscles = append(correctedMuscles, VerifyV2CorrectedMuscle{
				ID:       id,
				RoleCode: roleCode,
				WeightPm: weightPm,
			})
		}
	}

	if countedPrimary != primaryCount {
		return VerifyV2Response{}, fmt.Errorf("primaryCount %d mismatches counted primary muscles %d", primaryCount, countedPrimary)
	}
	if primaryCount == 0 && !hasNoPrimaryViolation {
		return VerifyV2Response{}, fmt.Errorf("primaryCount=0 must report INV-15_NO_PRIMARY_MUSCLE")
	}

	return VerifyV2Response{
		Passed:                  passed,
		Status:                  status,
		AxialLoadPm:             axialLoadPm,
		StretchScore:            stretchScore,
		SfrBase10:               sfrBase10,
		SfrLong10:               sfrLong10,
		HasRectusFemorisRegion:  hasRF,
		HasGastrocRegion:        hasGastroc,
		HasSoleusRegion:         hasSoleus,
		TricepsLongHeadRegionPm: tricepsLongHeadPm,
		PrimaryCount:            primaryCount,
		ViolationCodes:          violationCodes,
		CorrectedMuscles:        correctedMuscles,
		WireProtocolVersion:     "v2",
		Engine:                  engine,
	}, nil
}
