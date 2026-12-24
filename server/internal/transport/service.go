package transport

import (
	"context"
	"errors"
	"fmt"
	"math"
	"sort"
	"strings"
	"time"
	_ "time/tzdata"
)

// Store persists the branch transport document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies transport rules over a Store.
type Service struct {
	Store Store
	Now   func() time.Time
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) requireStore() error {
	if s == nil || s.Store == nil {
		return ErrStore
	}
	return nil
}

func (s *Service) update(ctx context.Context, tenant, branch, actor string, apply func(*State, time.Time) (bool, error)) (State, error) {
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.Load(ctx, tenant, branch)
		if err != nil {
			return State{}, err
		}
		ensureState(&state)
		now := s.now()
		changed, err := apply(&state, now)
		if err != nil {
			return State{}, err
		}
		if !changed {
			return state, nil
		}
		saved, err := s.Store.Save(ctx, tenant, branch, actor, state.Version, state)
		if errors.Is(err, ErrConflict) {
			continue
		}
		if err != nil {
			return State{}, err
		}
		return saved, nil
	}
	return State{}, ErrConflict
}

func actorOf(value string) (string, error) {
	actor := strings.TrimSpace(value)
	if actor == "" || len(actor) > 200 {
		return "", fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	return actor, nil
}

func requireOp(value string) (string, error) {
	op := strings.TrimSpace(value)
	if op == "" || len(op) > 200 {
		return "", fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	return op, nil
}

func scopeOf(tenantID, branchID string) (string, string, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return "", "", err
	}
	return tenant, branch, nil
}

func remember(state *State, op, kind, hash, resultID string) {
	state.Operations[op] = OperationRecord{Kind: kind, Hash: hash, ResultID: resultID}
}

func replay(state *State, op, kind, hash string) (OperationRecord, bool, error) {
	record, ok := state.Operations[op]
	if !ok {
		return OperationRecord{}, false, nil
	}
	if record.Kind != kind || record.Hash != hash {
		return OperationRecord{}, false, ErrOpConflict
	}
	return record, true, nil
}

func addAudit(state *State, actor, action, detail string, at time.Time) {
	state.Audit = append(state.Audit, AuditEvent{
		ID: newID(), Actor: actor, Action: action, Detail: detail, At: at.UTC(),
	})
}

func findRoute(state State, id string) (Route, bool) {
	for _, route := range state.Routes {
		if route.ID == id {
			return route, true
		}
	}
	return Route{}, false
}

func findVehicle(state State, id string) (Vehicle, bool) {
	for _, vehicle := range state.Vehicles {
		if vehicle.ID == id {
			return vehicle, true
		}
	}
	return Vehicle{}, false
}

func findDriver(state State, id string) (Driver, bool) {
	for _, driver := range state.Drivers {
		if driver.ID == id {
			return driver, true
		}
	}
	return Driver{}, false
}

func findTrip(state State, id string) (Trip, bool) {
	for _, trip := range state.Trips {
		if trip.ID == id {
			return trip, true
		}
	}
	return Trip{}, false
}

func stopIndex(route Route, id string) int {
	for i := range route.Stops {
		if route.Stops[i].ID == id {
			return i
		}
	}
	return -1
}

func sortStops(route *Route) {
	sort.SliceStable(route.Stops, func(i, j int) bool {
		if route.Stops[i].Sequence == route.Stops[j].Sequence {
			return route.Stops[i].ID < route.Stops[j].ID
		}
		return route.Stops[i].Sequence < route.Stops[j].Sequence
	})
}

// suggestOrder builds a stop clustering suggestion from consented home pins.
// It needs no map service and returns the current order when fewer than two
// stops have coordinates.
func suggestOrder(route *Route) {
	route.SuggestedOrder = make([]string, 0, len(route.Stops))
	route.EstimatedSavingMeters = 0
	type point struct {
		id       string
		lat, lng int64
		ok       bool
	}
	points := make([]point, len(route.Stops))
	withGeo := 0
	for i := range route.Stops {
		stop := route.Stops[i]
		route.SuggestedOrder = append(route.SuggestedOrder, stop.ID)
		var sumLat, sumLng int64
		var count int64
		for _, student := range stop.Students {
			if student.HomePinConsent && (student.HomeLatMicros != 0 || student.HomeLngMicros != 0) {
				sumLat += student.HomeLatMicros
				sumLng += student.HomeLngMicros
				count++
			}
		}
		if count > 0 {
			points[i] = point{id: stop.ID, lat: sumLat / count, lng: sumLng / count, ok: true}
			withGeo++
		}
	}
	if withGeo < 2 {
		return
	}
	// Greedy nearest-neighbour order starting from the earliest sequenced
	// stop that has a pin, then compare against the current order.
	start := -1
	for i := range points {
		if points[i].ok {
			start = i
			break
		}
	}
	if start < 0 {
		return
	}
	used := make([]bool, len(route.Stops))
	order := make([]string, 0, len(route.Stops))
	current := start
	used[current] = true
	order = append(order, points[current].id)
	// Stops without pins stay after the clustered stops in their current order.
	for len(order) < len(route.Stops) {
		next := -1
		best := math.Inf(1)
		for i := range points {
			if used[i] || !points[i].ok {
				continue
			}
			d := distanceMeters(points[current].lat, points[current].lng, points[i].lat, points[i].lng)
			if d < best {
				best = d
				next = i
			}
		}
		if next < 0 {
			break
		}
		used[next] = true
		order = append(order, points[next].id)
		current = next
	}
	for i := range points {
		if !used[i] {
			order = append(order, points[i].id)
		}
	}
	route.SuggestedOrder = order
	total := func(ids []string) float64 {
		var sum float64
		for i := 1; i < len(ids); i++ {
			a, b := -1, -1
			for j := range points {
				if points[j].id == ids[i-1] {
					a = j
				}
				if points[j].id == ids[i] {
					b = j
				}
			}
			if a >= 0 && b >= 0 && points[a].ok && points[b].ok {
				sum += distanceMeters(points[a].lat, points[a].lng, points[b].lat, points[b].lng)
			}
		}
		return sum
	}
	currentOrder := make([]string, 0, len(route.Stops))
	for i := range route.Stops {
		currentOrder = append(currentOrder, route.Stops[i].ID)
	}
	saving := total(currentOrder) - total(order)
	if saving > 0 {
		route.EstimatedSavingMeters = roundMeters(saving)
	}
}

func (s *Service) decorateRoute(route *Route) {
	sortStops(route)
	suggestOrder(route)
}

// Overview returns the branch transport state with consented home pins. Use
// OverviewFor to hide pins from roles that cannot plan routes.
func (s *Service) Overview(ctx context.Context, tenantID, branchID string) (Overview, error) {
	return s.OverviewFor(ctx, tenantID, branchID, true)
}

// OverviewFor returns the branch transport state. Raw home pins are removed
// when includeHomePins is false; the optimiser suggestion is still included.
func (s *Service) OverviewFor(ctx context.Context, tenantID, branchID string, includeHomePins bool) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Overview{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Overview{}, err
	}
	ensureState(&state)
	for i := range state.Routes {
		s.decorateRoute(&state.Routes[i])
	}
	if !includeHomePins {
		for i := range state.Routes {
			for j := range state.Routes[i].Stops {
				for k := range state.Routes[i].Stops[j].Students {
					student := &state.Routes[i].Stops[j].Students[k]
					student.HomeLatMicros, student.HomeLngMicros = 0, 0
				}
			}
		}
	}
	return Overview{
		Routes: state.Routes, Vehicles: state.Vehicles, Drivers: state.Drivers,
		Trips: state.Trips, Scans: state.Scans, Notifications: state.Notifications,
		Alerts: state.Alerts, FeeChanges: state.FeeChanges, AuditCount: len(state.Audit),
	}, nil
}

// AddVehicle records a school or contracted van.
func (s *Service) AddVehicle(ctx context.Context, tenant, branch, actor string, in VehicleInput) (Vehicle, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Vehicle{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Vehicle{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Vehicle{}, err
	}
	var result Vehicle
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "vehicle_add", hashOf(in)); err != nil || ok {
			if ok {
				for _, vehicle := range state.Vehicles {
					if vehicle.ID == rec.ResultID {
						result = vehicle
					}
				}
			}
			return false, err
		}
		registration := strings.TrimSpace(in.Registration)
		if registration == "" || len(registration) > 80 {
			return false, fmt.Errorf("%w: registration is required", ErrInvalid)
		}
		if in.Capacity < 1 || in.Capacity > 200 {
			return false, fmt.Errorf("%w: capacity must be between 1 and 200", ErrInvalid)
		}
		if !validMoney(in.CostPaisa) {
			return false, fmt.Errorf("%w: costPaisa is out of range", ErrInvalid)
		}
		for _, vehicle := range state.Vehicles {
			if strings.EqualFold(vehicle.Registration, registration) {
				return false, rule("duplicate_vehicle", "A vehicle with this registration already exists.")
			}
		}
		vehicle := Vehicle{ID: newID(), Registration: registration, Capacity: in.Capacity, Contracted: in.Contracted, CostPaisa: in.CostPaisa}
		state.Vehicles = append(state.Vehicles, vehicle)
		remember(state, op, "vehicle_add", hashOf(in), vehicle.ID)
		addAudit(state, actor, "vehicle.add", registration, now)
		result = vehicle
		return true, nil
	})
	return result, err
}

// AddDriver records a driver who can be assigned to a route.
func (s *Service) AddDriver(ctx context.Context, tenant, branch, actor string, in DriverInput) (Driver, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Driver{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Driver{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Driver{}, err
	}
	var result Driver
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "driver_add", hashOf(in)); err != nil || ok {
			if ok {
				for _, driver := range state.Drivers {
					if driver.ID == rec.ResultID {
						result = driver
					}
				}
			}
			return false, err
		}
		name := strings.TrimSpace(in.Name)
		if name == "" || len(name) > 120 {
			return false, fmt.Errorf("%w: driver name is required", ErrInvalid)
		}
		driver := Driver{ID: newID(), Name: name}
		state.Drivers = append(state.Drivers, driver)
		remember(state, op, "driver_add", hashOf(in), driver.ID)
		addAudit(state, actor, "driver.add", name, now)
		result = driver
		return true, nil
	})
	return result, err
}

// CreateRoute creates a route with capacity, cost, vehicle/driver assignment,
// privacy window and geofence settings.
func (s *Service) CreateRoute(ctx context.Context, tenant, branch, actor string, in RouteInput) (Route, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Route{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Route{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Route{}, err
	}
	var result Route
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "route_create", hashOf(in)); err != nil || ok {
			if ok {
				result, _ = findRoute(*state, rec.ResultID)
				s.decorateRoute(&result)
			}
			return false, err
		}
		name := strings.TrimSpace(in.Name)
		if name == "" || len(name) > 120 {
			return false, fmt.Errorf("%w: route name is required", ErrInvalid)
		}
		if in.Capacity < 1 || in.Capacity > 200 {
			return false, fmt.Errorf("%w: capacity must be between 1 and 200", ErrInvalid)
		}
		if !validMoney(in.CostPaisa) || !validMoney(in.FeePerStopPaisa) {
			return false, fmt.Errorf("%w: money values are out of range", ErrInvalid)
		}
		radius := in.GeofenceRadiusMeters
		if radius == 0 {
			radius = 150
		}
		if radius < 10 || radius > 5000 {
			return false, fmt.Errorf("%w: geofenceRadiusMeters must be between 10 and 5000", ErrInvalid)
		}
		if math.Abs(float64(in.GeofenceLatMicros)) > 90_000_000 || math.Abs(float64(in.GeofenceLngMicros)) > 180_000_000 {
			return false, fmt.Errorf("%w: geofence coordinates are out of range", ErrInvalid)
		}
		if !validClock(in.WindowStart) || !validClock(in.WindowEnd) {
			return false, fmt.Errorf("%w: windowStart and windowEnd use HH:MM", ErrInvalid)
		}
		if (in.WindowStart == "") != (in.WindowEnd == "") {
			return false, fmt.Errorf("%w: the privacy window needs both a start and an end", ErrInvalid)
		}
		if in.WindowStart != "" && in.WindowStart == in.WindowEnd {
			return false, fmt.Errorf("%w: the privacy window must have a start and an end", ErrInvalid)
		}
		vehicleID := strings.TrimSpace(in.VehicleID)
		if vehicleID != "" {
			vehicle, ok := findVehicle(*state, vehicleID)
			if !ok {
				return false, rule("unknown_vehicle", "The assigned vehicle does not exist.")
			}
			if vehicle.Capacity < in.Capacity {
				return false, rule("vehicle_too_small", "The assigned vehicle cannot hold the route capacity.")
			}
		}
		driverID := strings.TrimSpace(in.DriverID)
		if driverID != "" {
			if _, ok := findDriver(*state, driverID); !ok {
				return false, rule("unknown_driver", "The assigned driver does not exist.")
			}
		}
		route := Route{
			ID: newID(), Name: name, Capacity: in.Capacity, CostPaisa: in.CostPaisa,
			VehicleID: vehicleID, DriverID: driverID,
			GeofenceLatMicros: in.GeofenceLatMicros, GeofenceLngMicros: in.GeofenceLngMicros,
			GeofenceRadiusMeters: radius, WindowStart: in.WindowStart, WindowEnd: in.WindowEnd,
			FeePerStopPaisa: in.FeePerStopPaisa, Stops: []Stop{},
			SuggestedOrder: []string{}, EstimatedSavingMeters: 0,
		}
		state.Routes = append(state.Routes, route)
		remember(state, op, "route_create", hashOf(in), route.ID)
		addAudit(state, actor, "route.create", name, now)
		result = route
		return true, nil
	})
	return result, err
}

// AddStop adds a stop to a route. Affected guardians get a notification and
// fee changes take effect only from the next period.
func (s *Service) AddStop(ctx context.Context, tenant, branch, actor, routeID string, in StopInput) (Stop, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Stop{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Stop{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Stop{}, err
	}
	routeID = strings.TrimSpace(routeID)
	if routeID == "" {
		return Stop{}, fmt.Errorf("%w: routeId is required", ErrInvalid)
	}
	var result Stop
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "stop_add", hashOf(struct {
			RouteID string
			Input   StopInput
		}{routeID, in})); err != nil || ok {
			if ok {
				if route, found := findRoute(*state, routeID); found {
					for _, stop := range route.Stops {
						if stop.ID == rec.ResultID {
							result = stop
						}
					}
				}
			}
			return false, err
		}
		routeIndex := -1
		for i := range state.Routes {
			if state.Routes[i].ID == routeID {
				routeIndex = i
				break
			}
		}
		if routeIndex < 0 {
			return false, ErrNotFound
		}
		route := &state.Routes[routeIndex]
		name := strings.TrimSpace(in.Name)
		if name == "" || len(name) > 120 {
			return false, fmt.Errorf("%w: stop name is required", ErrInvalid)
		}
		if in.Sequence < 1 || in.Sequence > 500 {
			return false, fmt.Errorf("%w: stop sequence must be between 1 and 500", ErrInvalid)
		}
		fee := in.FeePaisa
		if fee == 0 {
			fee = route.FeePerStopPaisa
		}
		if !validMoney(fee) {
			return false, fmt.Errorf("%w: feePaisa is out of range", ErrInvalid)
		}
		seenStudents := map[string]bool{}
		for _, student := range in.Students {
			sid := strings.TrimSpace(student.StudentID)
			gid := strings.TrimSpace(student.GuardianID)
			if sid == "" || gid == "" {
				return false, fmt.Errorf("%w: each stop student needs a studentId and guardianId", ErrInvalid)
			}
			if seenStudents[sid] {
				return false, fmt.Errorf("%w: a student appears twice in the stop", ErrInvalid)
			}
			seenStudents[sid] = true
			if student.HomePinConsent && (math.Abs(float64(student.HomeLatMicros)) > 90_000_000 || math.Abs(float64(student.HomeLngMicros)) > 180_000_000) {
				return false, fmt.Errorf("%w: home pin coordinates are out of range", ErrInvalid)
			}
		}
		for _, stop := range route.Stops {
			if strings.EqualFold(stop.Name, name) {
				return false, rule("duplicate_stop", "This route already has a stop with that name.")
			}
			if stop.Sequence == in.Sequence {
				return false, rule("stop_sequence_conflict", "Another stop already uses that sequence.")
			}
		}
		studentCount := len(in.Students)
		for _, stop := range route.Stops {
			studentCount += len(stop.Students)
		}
		if studentCount > route.Capacity {
			return false, rule("route_capacity_exceeded", "The route cannot hold more students than its capacity.")
		}
		students := make([]StopStudent, 0, len(in.Students))
		for _, student := range in.Students {
			student.StudentID = strings.TrimSpace(student.StudentID)
			student.GuardianID = strings.TrimSpace(student.GuardianID)
			if !student.HomePinConsent {
				student.HomeLatMicros, student.HomeLngMicros = 0, 0
			}
			students = append(students, student)
		}
		stop := Stop{ID: newID(), RouteID: routeID, Name: name, Sequence: in.Sequence, FeePaisa: fee, Students: students}
		route.Stops = append(route.Stops, stop)
		s.decorateRoute(route)
		effective := nextPeriod(now)
		for _, student := range stop.Students {
			state.Notifications = append(state.Notifications, Notification{
				ID: newID(), Kind: "stop_added", RecipientID: student.GuardianID,
				StudentID: student.StudentID, RouteID: routeID, StopID: stop.ID,
				Message:   fmt.Sprintf("Stop %s on route %s is now assigned. Fee updates start from %s.", stop.Name, route.Name, effective),
				CreatedAt: now.Format(time.RFC3339),
			})
			if fee > 0 {
				state.FeeChanges = append(state.FeeChanges, FeeChange{
					ID: newID(), RouteID: routeID, StopID: stop.ID, StudentID: student.StudentID,
					AmountPaisa: fee, EffectivePeriod: effective, CreatedAt: now.Format(time.RFC3339),
				})
			}
		}
		remember(state, op, "stop_add", hashOf(struct {
			RouteID string
			Input   StopInput
		}{routeID, in}), stop.ID)
		addAudit(state, actor, "stop.add", routeID+":"+name, now)
		result = stop
		return true, nil
	})
	return result, err
}

// CreateTrip opens a trip with the students expected on board.
func (s *Service) CreateTrip(ctx context.Context, tenant, branch, actor string, in TripInput) (Trip, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Trip{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Trip{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Trip{}, err
	}
	var result Trip
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "trip_create", hashOf(in)); err != nil || ok {
			if ok {
				result, _ = findTrip(*state, rec.ResultID)
			}
			return false, err
		}
		routeID := strings.TrimSpace(in.RouteID)
		route, found := findRoute(*state, routeID)
		if !found || routeID == "" {
			return false, rule("unknown_route", "The trip route does not exist.")
		}
		if in.Direction != DirectionPickup && in.Direction != DirectionDrop {
			return false, fmt.Errorf("%w: direction must be pickup or dropoff", ErrInvalid)
		}
		seen := map[string]bool{}
		students := make([]string, 0, len(in.StudentIDs))
		for _, raw := range in.StudentIDs {
			id := strings.TrimSpace(raw)
			if id == "" || seen[id] {
				return false, fmt.Errorf("%w: studentIds must be unique and non-empty", ErrInvalid)
			}
			seen[id] = true
			students = append(students, id)
		}
		if len(students) > route.Capacity {
			return false, rule("route_capacity_exceeded", "The trip has more students than the route capacity.")
		}
		trip := Trip{ID: newID(), RouteID: routeID, Direction: in.Direction, StudentIDs: students, Status: StatusOpen, CreatedAt: now.Format(time.RFC3339)}
		state.Trips = append(state.Trips, trip)
		remember(state, op, "trip_create", hashOf(in), trip.ID)
		addAudit(state, actor, "trip.create", routeID+":"+in.Direction, now)
		result = trip
		return true, nil
	})
	return result, err
}

// RecordScan appends a boarding or drop-off scan. A replay with the same
// operation id returns the stored scan and adds no second notification.
func (s *Service) RecordScan(ctx context.Context, tenant, branch, actor string, in ScanInput) (BoardingScan, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return BoardingScan{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return BoardingScan{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return BoardingScan{}, err
	}
	var result BoardingScan
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "scan_record", hashOf(in)); err != nil || ok {
			if ok {
				for _, scan := range state.Scans {
					if scan.ID == rec.ResultID {
						result = scan
					}
				}
			}
			return false, err
		}
		tripID := strings.TrimSpace(in.TripID)
		trip, found := findTrip(*state, tripID)
		if !found || tripID == "" {
			return false, rule("unknown_trip", "The boarding trip does not exist.")
		}
		if trip.Status != StatusOpen {
			return false, rule("trip_closed", "This trip is closed for boarding scans.")
		}
		studentID := strings.TrimSpace(in.StudentID)
		if studentID == "" {
			return false, fmt.Errorf("%w: studentId is required", ErrInvalid)
		}
		onTrip := false
		for _, id := range trip.StudentIDs {
			if id == studentID {
				onTrip = true
				break
			}
		}
		if !onTrip {
			return false, rule("student_not_on_trip", "This student is not on the trip roster.")
		}
		if in.Kind != ScanBoard && in.Kind != ScanDrop {
			return false, fmt.Errorf("%w: kind must be board or drop", ErrInvalid)
		}
		scannedAt := strings.TrimSpace(in.ScannedAt)
		if scannedAt == "" {
			scannedAt = now.Format(time.RFC3339)
		} else if _, err := time.Parse(time.RFC3339, scannedAt); err != nil {
			return false, fmt.Errorf("%w: scannedAt must be RFC3339", ErrInvalid)
		}
		guardian := strings.TrimSpace(in.GuardianID)
		if guardian == "" {
			if route, ok := findRoute(*state, trip.RouteID); ok {
				for _, stop := range route.Stops {
					for _, student := range stop.Students {
						if student.StudentID == studentID && student.GuardianID != "" {
							guardian = student.GuardianID
						}
					}
				}
			}
		}
		if guardian == "" {
			return false, fmt.Errorf("%w: guardianId is required when the student is not on a route stop", ErrInvalid)
		}
		scan := BoardingScan{
			ID: newID(), TripID: tripID, StudentID: studentID, GuardianID: guardian,
			Kind: in.Kind, ScannedAt: scannedAt, RecordedAt: now.Format(time.RFC3339), Actor: actor,
		}
		state.Scans = append(state.Scans, scan)
		verb := "boarded"
		if in.Kind == ScanDrop {
			verb = "was dropped off"
		}
		state.Notifications = append(state.Notifications, Notification{
			ID: newID(), Kind: "boarding", RecipientID: guardian, StudentID: studentID,
			TripID: tripID, Message: fmt.Sprintf("Student %s %s the vehicle.", studentID, verb),
			CreatedAt: now.Format(time.RFC3339),
		})
		remember(state, op, "scan_record", hashOf(in), scan.ID)
		addAudit(state, actor, "scan."+in.Kind, tripID+":"+studentID, now)
		result = scan
		return true, nil
	})
	return result, err
}

// MissingScans raises one alert for every student on the trip without a board
// scan. Alerts are de-duplicated per trip and student.
func (s *Service) MissingScans(ctx context.Context, tenant, branch, actor, tripID string) ([]Alert, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return nil, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return nil, err
	}
	tripID = strings.TrimSpace(tripID)
	var created []Alert
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		trip, found := findTrip(*state, tripID)
		if !found {
			return false, ErrNotFound
		}
		boarded := map[string]bool{}
		for _, scan := range state.Scans {
			if scan.TripID == tripID && scan.Kind == ScanBoard {
				boarded[scan.StudentID] = true
			}
		}
		existing := map[string]bool{}
		for _, alert := range state.Alerts {
			if alert.Kind == "missing_scan" && alert.TripID == tripID {
				existing[alert.StudentID] = true
			}
		}
		created = nil
		for _, studentID := range trip.StudentIDs {
			if boarded[studentID] || existing[studentID] {
				continue
			}
			alert := Alert{
				ID: newID(), Kind: "missing_scan", TripID: tripID, RouteID: trip.RouteID,
				StudentID: studentID, Message: "No boarding scan was recorded for this student.",
				CreatedAt: now.Format(time.RFC3339),
			}
			state.Alerts = append(state.Alerts, alert)
			created = append(created, alert)
		}
		if created == nil {
			created = []Alert{}
		}
		if len(created) > 0 {
			addAudit(state, actor, "scan.missing", tripID, now)
			return true, nil
		}
		return false, nil
	})
	return created, err
}

func batterySampling(battery int) int {
	switch {
	case battery <= 20:
		return 60
	case battery <= 50:
		return 30
	default:
		return 15
	}
}

// RecordLocation stores a driver-phone GPS point with battery-aware sampling
// and raises one geofence alert per outside-geofence episode.
func (s *Service) RecordLocation(ctx context.Context, tenant, branch, actor, tripID string, in LocationInput) (LiveLocation, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return LiveLocation{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return LiveLocation{}, err
	}
	tripID = strings.TrimSpace(tripID)
	if tripID == "" {
		return LiveLocation{}, fmt.Errorf("%w: tripId is required", ErrInvalid)
	}
	if math.Abs(float64(in.LatitudeMicros)) > 90_000_000 || math.Abs(float64(in.LongitudeMicros)) > 180_000_000 {
		return LiveLocation{}, fmt.Errorf("%w: coordinates are out of range", ErrInvalid)
	}
	if in.BatteryPercent < 0 || in.BatteryPercent > 100 {
		return LiveLocation{}, fmt.Errorf("%w: batteryPercent must be between 0 and 100", ErrInvalid)
	}
	var live LiveLocation
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		trip, found := findTrip(*state, tripID)
		if !found {
			return false, rule("unknown_trip", "The tracking trip does not exist.")
		}
		if trip.Status != StatusOpen {
			return false, rule("trip_closed", "This trip is closed.")
		}
		sampling := batterySampling(in.BatteryPercent)
		point := TrackingState{
			LatitudeMicros: in.LatitudeMicros, LongitudeMicros: in.LongitudeMicros,
			BatteryPercent: in.BatteryPercent, SamplingSeconds: sampling,
			UpdatedAt: now.Format(time.RFC3339),
		}
		route, routeOK := findRoute(*state, trip.RouteID)
		if routeOK && (route.GeofenceLatMicros != 0 || route.GeofenceLngMicros != 0) {
			radius := route.GeofenceRadiusMeters
			if radius <= 0 {
				radius = 150
			}
			point.OutsideGeofence = distanceMeters(route.GeofenceLatMicros, route.GeofenceLngMicros, in.LatitudeMicros, in.LongitudeMicros) > float64(radius)
		}
		previous := state.Tracking[tripID]
		state.Tracking[tripID] = point
		if point.OutsideGeofence && !previous.OutsideGeofence {
			state.Alerts = append(state.Alerts, Alert{
				ID: newID(), Kind: "geofence", TripID: tripID, RouteID: trip.RouteID,
				Message: "The vehicle left the route geofence.", CreatedAt: now.Format(time.RFC3339),
			})
		}
		addAudit(state, actor, "tracking.ping", tripID, now)
		live = s.liveFor(*state, trip, point, now)
		return true, nil
	})
	return live, err
}

// LiveLocation is the parent view. It hides the position outside the route's
// privacy window and marks stale GPS as stale instead of movement.
func (s *Service) LiveLocation(ctx context.Context, tenant, branch, tripID string) (LiveLocation, error) {
	if err := s.requireStore(); err != nil {
		return LiveLocation{}, err
	}
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return LiveLocation{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return LiveLocation{}, err
	}
	ensureState(&state)
	trip, found := findTrip(state, strings.TrimSpace(tripID))
	if !found {
		return LiveLocation{}, ErrNotFound
	}
	point, ok := state.Tracking[trip.ID]
	if !ok {
		return LiveLocation{Message: "No location has arrived for this trip yet.", Stale: true}, nil
	}
	return s.liveFor(state, trip, point, s.now()), nil
}

func (s *Service) liveFor(state State, trip Trip, point TrackingState, now time.Time) LiveLocation {
	route, _ := findRoute(state, trip.RouteID)
	location := time.UTC
	if zone := strings.TrimSpace(state.Timezone); zone != "" {
		if parsed, err := time.LoadLocation(zone); err == nil {
			location = parsed
		}
	}
	local := now.In(location).Format("15:04")
	if route.WindowStart != "" && route.WindowEnd != "" {
		inside := local >= route.WindowStart && local <= route.WindowEnd
		if route.WindowStart > route.WindowEnd {
			inside = local >= route.WindowStart || local <= route.WindowEnd
		}
		if !inside {
			return LiveLocation{
				Visible: false, Stale: false, SamplingSeconds: point.SamplingSeconds,
				Message: "Live tracking is hidden outside the route privacy window.",
			}
		}
	}
	updated, _ := time.Parse(time.RFC3339, point.UpdatedAt)
	staleAfter := time.Duration(point.SamplingSeconds*2) * time.Second
	if staleAfter < 60*time.Second {
		staleAfter = 60 * time.Second
	}
	stale := updated.IsZero() || now.Sub(updated) > staleAfter
	message := ""
	if stale {
		message = "The last location is stale."
	}
	return LiveLocation{
		Visible: true, Stale: stale, SamplingSeconds: point.SamplingSeconds,
		LatitudeMicros: point.LatitudeMicros, LongitudeMicros: point.LongitudeMicros,
		UpdatedAt: point.UpdatedAt, Message: message,
	}
}
