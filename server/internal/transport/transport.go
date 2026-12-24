// Package transport serves the transport routes, live tracking and boarding
// scans family (FAM-10: L-01, L-02, L-03).
package transport

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"regexp"
	"strings"
	"time"
)

const (
	ActionRead  = "transport.read"
	ActionWrite = "transport.write"
	ActionTrack = "transport.track"
	ActionScan  = "transport.scan"

	DirectionPickup = "pickup"
	DirectionDrop   = "dropoff"

	ScanBoard = "board"
	ScanDrop  = "drop"

	StatusOpen = "open"

	maxMoneyPaisa = 100_000_000_000_000
)

var (
	ErrScope      = errors.New("transport: tenant and branch are required")
	ErrStore      = errors.New("transport: store is not configured")
	ErrInvalid    = errors.New("transport: invalid request")
	ErrNotFound   = errors.New("transport: not found")
	ErrConflict   = errors.New("transport: state changed on another device")
	ErrOpConflict = errors.New("transport: operation id was used for another payload")
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "transport rule refused the request"
	}
	return e.Message
}

func rule(code, message string) error { return &RuleError{Code: code, Message: message} }

var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func validateScope(tenant, branch string) error {
	if !isUUID(tenant) || !isUUID(branch) {
		return fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	return nil
}

func newID() string {
	bytes := make([]byte, 16)
	_, _ = rand.Read(bytes)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	h := hex.EncodeToString(bytes)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func validMoney(v int) bool { return v >= 0 && v <= maxMoneyPaisa }

func validClock(v string) bool {
	if v == "" {
		return true
	}
	if len(v) != 5 || v[2] != ':' {
		return false
	}
	_, err := time.Parse("15:04", v)
	return err == nil
}

func nextPeriod(at time.Time) string {
	next := time.Date(at.UTC().Year(), at.UTC().Month()+1, 1, 0, 0, 0, 0, time.UTC)
	return next.Format("2006-01")
}

func roundMeters(v float64) int64 {
	if v < 0 {
		return 0
	}
	return int64(math.Round(v))
}

func distanceMeters(lat1, lng1, lat2, lng2 int64) float64 {
	const earthRadius = 6_371_000.0
	toRad := func(v int64) float64 { return float64(v) / 1_000_000.0 * math.Pi / 180.0 }
	p1, p2 := toRad(lat1), toRad(lat2)
	dp := p2 - p1
	dl := toRad(lng2) - toRad(lng1)
	a := math.Sin(dp/2)*math.Sin(dp/2) + math.Cos(p1)*math.Cos(p2)*math.Sin(dl/2)*math.Sin(dl/2)
	return 2 * earthRadius * math.Asin(math.Min(1, math.Sqrt(a)))
}

type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	ResultID string `json:"resultId"`
}

type AuditEvent struct {
	ID     string    `json:"id"`
	Actor  string    `json:"actor"`
	Action string    `json:"action"`
	Detail string    `json:"detail"`
	At     time.Time `json:"at"`
}

type StopStudent struct {
	StudentID      string `json:"studentId"`
	GuardianID     string `json:"guardianId"`
	HomePinConsent bool   `json:"homePinConsent"`
	HomeLatMicros  int64  `json:"homeLatMicros,omitempty"`
	HomeLngMicros  int64  `json:"homeLngMicros,omitempty"`
}

type Stop struct {
	ID       string        `json:"id"`
	RouteID  string        `json:"routeId"`
	Name     string        `json:"name"`
	Sequence int           `json:"sequence"`
	FeePaisa int           `json:"feePaisa"`
	Students []StopStudent `json:"students"`
}

type Route struct {
	ID                    string   `json:"id"`
	Name                  string   `json:"name"`
	Capacity              int      `json:"capacity"`
	CostPaisa             int      `json:"costPaisa"`
	VehicleID             string   `json:"vehicleId,omitempty"`
	DriverID              string   `json:"driverId,omitempty"`
	GeofenceLatMicros     int64    `json:"geofenceLatMicros,omitempty"`
	GeofenceLngMicros     int64    `json:"geofenceLngMicros,omitempty"`
	GeofenceRadiusMeters  int      `json:"geofenceRadiusMeters"`
	WindowStart           string   `json:"windowStart,omitempty"`
	WindowEnd             string   `json:"windowEnd,omitempty"`
	FeePerStopPaisa       int      `json:"feePerStopPaisa"`
	Stops                 []Stop   `json:"stops"`
	SuggestedOrder        []string `json:"suggestedOrder"`
	EstimatedSavingMeters int64    `json:"estimatedSavingMeters"`
}

type Vehicle struct {
	ID           string `json:"id"`
	Registration string `json:"registration"`
	Capacity     int    `json:"capacity"`
	Contracted   bool   `json:"contracted"`
	CostPaisa    int    `json:"costPaisa"`
}

type Driver struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

type Trip struct {
	ID         string   `json:"id"`
	RouteID    string   `json:"routeId"`
	Direction  string   `json:"direction"`
	StudentIDs []string `json:"studentIds"`
	Status     string   `json:"status"`
	CreatedAt  string   `json:"createdAt"`
}

type BoardingScan struct {
	ID         string `json:"id"`
	TripID     string `json:"tripId"`
	StudentID  string `json:"studentId"`
	GuardianID string `json:"guardianId"`
	Kind       string `json:"kind"`
	ScannedAt  string `json:"scannedAt"`
	RecordedAt string `json:"recordedAt"`
	Actor      string `json:"actor"`
}

type Notification struct {
	ID          string `json:"id"`
	Kind        string `json:"kind"`
	RecipientID string `json:"recipientId"`
	StudentID   string `json:"studentId"`
	TripID      string `json:"tripId,omitempty"`
	RouteID     string `json:"routeId,omitempty"`
	StopID      string `json:"stopId,omitempty"`
	Message     string `json:"message"`
	CreatedAt   string `json:"createdAt"`
}

type Alert struct {
	ID        string `json:"id"`
	Kind      string `json:"kind"`
	TripID    string `json:"tripId"`
	RouteID   string `json:"routeId"`
	StudentID string `json:"studentId,omitempty"`
	Message   string `json:"message"`
	CreatedAt string `json:"createdAt"`
}

type FeeChange struct {
	ID              string `json:"id"`
	RouteID         string `json:"routeId"`
	StopID          string `json:"stopId"`
	StudentID       string `json:"studentId"`
	AmountPaisa     int    `json:"amountPaisa"`
	EffectivePeriod string `json:"effectivePeriod"`
	CreatedAt       string `json:"createdAt"`
}

type TrackingState struct {
	LatitudeMicros  int64  `json:"latitudeMicros"`
	LongitudeMicros int64  `json:"longitudeMicros"`
	BatteryPercent  int    `json:"batteryPercent"`
	SamplingSeconds int    `json:"samplingSeconds"`
	UpdatedAt       string `json:"updatedAt"`
	OutsideGeofence bool   `json:"outsideGeofence"`
}

type State struct {
	Version       int64                      `json:"-"`
	Timezone      string                     `json:"-"`
	Routes        []Route                    `json:"routes"`
	Vehicles      []Vehicle                  `json:"vehicles"`
	Drivers       []Driver                   `json:"drivers"`
	Trips         []Trip                     `json:"trips"`
	Scans         []BoardingScan             `json:"scans"`
	Notifications []Notification             `json:"notifications"`
	Alerts        []Alert                    `json:"alerts"`
	FeeChanges    []FeeChange                `json:"feeChanges"`
	Audit         []AuditEvent               `json:"audit"`
	Tracking      map[string]TrackingState   `json:"tracking"`
	Operations    map[string]OperationRecord `json:"operations"`
}

func ensureState(state *State) {
	if state.Routes == nil {
		state.Routes = []Route{}
	}
	if state.Vehicles == nil {
		state.Vehicles = []Vehicle{}
	}
	if state.Drivers == nil {
		state.Drivers = []Driver{}
	}
	if state.Trips == nil {
		state.Trips = []Trip{}
	}
	if state.Scans == nil {
		state.Scans = []BoardingScan{}
	}
	if state.Notifications == nil {
		state.Notifications = []Notification{}
	}
	if state.Alerts == nil {
		state.Alerts = []Alert{}
	}
	if state.FeeChanges == nil {
		state.FeeChanges = []FeeChange{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Tracking == nil {
		state.Tracking = map[string]TrackingState{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
}

type Overview struct {
	Routes        []Route        `json:"routes"`
	Vehicles      []Vehicle      `json:"vehicles"`
	Drivers       []Driver       `json:"drivers"`
	Trips         []Trip         `json:"trips"`
	Scans         []BoardingScan `json:"scans"`
	Notifications []Notification `json:"notifications"`
	Alerts        []Alert        `json:"alerts"`
	FeeChanges    []FeeChange    `json:"feeChanges"`
	AuditCount    int            `json:"auditCount"`
}

type VehicleInput struct {
	OperationID  string `json:"operationId"`
	Registration string `json:"registration"`
	Capacity     int    `json:"capacity"`
	Contracted   bool   `json:"contracted"`
	CostPaisa    int    `json:"costPaisa"`
}

type DriverInput struct {
	OperationID string `json:"operationId"`
	Name        string `json:"name"`
}

type RouteInput struct {
	OperationID          string `json:"operationId"`
	Name                 string `json:"name"`
	Capacity             int    `json:"capacity"`
	CostPaisa            int    `json:"costPaisa"`
	VehicleID            string `json:"vehicleId,omitempty"`
	DriverID             string `json:"driverId,omitempty"`
	GeofenceLatMicros    int64  `json:"geofenceLatMicros,omitempty"`
	GeofenceLngMicros    int64  `json:"geofenceLngMicros,omitempty"`
	GeofenceRadiusMeters int    `json:"geofenceRadiusMeters,omitempty"`
	WindowStart          string `json:"windowStart,omitempty"`
	WindowEnd            string `json:"windowEnd,omitempty"`
	FeePerStopPaisa      int    `json:"feePerStopPaisa"`
}

type StopInput struct {
	OperationID string        `json:"operationId"`
	Name        string        `json:"name"`
	Sequence    int           `json:"sequence"`
	FeePaisa    int           `json:"feePaisa"`
	Students    []StopStudent `json:"students"`
}

type TripInput struct {
	OperationID string   `json:"operationId"`
	RouteID     string   `json:"routeId"`
	Direction   string   `json:"direction"`
	StudentIDs  []string `json:"studentIds"`
}

type ScopeInput struct {
	BranchID string `json:"branchId"`
}

type LocationInput struct {
	BranchID        string `json:"branchId"`
	LatitudeMicros  int64  `json:"latitudeMicros"`
	LongitudeMicros int64  `json:"longitudeMicros"`
	BatteryPercent  int    `json:"batteryPercent"`
}

type ScanInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	TripID      string `json:"tripId"`
	StudentID   string `json:"studentId"`
	GuardianID  string `json:"guardianId,omitempty"`
	Kind        string `json:"kind"`
	ScannedAt   string `json:"scannedAt,omitempty"`
}

type LiveLocation struct {
	Visible         bool   `json:"visible"`
	Stale           bool   `json:"stale"`
	SamplingSeconds int    `json:"samplingSeconds"`
	LatitudeMicros  int64  `json:"latitudeMicros,omitempty"`
	LongitudeMicros int64  `json:"longitudeMicros,omitempty"`
	UpdatedAt       string `json:"updatedAt,omitempty"`
	Message         string `json:"message,omitempty"`
}
