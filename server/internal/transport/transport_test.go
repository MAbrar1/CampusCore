package transport

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/httpx"
)

const (
	testTenant  = "11111111-1111-1111-1111-111111111111"
	testBranch  = "22222222-2222-2222-2222-222222222222"
	otherBranch = "33333333-3333-3333-3333-333333333333"
)

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func principal(tenant, subject string, branches []string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{Subject: subject, TenantID: tenant, Branches: branches, Permissions: permissions}
}

func newService() (*MemoryStore, *Service, *time.Time) {
	store := NewMemoryStore()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	return store, svc, &now
}

func handlerFor(p *httpx.Principal, svc *Service) http.Handler {
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := &Server{Service: svc, log: log}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, log, fixedAuth{p}, 1<<20)
}

func call(t *testing.T, h http.Handler, method, path string, payload any) (int, any) {
	t.Helper()
	var reader io.Reader
	if payload != nil {
		raw, err := json.Marshal(payload)
		if err != nil {
			t.Fatal(err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out any
	if rec.Body.Len() > 0 && strings.Contains(rec.Header().Get("Content-Type"), "json") {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode %s %s: %v (%s)", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func asMap(t *testing.T, value any) map[string]any {
	t.Helper()
	m, ok := value.(map[string]any)
	if !ok {
		t.Fatalf("expected JSON object, got %T: %v", value, value)
	}
	return m
}

func mustRoute(t *testing.T, svc *Service, actor string, in RouteInput) Route {
	t.Helper()
	route, err := svc.CreateRoute(context.Background(), testTenant, testBranch, actor, in)
	if err != nil {
		t.Fatalf("create route: %v", err)
	}
	return route
}

func isRule(err error, code string) bool {
	var ruleErr *RuleError
	return errors.As(err, &ruleErr) && ruleErr.Code == code
}

func TestTransportRouteStopsNotificationsFeeNextPeriodAndReplay(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	vehicle, err := svc.AddVehicle(ctx, testTenant, testBranch, "tm-1", VehicleInput{
		OperationID: "veh-1", Registration: "ABC-123", Capacity: 30, CostPaisa: 5_000_000, Contracted: true,
	})
	if err != nil {
		t.Fatalf("vehicle: %v", err)
	}
	driver, err := svc.AddDriver(ctx, testTenant, testBranch, "tm-1", DriverInput{OperationID: "drv-1", Name: "Driver One"})
	if err != nil {
		t.Fatalf("driver: %v", err)
	}
	small, err := svc.AddVehicle(ctx, testTenant, testBranch, "tm-1", VehicleInput{
		OperationID: "veh-small", Registration: "SM-1", Capacity: 5,
	})
	if err != nil {
		t.Fatalf("small vehicle: %v", err)
	}
	if _, err := svc.CreateRoute(ctx, testTenant, testBranch, "tm-1", RouteInput{
		OperationID: "route-too-small", Name: "Too small", Capacity: 10, VehicleID: small.ID,
	}); !isRule(err, "vehicle_too_small") {
		t.Fatalf("small vehicle error = %v", err)
	}

	route := mustRoute(t, svc, "tm-1", RouteInput{
		OperationID: "route-1", Name: "North Route", Capacity: 20, CostPaisa: 12_500_000,
		VehicleID: vehicle.ID, DriverID: driver.ID, FeePerStopPaisa: 150_000,
		GeofenceLatMicros: 24_860_000, GeofenceLngMicros: 67_010_000, GeofenceRadiusMeters: 300,
		WindowStart: "07:00", WindowEnd: "09:00",
	})
	if route.VehicleID != vehicle.ID || route.DriverID != driver.ID || route.FeePerStopPaisa != 150_000 {
		t.Fatalf("route = %+v", route)
	}

	stopInput := StopInput{
		OperationID: "stop-1", Name: "Main Gate", Sequence: 1,
		Students: []StopStudent{
			{StudentID: "s-1", GuardianID: "g-1", HomePinConsent: true, HomeLatMicros: 24_861_000, HomeLngMicros: 67_011_000},
			{StudentID: "s-2", GuardianID: "g-2", HomePinConsent: false, HomeLatMicros: 24_900_000, HomeLngMicros: 67_900_000},
		},
	}
	stop, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, stopInput)
	if err != nil {
		t.Fatalf("stop: %v", err)
	}
	if stop.FeePaisa != 150_000 {
		t.Fatalf("default stop fee = %d", stop.FeePaisa)
	}
	view, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(view.Notifications) != 2 {
		t.Fatalf("notifications = %+v", view.Notifications)
	}
	for _, note := range view.Notifications {
		if note.Kind != "stop_added" || note.StopID != stop.ID || note.RecipientID == "" {
			t.Fatalf("stop notification = %+v", note)
		}
	}
	if len(view.FeeChanges) != 2 {
		t.Fatalf("fee changes = %+v", view.FeeChanges)
	}
	for _, change := range view.FeeChanges {
		if change.EffectivePeriod != "2027-04" || change.AmountPaisa != 150_000 {
			t.Fatalf("fee change = %+v", change)
		}
	}
	if view.Routes[0].Stops[0].Students[1].HomePinConsent || view.Routes[0].Stops[0].Students[1].HomeLatMicros != 0 {
		t.Fatalf("unconsented home pin was stored: %+v", view.Routes[0].Stops[0].Students[1])
	}

	// A replay with the same operation id adds no second stop, notification or fee change.
	replayed, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, stopInput)
	if err != nil || replayed.ID != stop.ID {
		t.Fatalf("stop replay = %+v err=%v", replayed, err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if len(view.Routes[0].Stops) != 1 || len(view.Notifications) != 2 || len(view.FeeChanges) != 2 {
		t.Fatalf("replay duplicated data: stops=%d notes=%d fees=%d", len(view.Routes[0].Stops), len(view.Notifications), len(view.FeeChanges))
	}
	if _, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, StopInput{
		OperationID: "stop-dup-name", Name: "Main Gate", Sequence: 2,
	}); !isRule(err, "duplicate_stop") {
		t.Fatalf("duplicate stop = %v", err)
	}
}

func TestTransportStopConflictsAndRouteOptimiser(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	route := mustRoute(t, svc, "tm-1", RouteInput{OperationID: "route-opt", Name: "Optimiser Route", Capacity: 10, FeePerStopPaisa: 100_000})
	// Current order is east, near, middle: the suggestion starts at sequence 1
	// and visits the nearest next stop, so it skips to middle before near.
	first, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, StopInput{
		OperationID: "opt-stop-1", Name: "East", Sequence: 1,
		Students: []StopStudent{{StudentID: "s-1", GuardianID: "g-1", HomePinConsent: true, HomeLatMicros: 24_860_000, HomeLngMicros: 67_100_000}},
	})
	if err != nil {
		t.Fatal(err)
	}
	near, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, StopInput{
		OperationID: "opt-stop-2", Name: "Near", Sequence: 2,
		Students: []StopStudent{{StudentID: "s-2", GuardianID: "g-2", HomePinConsent: true, HomeLatMicros: 24_860_000, HomeLngMicros: 67_010_000}},
	})
	if err != nil {
		t.Fatal(err)
	}
	middle, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, StopInput{
		OperationID: "opt-stop-3", Name: "Middle", Sequence: 3,
		Students: []StopStudent{{StudentID: "s-3", GuardianID: "g-3", HomePinConsent: true, HomeLatMicros: 24_860_000, HomeLngMicros: 67_050_000}},
	})
	if err != nil {
		t.Fatal(err)
	}
	view, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	got := view.Routes[0]
	if len(got.SuggestedOrder) != 3 || got.SuggestedOrder[0] != first.ID || got.SuggestedOrder[1] != middle.ID || got.SuggestedOrder[2] != near.ID {
		t.Fatalf("suggested order = %v (first=%s middle=%s near=%s)", got.SuggestedOrder, first.ID, middle.ID, near.ID)
	}
	if got.EstimatedSavingMeters <= 0 {
		t.Fatalf("expected a shorter suggestion, saving=%d", got.EstimatedSavingMeters)
	}
	if _, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, StopInput{OperationID: "dup-seq", Name: "Other", Sequence: 1}); !isRule(err, "stop_sequence_conflict") {
		t.Fatalf("duplicate sequence = %v", err)
	}
	if _, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, StopInput{OperationID: "dup-name", Name: "East", Sequence: 4}); !isRule(err, "duplicate_stop") {
		t.Fatalf("duplicate name = %v", err)
	}
	if _, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, StopInput{OperationID: "bad-op", Name: "Bad", Sequence: 5, Students: []StopStudent{{StudentID: "s", GuardianID: ""}}}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("missing guardian = %v", err)
	}
}

func TestTransportTrackingPrivacyStaleAndGeofence(t *testing.T) {
	_, svc, now := newService()
	ctx := context.Background()
	route := mustRoute(t, svc, "tm-1", RouteInput{
		OperationID: "track-route", Name: "Tracking Route", Capacity: 10,
		GeofenceLatMicros: 24_860_000, GeofenceLngMicros: 67_010_000, GeofenceRadiusMeters: 100,
		WindowStart: "07:00", WindowEnd: "09:00",
	})
	trip, err := svc.CreateTrip(ctx, testTenant, testBranch, "tm-1", TripInput{
		OperationID: "trip-1", RouteID: route.ID, Direction: DirectionPickup, StudentIDs: []string{"s-1"},
	})
	if err != nil {
		t.Fatalf("trip: %v", err)
	}
	*now = time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	live, err := svc.RecordLocation(ctx, testTenant, testBranch, "tm-1", trip.ID, LocationInput{
		LatitudeMicros: 24_860_100, LongitudeMicros: 67_010_100, BatteryPercent: 15,
	})
	if err != nil {
		t.Fatalf("location: %v", err)
	}
	if !live.Visible || live.Stale || live.SamplingSeconds != 60 || live.LatitudeMicros == 0 {
		t.Fatalf("low-battery live view = %+v", live)
	}
	*now = now.Add(3 * time.Minute)
	stale, err := svc.LiveLocation(ctx, testTenant, testBranch, trip.ID)
	if err != nil {
		t.Fatalf("live view: %v", err)
	}
	if !stale.Visible || !stale.Stale {
		t.Fatalf("stale view = %+v", stale)
	}
	*now = time.Date(2027, 3, 10, 10, 0, 0, 0, time.UTC)
	hidden, err := svc.LiveLocation(ctx, testTenant, testBranch, trip.ID)
	if err != nil {
		t.Fatalf("hidden view: %v", err)
	}
	if hidden.Visible || hidden.LatitudeMicros != 0 || hidden.LongitudeMicros != 0 {
		t.Fatalf("privacy window leaked coordinates: %+v", hidden)
	}

	// A ping far outside the geofence creates one alert per outside episode.
	*now = time.Date(2027, 3, 10, 8, 5, 0, 0, time.UTC)
	for i := 0; i < 2; i++ {
		if _, err := svc.RecordLocation(ctx, testTenant, testBranch, "tm-1", trip.ID, LocationInput{
			LatitudeMicros: 24_900_000, LongitudeMicros: 67_050_000, BatteryPercent: 90,
		}); err != nil {
			t.Fatalf("outside location: %v", err)
		}
	}
	view, _ := svc.Overview(ctx, testTenant, testBranch)
	geofence := 0
	for _, alert := range view.Alerts {
		if alert.Kind == "geofence" {
			geofence++
		}
	}
	if geofence != 1 {
		t.Fatalf("geofence alerts = %d, want 1", geofence)
	}
	high, _ := svc.LiveLocation(ctx, testTenant, testBranch, trip.ID)
	if high.SamplingSeconds != 15 {
		t.Fatalf("high-battery sampling = %d, want 15", high.SamplingSeconds)
	}
}

func TestTransportBoardingScanReplayOfflineAndMissingScans(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	route := mustRoute(t, svc, "tm-1", RouteInput{OperationID: "scan-route", Name: "Scan Route", Capacity: 10, FeePerStopPaisa: 50_000})
	if _, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, StopInput{
		OperationID: "scan-stop", Name: "Stop A", Sequence: 1,
		Students: []StopStudent{{StudentID: "s-1", GuardianID: "g-1"}},
	}); err != nil {
		t.Fatal(err)
	}
	trip, err := svc.CreateTrip(ctx, testTenant, testBranch, "tm-1", TripInput{
		OperationID: "scan-trip", RouteID: route.ID, Direction: DirectionPickup, StudentIDs: []string{"s-1", "s-2"},
	})
	if err != nil {
		t.Fatal(err)
	}
	scanInput := ScanInput{OperationID: "scan-op-1", TripID: trip.ID, StudentID: "s-1", Kind: ScanBoard, ScannedAt: "2027-03-10T08:01:00Z"}
	first, err := svc.RecordScan(ctx, testTenant, testBranch, "tm-1", scanInput)
	if err != nil {
		t.Fatalf("scan: %v", err)
	}
	if first.GuardianID != "g-1" {
		t.Fatalf("guardian was not derived from stop: %+v", first)
	}
	replay, err := svc.RecordScan(ctx, testTenant, testBranch, "tm-1", scanInput)
	if err != nil || replay.ID != first.ID {
		t.Fatalf("replay = %+v err=%v", replay, err)
	}
	view, _ := svc.Overview(ctx, testTenant, testBranch)
	boardingNotes := 0
	for _, note := range view.Notifications {
		if note.Kind == "boarding" {
			boardingNotes++
		}
	}
	if len(view.Scans) != 1 || boardingNotes != 1 {
		t.Fatalf("replay duplicated scan/notification: scans=%d boardingNotes=%d", len(view.Scans), boardingNotes)
	}
	conflict := scanInput
	conflict.StudentID = "s-2"
	if _, err := svc.RecordScan(ctx, testTenant, testBranch, "tm-1", conflict); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("same operation id with different payload = %v", err)
	}
	if _, err := svc.RecordScan(ctx, testTenant, testBranch, "tm-1", ScanInput{
		OperationID: "scan-op-off-roster", TripID: trip.ID, StudentID: "s-9", Kind: ScanBoard,
	}); !isRule(err, "student_not_on_trip") {
		t.Fatalf("off-roster scan = %v", err)
	}
	if _, err := svc.RecordScan(ctx, testTenant, testBranch, "tm-1", ScanInput{
		OperationID: "scan-op-bad-time", TripID: trip.ID, StudentID: "s-2", Kind: ScanDrop, ScannedAt: "not-a-time",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad scannedAt = %v", err)
	}
	created, err := svc.MissingScans(ctx, testTenant, testBranch, "tm-1", trip.ID)
	if err != nil {
		t.Fatalf("missing scans: %v", err)
	}
	if len(created) != 1 || created[0].StudentID != "s-2" || created[0].Kind != "missing_scan" {
		t.Fatalf("missing scans = %+v", created)
	}
	again, err := svc.MissingScans(ctx, testTenant, testBranch, "tm-1", trip.ID)
	if err != nil || len(again) != 0 {
		t.Fatalf("missing scans replay = %+v err=%v", again, err)
	}
	drop, err := svc.RecordScan(ctx, testTenant, testBranch, "tm-1", ScanInput{
		OperationID: "scan-op-drop", TripID: trip.ID, StudentID: "s-2", GuardianID: "g-2", Kind: ScanDrop,
	})
	if err != nil || drop.Kind != ScanDrop {
		t.Fatalf("drop scan = %+v err=%v", drop, err)
	}
}

func TestTransportPrivacyWindowOvernightCapacityAndPinHiding(t *testing.T) {
	_, svc, now := newService()
	ctx := context.Background()
	route := mustRoute(t, svc, "tm-1", RouteInput{
		OperationID: "night-route", Name: "Night Route", Capacity: 2,
		WindowStart: "22:00", WindowEnd: "06:00",
	})
	if _, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, StopInput{
		OperationID: "night-stop-1", Name: "First", Sequence: 1,
		Students: []StopStudent{
			{StudentID: "s-1", GuardianID: "g-1", HomePinConsent: true, HomeLatMicros: 24_860_000, HomeLngMicros: 67_010_000},
			{StudentID: "s-2", GuardianID: "g-2", HomePinConsent: true, HomeLatMicros: 24_861_000, HomeLngMicros: 67_011_000},
		},
	}); err != nil {
		t.Fatalf("first stop: %v", err)
	}
	if _, err := svc.AddStop(ctx, testTenant, testBranch, "tm-1", route.ID, StopInput{
		OperationID: "night-stop-2", Name: "Overflow", Sequence: 2,
		Students: []StopStudent{{StudentID: "s-3", GuardianID: "g-3"}},
	}); !isRule(err, "route_capacity_exceeded") {
		t.Fatalf("student capacity check = %v", err)
	}
	trip, err := svc.CreateTrip(ctx, testTenant, testBranch, "tm-1", TripInput{
		OperationID: "night-trip", RouteID: route.ID, Direction: DirectionPickup, StudentIDs: []string{"s-1"},
	})
	if err != nil {
		t.Fatalf("trip: %v", err)
	}
	if _, err := svc.RecordLocation(ctx, testTenant, testBranch, "tm-1", trip.ID, LocationInput{
		LatitudeMicros: 24_860_000, LongitudeMicros: 67_010_000, BatteryPercent: 80,
	}); err != nil {
		t.Fatalf("location: %v", err)
	}
	*now = time.Date(2027, 3, 10, 23, 0, 0, 0, time.UTC)
	if view, err := svc.LiveLocation(ctx, testTenant, testBranch, trip.ID); err != nil || !view.Visible {
		t.Fatalf("overnight window should be visible: %+v err=%v", view, err)
	}
	*now = time.Date(2027, 3, 10, 12, 0, 0, 0, time.UTC)
	if view, err := svc.LiveLocation(ctx, testTenant, testBranch, trip.ID); err != nil || view.Visible {
		t.Fatalf("overnight window should be hidden at noon: %+v err=%v", view, err)
	}
	full, err := svc.OverviewFor(ctx, testTenant, testBranch, true)
	if err != nil || full.Routes[0].Stops[0].Students[0].HomeLatMicros == 0 {
		t.Fatalf("planner overview should include pins: %+v err=%v", full.Routes, err)
	}
	stripped, err := svc.OverviewFor(ctx, testTenant, testBranch, false)
	if err != nil {
		t.Fatal(err)
	}
	for _, stop := range stripped.Routes[0].Stops {
		for _, student := range stop.Students {
			if student.HomeLatMicros != 0 || student.HomeLngMicros != 0 || !student.HomePinConsent {
				t.Fatalf("reader overview leaked home pin: %+v", student)
			}
		}
	}
	if _, err := svc.CreateRoute(ctx, testTenant, testBranch, "tm-1", RouteInput{
		OperationID: "half-window", Name: "Half Window", Capacity: 5, WindowStart: "07:00",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("half privacy window = %v", err)
	}
}

func TestTransportPermissionsScopeAndHTTPReplay(t *testing.T) {
	_, svc, _ := newService()
	manager := principal(testTenant, "tm-1", []string{testBranch}, ActionRead, ActionWrite, ActionTrack, ActionScan)
	h := handlerFor(manager, svc)

	code, body := call(t, h, http.MethodPost, "/v1/transport/vehicles", map[string]any{
		"branchId": testBranch, "operationId": "http-veh-1", "registration": "HTTP-1", "capacity": 20, "costPaisa": 100,
	})
	if code != http.StatusCreated {
		t.Fatalf("vehicle status = %d body=%v", code, body)
	}
	vehicleID := asMap(t, body)["id"]
	code, replay := call(t, h, http.MethodPost, "/v1/transport/vehicles", map[string]any{
		"branchId": testBranch, "operationId": "http-veh-1", "registration": "HTTP-1", "capacity": 20, "costPaisa": 100,
	})
	if code != http.StatusCreated || asMap(t, replay)["id"] != vehicleID {
		t.Fatalf("vehicle replay = %d %v", code, replay)
	}
	if code, _ := call(t, h, http.MethodPost, "/v1/transport/vehicles", map[string]any{
		"branchId": testBranch, "operationId": "http-veh-2", "registration": "HTTP-1", "capacity": 20, "costPaisa": 100,
	}); code != http.StatusConflict {
		t.Fatalf("duplicate vehicle status = %d", code)
	}
	code, routeBody := call(t, h, http.MethodPost, "/v1/transport/routes", map[string]any{
		"branchId": testBranch, "operationId": "http-route-1", "name": "HTTP Route", "capacity": 10,
		"vehicleId": vehicleID, "feePerStopPaisa": 10, "windowStart": "00:00", "windowEnd": "23:59",
	})
	if code != http.StatusCreated {
		t.Fatalf("route status = %d body=%v", code, routeBody)
	}
	routeID := asMap(t, routeBody)["id"]
	code, tripBody := call(t, h, http.MethodPost, "/v1/transport/trips", map[string]any{
		"branchId": testBranch, "operationId": "http-trip-1", "routeId": routeID, "direction": "pickup", "studentIds": []string{"s-1"},
	})
	if code != http.StatusCreated {
		t.Fatalf("trip status = %d body=%v", code, tripBody)
	}
	tripID, _ := asMap(t, tripBody)["id"].(string)
	scanPath := "/v1/transport/boarding-scans"
	scanBody := map[string]any{"branchId": testBranch, "operationId": "http-scan-1", "tripId": tripID, "studentId": "s-1", "guardianId": "g-1", "kind": "board"}
	code, first := call(t, h, http.MethodPost, scanPath, scanBody)
	if code != http.StatusCreated {
		t.Fatalf("scan status = %d body=%v", code, first)
	}
	code, second := call(t, h, http.MethodPost, scanPath, scanBody)
	if code != http.StatusCreated || asMap(t, second)["id"] != asMap(t, first)["id"] {
		t.Fatalf("scan replay = %d %v", code, second)
	}
	code, location := call(t, h, http.MethodPost, "/v1/transport/trips/"+tripID+"/location", map[string]any{
		"branchId": testBranch, "latitudeMicros": 24860000, "longitudeMicros": 67010000, "batteryPercent": 80,
	})
	if code != http.StatusOK || asMap(t, location)["visible"] != true {
		t.Fatalf("location = %d %v", code, location)
	}

	routeIDText, _ := routeID.(string)
	if code, stopBody := call(t, h, http.MethodPost, "/v1/transport/routes/"+routeIDText+"/stops", map[string]any{
		"branchId": testBranch, "operationId": "http-stop-1", "name": "HTTP Stop", "sequence": 1,
		"students": []map[string]any{{"studentId": "s-1", "guardianId": "g-1", "homePinConsent": true, "homeLatMicros": 24860000, "homeLngMicros": 67010000}},
	}); code != http.StatusCreated {
		t.Fatalf("stop status = %d body=%v", code, stopBody)
	}

	// Read-only role can read, but cannot write, track or scan. It sees no raw home pins.
	reader := principal(testTenant, "auditor-1", []string{testBranch}, ActionRead)
	rh := handlerFor(reader, svc)
	code, readBody := call(t, rh, http.MethodGet, "/v1/transport?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("reader overview status = %d", code)
	}
	for _, routeItem := range asMap(t, readBody)["routes"].([]any) {
		for _, stopItem := range asMap(t, routeItem)["stops"].([]any) {
			for _, studentItem := range asMap(t, stopItem)["students"].([]any) {
				student := asMap(t, studentItem)
				if student["homeLatMicros"] != nil || student["homeLngMicros"] != nil {
					t.Fatalf("reader overview leaked home pin: %v", student)
				}
			}
		}
	}
	if code, _ := call(t, rh, http.MethodPost, "/v1/transport/vehicles", map[string]any{
		"branchId": testBranch, "operationId": "ro-veh", "registration": "RO-1", "capacity": 10,
	}); code != http.StatusForbidden {
		t.Fatalf("reader write status = %d", code)
	}
	if code, _ := call(t, rh, http.MethodPost, scanPath, scanBody); code != http.StatusForbidden {
		t.Fatalf("reader scan status = %d", code)
	}
	if code, _ := call(t, rh, http.MethodPost, "/v1/transport/trips/"+tripID+"/location", map[string]any{
		"branchId": testBranch, "latitudeMicros": 1, "longitudeMicros": 1, "batteryPercent": 80,
	}); code != http.StatusForbidden {
		t.Fatalf("reader track status = %d", code)
	}

	// Branch scope and platform tokens are refused.
	other := principal(testTenant, "tm-2", []string{otherBranch}, ActionRead, ActionWrite, ActionTrack, ActionScan)
	oh := handlerFor(other, svc)
	if code, _ := call(t, oh, http.MethodGet, "/v1/transport?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other branch status = %d", code)
	}
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}
	ph := handlerFor(platform, svc)
	if code, _ := call(t, ph, http.MethodGet, "/v1/transport?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("platform status = %d", code)
	}
}
