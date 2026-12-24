//go:build integration

package transport

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedTransportBranch(t *testing.T, db *sql.DB, tenant string) string {
	t.Helper()
	ctx := context.Background()
	branch := testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Transport Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "t-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresTransportPersistenceReplayAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedTransportBranch(t, owner, tenant)
	otherBranch := seedTransportBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	vehicle, err := svc.AddVehicle(ctx, tenant, branch, "tm-1", VehicleInput{
		OperationID: "pg-veh", Registration: "PG-1", Capacity: 30, CostPaisa: 2_000_000, Contracted: true,
	})
	if err != nil {
		t.Fatalf("vehicle: %v", err)
	}
	driver, err := svc.AddDriver(ctx, tenant, branch, "tm-1", DriverInput{OperationID: "pg-drv", Name: "Driver PG"})
	if err != nil {
		t.Fatalf("driver: %v", err)
	}
	route, err := svc.CreateRoute(ctx, tenant, branch, "tm-1", RouteInput{
		OperationID: "pg-route", Name: "PG Route", Capacity: 20, VehicleID: vehicle.ID, DriverID: driver.ID,
		FeePerStopPaisa: 100_000, WindowStart: "07:00", WindowEnd: "10:00",
	})
	if err != nil {
		t.Fatalf("route: %v", err)
	}
	stopInput := StopInput{
		OperationID: "pg-stop", Name: "PG Stop", Sequence: 1,
		Students: []StopStudent{{StudentID: "s-1", GuardianID: "g-1"}},
	}
	stop, err := svc.AddStop(ctx, tenant, branch, "tm-1", route.ID, stopInput)
	if err != nil {
		t.Fatalf("stop: %v", err)
	}
	trip, err := svc.CreateTrip(ctx, tenant, branch, "tm-1", TripInput{
		OperationID: "pg-trip", RouteID: route.ID, Direction: DirectionPickup, StudentIDs: []string{"s-1"},
	})
	if err != nil {
		t.Fatalf("trip: %v", err)
	}
	scanInput := ScanInput{OperationID: "pg-scan", TripID: trip.ID, StudentID: "s-1", Kind: ScanBoard}
	if _, err := svc.RecordScan(ctx, tenant, branch, "tm-1", scanInput); err != nil {
		t.Fatalf("scan: %v", err)
	}
	if _, err := svc.RecordLocation(ctx, tenant, branch, "tm-1", trip.ID, LocationInput{
		LatitudeMicros: 24_860_000, LongitudeMicros: 67_010_000, BatteryPercent: 15,
	}); err != nil {
		t.Fatalf("location: %v", err)
	}

	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer restarted.Close()
	view, err := (&Service{Store: restarted}).Overview(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("overview after restart: %v", err)
	}
	if len(view.Routes) != 1 || len(view.Vehicles) != 1 || len(view.Drivers) != 1 || len(view.Trips) != 1 || len(view.Scans) != 1 || len(view.Notifications) != 2 || len(view.FeeChanges) != 1 {
		t.Fatalf("persisted view = %+v", view)
	}
	if view.FeeChanges[0].EffectivePeriod != "2027-04" || view.Routes[0].Stops[0].ID != stop.ID {
		t.Fatalf("persisted fee/stop = %+v %+v", view.FeeChanges[0], view.Routes[0].Stops)
	}

	// Replay after a fresh store returns the same scan and adds no duplicate.
	replayed, err := (&Service{Store: restarted}).RecordScan(ctx, tenant, branch, "tm-1", scanInput)
	if err != nil || replayed.ID != view.Scans[0].ID {
		t.Fatalf("scan replay after restart = %+v err=%v", replayed, err)
	}
	view, _ = (&Service{Store: restarted}).Overview(ctx, tenant, branch)
	if len(view.Scans) != 1 || len(view.Notifications) != 2 {
		t.Fatalf("replay duplicated rows: scans=%d notes=%d", len(view.Scans), len(view.Notifications))
	}

	state, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	if _, err := restarted.Save(ctx, tenant, branch, "tm-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(other.Routes) != 0 || len(other.Scans) != 0 || len(other.Operations) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}
	if otherTenantState, err := restarted.Load(ctx, otherTenant, branch); err != nil || len(otherTenantState.Routes) != 0 {
		t.Fatalf("other tenant = %+v err=%v", otherTenantState, err)
	}

	runtime := testsupport.RuntimeOpen(t, rawURL)
	defer runtime.Close()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("rls tx: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	var visible int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.transport_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.transport_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.transport_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
}
