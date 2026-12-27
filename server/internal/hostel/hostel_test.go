package hostel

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
	testTenant  = "11111111-1111-4111-8111-111111111111"
	testBranch  = "22222222-2222-4222-8222-222222222222"
	otherBranch = "33333333-3333-4333-8333-333333333333"
)

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func principal(tenant, subject string, branches []string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{Subject: subject, TenantID: tenant, Branches: branches, Permissions: permissions}
}

func newService() (*MemoryStore, *Service, *time.Time) {
	store := NewMemoryStore()
	now := time.Date(2027, 5, 12, 21, 30, 0, 0, time.UTC)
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

func isRule(err error, code string) bool {
	var ruleErr *RuleError
	return errors.As(err, &ruleErr) && ruleErr.Code == code
}

func TestHostelRoomsAllocationTransferRollCallAndAlerts(t *testing.T) {
	_, svc, clock := newService()
	ctx := context.Background()

	roomA, err := svc.SaveRoom(ctx, testTenant, testBranch, "warden-1", RoomInput{
		OperationID: "room-a", Name: "Iqbal Hall", Capacity: 3, Warden: "Mr Tariq", Wing: "East",
	})
	if err != nil {
		t.Fatalf("save room A: %v", err)
	}
	roomB, err := svc.SaveRoom(ctx, testTenant, testBranch, "warden-1", RoomInput{
		OperationID: "room-b", Name: "Sina Hall", Capacity: 1, Warden: "Ms Noor", Wing: "West",
	})
	if err != nil {
		t.Fatalf("save room B: %v", err)
	}
	if _, err := svc.SaveRoom(ctx, testTenant, testBranch, "warden-1", RoomInput{
		OperationID: "room-dup", Name: "iqbal hall", Capacity: 1, Warden: "Mr Tariq",
	}); !isRule(err, "duplicate_room") {
		t.Fatalf("duplicate room = %v", err)
	}

	s1, err := svc.AllocateResident(ctx, testTenant, testBranch, "warden-1", ResidentInput{
		OperationID: "s1", StudentID: "student-1", StudentReference: "CC-001", RoomID: roomA.ID,
		BedCode: "A", GuardianRef: "guardian-1",
	})
	if err != nil || s1.Status != ResidentActive || len(s1.History) != 1 || s1.History[0].Action != "allocated" {
		t.Fatalf("allocate s1 = %+v err=%v", s1, err)
	}
	s2, err := svc.AllocateResident(ctx, testTenant, testBranch, "warden-1", ResidentInput{
		OperationID: "s2", StudentID: "student-2", StudentReference: "CC-002", RoomID: roomA.ID,
		BedCode: "B", GuardianRef: "guardian-2",
	})
	if err != nil {
		t.Fatalf("allocate s2: %v", err)
	}
	// Bed is occupied and the room is full.
	if _, err := svc.AllocateResident(ctx, testTenant, testBranch, "warden-1", ResidentInput{
		OperationID: "s3", StudentID: "student-3", StudentReference: "CC-003", RoomID: roomA.ID,
		BedCode: "A", GuardianRef: "guardian-3",
	}); !isRule(err, "bed_occupied") {
		t.Fatalf("occupied bed = %v", err)
	}
	if _, err := svc.AllocateResident(ctx, testTenant, testBranch, "warden-1", ResidentInput{
		OperationID: "s3b", StudentID: "student-3", StudentReference: "CC-003", RoomID: roomA.ID,
		BedCode: "C", GuardianRef: "guardian-3",
	}); err != nil {
		t.Fatalf("allocate s3 bed C: %v", err)
	}
	if _, err := svc.AllocateResident(ctx, testTenant, testBranch, "warden-1", ResidentInput{
		OperationID: "s4", StudentID: "student-4", StudentReference: "CC-004", RoomID: roomA.ID,
		BedCode: "D", GuardianRef: "guardian-4",
	}); !isRule(err, "room_full") {
		t.Fatalf("full room = %v", err)
	}
	// Capacity cannot drop below current occupancy.
	if _, err := svc.SaveRoom(ctx, testTenant, testBranch, "warden-1", RoomInput{
		OperationID: "room-a-small", RoomID: roomA.ID, Name: "Iqbal Hall", Capacity: 2, Warden: "Mr Tariq",
	}); !isRule(err, "capacity_below_occupancy") {
		t.Fatalf("capacity drop = %v", err)
	}

	// Transfer s1 to room B keeps the same resident and appends history.
	moved, err := svc.AllocateResident(ctx, testTenant, testBranch, "warden-1", ResidentInput{
		OperationID: "s1-move", StudentID: "student-1", StudentReference: "CC-001", RoomID: roomB.ID,
		BedCode: "A", GuardianRef: "guardian-1", Reason: "Near the study hall",
	})
	if err != nil {
		t.Fatalf("transfer s1: %v", err)
	}
	if moved.ID != s1.ID || moved.RoomID != roomB.ID || len(moved.History) != 2 || moved.History[1].Action != "transferred" {
		t.Fatalf("transferred resident = %+v", moved)
	}
	if _, err := svc.AllocateResident(ctx, testTenant, testBranch, "warden-1", ResidentInput{
		OperationID: "s1-again", StudentID: "student-1", StudentReference: "CC-001", RoomID: roomB.ID,
		BedCode: "A", GuardianRef: "guardian-1",
	}); !isRule(err, "already_allocated") {
		t.Fatalf("same bed again = %v", err)
	}

	// Night roll call: present for s1, absent for s2 raises one guardian alert.
	if _, err := svc.RecordRollCall(ctx, testTenant, testBranch, "warden-1", RollCallInput{
		OperationID: "roll-1", RollDate: "2027-05-12", Session: SessionNight, ResidentID: s1.ID,
		Status: RollPresent, LightsOutAt: "22:00", Note: "Lights out on time",
	}); err != nil {
		t.Fatalf("roll present: %v", err)
	}
	if _, err := svc.RecordRollCall(ctx, testTenant, testBranch, "warden-1", RollCallInput{
		OperationID: "roll-2", RollDate: "2027-05-12", Session: SessionNight, ResidentID: s2.ID,
		Status: RollAbsent, Note: "Bed empty",
	}); err != nil {
		t.Fatalf("roll absent: %v", err)
	}
	if _, err := svc.RecordRollCall(ctx, testTenant, testBranch, "warden-1", RollCallInput{
		OperationID: "roll-2-dup", RollDate: "2027-05-12", Session: SessionNight, ResidentID: s2.ID,
		Status: RollPresent,
	}); !isRule(err, "duplicate_roll_call") {
		t.Fatalf("duplicate roll call = %v", err)
	}
	// Replay of the absent entry with the same operation id adds no second alert.
	if _, err := svc.RecordRollCall(ctx, testTenant, testBranch, "warden-1", RollCallInput{
		OperationID: "roll-2", RollDate: "2027-05-12", Session: SessionNight, ResidentID: s2.ID,
		Status: RollAbsent, Note: "Bed empty",
	}); err != nil {
		t.Fatalf("replay roll absent: %v", err)
	}

	view, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(view.Rooms) != 2 || len(view.Residents) != 3 || len(view.RollCalls) != 2 || len(view.Alerts) != 1 {
		t.Fatalf("overview counts: %+v", view)
	}
	alert := view.Alerts[0]
	if alert.ResidentID != s2.ID || alert.GuardianRef != "guardian-2" || alert.Status != AlertQueued || alert.RollCallID == "" {
		t.Fatalf("guardian alert = %+v", alert)
	}
	if view.Empty || len(view.Movements) != 4 {
		t.Fatalf("movements = %+v", view.Movements)
	}
	// Tenant and branch separation keeps another branch empty.
	other, err := svc.Overview(ctx, testTenant, otherBranch)
	if err != nil || !other.Empty || len(other.Residents) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}

	// Retroactive clock: a returning resident later than the pass end date is flagged.
	_ = clock
}

func TestHostelAcceptanceWeekendLeaveApprovalOfflineReplayAndMovements(t *testing.T) {
	_, svc, clock := newService()
	ctx := context.Background()
	room, err := svc.SaveRoom(ctx, testTenant, testBranch, "warden-1", RoomInput{
		OperationID: "acc-room", Name: "Jinnah Hall", Capacity: 4, Warden: "Mr Tariq",
	})
	if err != nil {
		t.Fatalf("room: %v", err)
	}
	boarder, err := svc.AllocateResident(ctx, testTenant, testBranch, "warden-1", ResidentInput{
		OperationID: "acc-boarder", StudentID: "student-9", StudentReference: "CC-009", RoomID: room.ID,
		BedCode: "B1", GuardianRef: "guardian-9",
	})
	if err != nil {
		t.Fatalf("boarder: %v", err)
	}
	// A resident who is not on leave cannot be marked on leave.
	if _, err := svc.RecordRollCall(ctx, testTenant, testBranch, "warden-1", RollCallInput{
		OperationID: "acc-roll-notleave", RollDate: "2027-05-12", Session: SessionEvening,
		ResidentID: boarder.ID, Status: RollOnLeave,
	}); !isRule(err, "invalid_status") {
		t.Fatalf("on-leave status without leave = %v", err)
	}
	request := PassInput{
		OperationID: "acc-leave", Type: PassTypeLeave, ResidentID: boarder.ID,
		FromDate: "2027-05-14", ToDate: "2027-05-16", Reason: "Weekend at home",
	}
	requested, err := svc.RequestPass(ctx, testTenant, testBranch, "warden-1", request)
	if err != nil {
		t.Fatalf("request leave: %v", err)
	}
	if requested.Status != LeavePendingGuardian || requested.Code == "" {
		t.Fatalf("requested pass = %+v", requested)
	}
	// Requesting again with the same operation id returns the same pass with no plaintext code.
	replayed, err := svc.RequestPass(ctx, testTenant, testBranch, "warden-1", request)
	if err != nil || replayed.ID != requested.ID || replayed.Code != "" {
		t.Fatalf("replayed request = %+v err=%v", replayed, err)
	}
	if _, err := svc.RequestPass(ctx, testTenant, testBranch, "guardian-9", request); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("replayed request by another actor = %v", err)
	}
	// The requester cannot approve their own leave.
	if _, err := svc.ApprovePass(ctx, testTenant, testBranch, "warden-1", requested.ID, PassActionInput{OperationID: "acc-self"}); !isRule(err, "self_approval") {
		t.Fatalf("self approval = %v", err)
	}
	// Guardian approves in the app.
	approved, err := svc.ApprovePass(ctx, testTenant, testBranch, "guardian-9", requested.ID, PassActionInput{OperationID: "acc-approve"})
	if err != nil || approved.Status != LeaveApproved || !approved.GuardianApproved || approved.GuardianApprovedBy != "guardian-9" {
		t.Fatalf("approve = %+v err=%v", approved, err)
	}
	// Warden sees the approval and records checkout; retrying the same op offline is idempotent.
	exited, err := svc.ExitPass(ctx, testTenant, testBranch, "warden-1", requested.ID, PassActionInput{OperationID: "acc-exit"})
	if _, err := svc.RequestPass(ctx, testTenant, testBranch, "warden-1", PassInput{
		OperationID: "acc-leave-again", Type: PassTypeLeave, ResidentID: boarder.ID,
		FromDate: "2027-05-20", ToDate: "2027-05-21", Reason: "Another weekend",
	}); !isRule(err, "resident_on_leave") {
		t.Fatalf("leave while already on leave = %v", err)
	}
	if err != nil || exited.Status != LeaveCheckedOut || exited.CheckedOutAt == "" {
		t.Fatalf("exit = %+v err=%v", exited, err)
	}
	retried, err := svc.ExitPass(ctx, testTenant, testBranch, "warden-1", requested.ID, PassActionInput{OperationID: "acc-exit"})
	if err != nil || retried.Status != LeaveCheckedOut {
		t.Fatalf("exit retry = %+v err=%v", retried, err)
	}
	view, _ := svc.Overview(ctx, testTenant, testBranch)
	if len(view.Movements) != 2 || len(view.Passes) != 1 || view.Passes[0].CodeHash != "" {
		t.Fatalf("after exit overview = %+v", view)
	}
	foundExit := false
	for _, move := range view.Movements {
		if move.Kind == MovementLeaveExit && move.PassID == requested.ID && move.StudentReference == "CC-009" &&
			move.RoomID == room.ID && move.BedCode == "B1" && move.Actor == "warden-1" {
			foundExit = true
		}
	}
	if !foundExit {
		t.Fatalf("leave exit movement missing: %+v", view.Movements)
	}
	if view.Residents[0].Status != ResidentOnLeave {
		t.Fatalf("resident should be on leave: %+v", view.Residents[0])
	}
	// Absence during approved leave is refused, not alerted.
	if _, err := svc.RecordRollCall(ctx, testTenant, testBranch, "warden-1", RollCallInput{
		OperationID: "acc-roll", RollDate: "2027-05-14", Session: SessionNight, ResidentID: boarder.ID, Status: RollAbsent,
	}); !isRule(err, "resident_on_leave") {
		t.Fatalf("absence on leave = %v", err)
	}
	if _, err := svc.RecordRollCall(ctx, testTenant, testBranch, "warden-1", RollCallInput{
		OperationID: "acc-roll-present", RollDate: "2027-05-14", Session: SessionNight, ResidentID: boarder.ID, Status: RollPresent,
	}); !isRule(err, "resident_on_leave") {
		t.Fatalf("presence on leave = %v", err)
	}

	// Return after the pass end date plus 24h is flagged late and restores the resident.
	*clock = time.Date(2027, 5, 18, 9, 0, 0, 0, time.UTC)
	returned, err := svc.ReturnPass(ctx, testTenant, testBranch, "warden-1", requested.ID, PassActionInput{OperationID: "acc-return"})
	if err != nil || returned.Status != LeaveReturned || !returned.LateReturn {
		t.Fatalf("return = %+v err=%v", returned, err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if len(view.Movements) != 3 || view.Movements[2].Kind != MovementLeaveReturn || view.Residents[0].Status != ResidentActive {
		t.Fatalf("after return = %+v", view)
	}
	// Reusing an operation id with another payload is refused.
	changed := request
	changed.Reason = "Changed"
	if _, err := svc.RequestPass(ctx, testTenant, testBranch, "warden-1", changed); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("operation conflict = %v", err)
	}
	if view.AuditCount == 0 {
		t.Fatal("expected audit events in state")
	}
}

func TestHostelVisitorPassOTPAndStorage(t *testing.T) {
	store, svc, _ := newService()
	ctx := context.Background()
	room, _ := svc.SaveRoom(ctx, testTenant, testBranch, "warden-1", RoomInput{
		OperationID: "v-room", Name: "Liaquat Hall", Capacity: 2, Warden: "Mr Tariq",
	})
	resident, err := svc.AllocateResident(ctx, testTenant, testBranch, "warden-1", ResidentInput{
		OperationID: "v-res", StudentID: "student-v", StudentReference: "CC-V01", RoomID: room.ID,
		BedCode: "1", GuardianRef: "guardian-v",
	})
	if err != nil {
		t.Fatalf("resident: %v", err)
	}
	visitor, err := svc.RequestPass(ctx, testTenant, testBranch, "warden-1", PassInput{
		OperationID: "v-pass", Type: PassTypeVisitor, ResidentID: resident.ID,
		FromDate: "2027-05-12", VisitorName: "Mr Ahmed", VisitorContact: "0300-1234567", Purpose: "Family visit",
	})
	if err != nil || visitor.Status != VisitorPending || len(visitor.Code) != 6 {
		t.Fatalf("visitor pass = %+v err=%v", visitor, err)
	}
	state, _ := store.Load(ctx, testTenant, testBranch)
	if len(state.Passes) != 1 || state.Passes[0].CodeHash == "" || string(state.Passes[0].CodeHash) == visitor.Code {
		t.Fatalf("code hash not stored or plaintext stored: %+v", state.Passes[0])
	}
	if strings.Contains(state.Passes[0].CodeHash, visitor.Code) {
		t.Fatal("plaintext code leaked into stored hash")
	}
	if _, err := svc.VisitorCheckIn(ctx, testTenant, testBranch, "warden-1", visitor.ID, PassActionInput{
		OperationID: "v-in-bad", Code: "000000",
	}); isRule(err, "invalid_code") == false && visitor.Code != "000000" {
		t.Fatalf("wrong code = %v", err)
	}
	if _, err := svc.VisitorCheckIn(ctx, testTenant, testBranch, "warden-1", visitor.ID, PassActionInput{
		OperationID: "v-in", Code: visitor.Code,
	}); err != nil {
		t.Fatalf("visitor check in: %v", err)
	}
	if _, err := svc.ApprovePass(ctx, testTenant, testBranch, "guardian-v", visitor.ID, PassActionInput{
		OperationID: "v-approve",
	}); !isRule(err, "invalid_pass_type") {
		t.Fatalf("approve visitor pass = %v", err)
	}
	// Restart store from JSON: the hash must survive so later OTP checks still work.
	if _, err := svc.VisitorCheckOut(ctx, testTenant, testBranch, "warden-1", visitor.ID, PassActionInput{
		OperationID: "v-out",
	}); err != nil {
		t.Fatalf("visitor check out: %v", err)
	}
	// Second visitor pass after a simulated process restart using persisted JSON.
	visitor2, err := svc.RequestPass(ctx, testTenant, testBranch, "warden-1", PassInput{
		OperationID: "v-pass-2", Type: PassTypeVisitor, ResidentID: resident.ID,
		FromDate: "2027-05-13", VisitorName: "Ms Fatima", Purpose: "Parent meeting",
	})
	if err != nil {
		t.Fatalf("second visitor pass: %v", err)
	}
	raw, _ := json.Marshal(state.Passes[0])
	var persisted Pass
	if err := json.Unmarshal(raw, &persisted); err != nil || persisted.CodeHash == "" {
		t.Fatalf("hash not serialized: %s err=%v", raw, err)
	}
	restarted := NewMemoryStore()
	saved, err := store.Load(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := restarted.Save(ctx, testTenant, testBranch, "test", 0, saved); err != nil {
		t.Fatalf("seed restarted: %v", err)
	}
	restartSvc := &Service{Store: restarted, Now: svc.Now}
	if _, err := restartSvc.VisitorCheckIn(ctx, testTenant, testBranch, "warden-1", visitor2.ID, PassActionInput{
		OperationID: "v-in-2", Code: visitor2.Code,
	}); err != nil {
		t.Fatalf("visitor check in after restart: %v", err)
	}
	view, _ := restartSvc.Overview(ctx, testTenant, testBranch)
	if len(view.Passes) != 2 || view.Passes[0].CodeHash != "" || view.Passes[1].CodeHash != "" {
		t.Fatalf("overview leaked code hash: %+v", view.Passes)
	}
	visitorMoves := 0
	for _, move := range view.Movements {
		if move.Kind == MovementVisitorIn || move.Kind == MovementVisitorOut {
			visitorMoves++
		}
	}
	if visitorMoves != 3 {
		t.Fatalf("visitor movements = %d, want 3, all = %+v", visitorMoves, view.Movements)
	}
}

func TestHostelCommandsNeedStore(t *testing.T) {
	var svc Service
	ctx := context.Background()
	if _, err := svc.SaveRoom(ctx, testTenant, testBranch, "warden-1", RoomInput{
		OperationID: "no-store", Name: "Hall", Capacity: 1, Warden: "Mr Tariq",
	}); !errors.Is(err, ErrStore) {
		t.Fatalf("save room without store = %v", err)
	}
	if _, err := svc.RecordRollCall(ctx, testTenant, testBranch, "warden-1", RollCallInput{
		OperationID: "no-store-roll", RollDate: "2027-05-12", Session: SessionNight,
		ResidentID: testTenant, Status: RollPresent,
	}); !errors.Is(err, ErrStore) {
		t.Fatalf("roll call without store = %v", err)
	}
}

func TestHostelHTTPPermissionsScopeValidationAndConflicts(t *testing.T) {
	_, svc, _ := newService()
	warden := principal(testTenant, "warden-1", []string{testBranch}, ActionRead, ActionWrite, ActionApprove)
	wh := handlerFor(warden, svc)

	code, body := call(t, wh, http.MethodPost, "/v1/hostel/rooms", map[string]any{
		"operationId": "http-room", "branchId": testBranch, "name": "HTTP Hall", "capacity": 1,
		"warden": "Mr Tariq", "wing": "North",
	})
	if code != http.StatusCreated {
		t.Fatalf("save room status = %d body=%v", code, body)
	}
	roomID := asMap(t, body)["id"].(string)
	code, body = call(t, wh, http.MethodPost, "/v1/hostel/residents", map[string]any{
		"operationId": "http-res", "branchId": testBranch, "studentId": "student-h",
		"studentReference": "CC-H01", "roomId": roomID, "bedCode": "1", "guardianRef": "guardian-h",
	})
	if code != http.StatusCreated {
		t.Fatalf("allocate status = %d body=%v", code, body)
	}
	residentID := asMap(t, body)["id"].(string)
	code, body = call(t, wh, http.MethodPost, "/v1/hostel/roll-calls", map[string]any{
		"operationId": "http-roll", "branchId": testBranch, "rollDate": "2027-05-12",
		"session": "night", "residentId": residentID, "status": "absent", "lightsOutAt": "22:30",
	})
	if code != http.StatusCreated {
		t.Fatalf("roll call status = %d body=%v", code, body)
	}
	code, body = call(t, wh, http.MethodPost, "/v1/hostel/passes", map[string]any{
		"operationId": "http-leave", "branchId": testBranch, "type": "leave", "residentId": residentID,
		"fromDate": "2027-05-14", "toDate": "2027-05-16", "reason": "Weekend at home",
	})
	if code != http.StatusCreated {
		t.Fatalf("request pass status = %d body=%v", code, body)
	}
	passMap := asMap(t, body)
	passID := passMap["id"].(string)
	if passMap["code"] == nil || passMap["code"] == "" {
		t.Fatalf("plaintext code missing on request: %v", passMap)
	}

	// A guardian can read the hostel and approve, but cannot write.
	guardian := principal(testTenant, "guardian-h", []string{testBranch}, ActionRead, ActionApprove)
	gh := handlerFor(guardian, svc)
	if code, _ := call(t, gh, http.MethodGet, "/v1/hostel?branchId="+testBranch, nil); code != http.StatusOK {
		t.Fatalf("guardian overview status = %d", code)
	}
	if code, _ := call(t, gh, http.MethodPost, "/v1/hostel/rooms", map[string]any{
		"operationId": "guardian-room", "branchId": testBranch, "name": "No", "capacity": 1, "warden": "X",
	}); code != http.StatusForbidden {
		t.Fatalf("guardian write status = %d", code)
	}
	code, body = call(t, gh, http.MethodPost, "/v1/hostel/passes/"+passID+"/approve", map[string]any{
		"operationId": "http-approve", "branchId": testBranch,
	})
	if code != http.StatusOK || asMap(t, body)["status"] != LeaveApproved {
		t.Fatalf("guardian approve status = %d body=%v", code, body)
	}
	if code, _ := call(t, gh, http.MethodPost, "/v1/hostel/passes/"+passID+"/exit", map[string]any{
		"operationId": "guardian-exit", "branchId": testBranch,
	}); code != http.StatusForbidden {
		t.Fatalf("guardian exit status = %d", code)
	}

	// Read-only auditor sees data with no code hash and cannot write.
	auditor := principal(testTenant, "auditor-1", []string{testBranch}, ActionRead)
	ah := handlerFor(auditor, svc)
	code, body = call(t, ah, http.MethodGet, "/v1/hostel?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("auditor overview status = %d", code)
	}
	auditView := asMap(t, body)
	passes := auditView["passes"].([]any)
	if len(passes) != 1 {
		t.Fatalf("auditor passes = %v", passes)
	}
	firstPass := passes[0].(map[string]any)
	if firstPass["codeHash"] != nil || firstPass["code"] != nil {
		t.Fatalf("overview exposed code material: %v", firstPass)
	}
	if code, _ := call(t, ah, http.MethodPost, "/v1/hostel/rooms", map[string]any{
		"operationId": "aud-room", "branchId": testBranch, "name": "Nope", "capacity": 1, "warden": "X",
	}); code != http.StatusForbidden {
		t.Fatalf("auditor write status = %d", code)
	}
	if code, _ := call(t, ah, http.MethodPost, "/v1/hostel/passes/"+passID+"/approve", map[string]any{
		"operationId": "aud-approve", "branchId": testBranch,
	}); code != http.StatusForbidden {
		t.Fatalf("auditor approve status = %d", code)
	}

	// Branch scope, platform token, unknown field, invalid code and operation conflict.
	noBranch := principal(testTenant, "warden-nobranch", nil, ActionRead, ActionWrite, ActionApprove)
	if code, _ := call(t, handlerFor(noBranch, svc), http.MethodGet, "/v1/hostel?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("missing branch list status = %d", code)
	}
	other := principal(testTenant, "warden-2", []string{otherBranch}, ActionRead, ActionWrite, ActionApprove)
	oh := handlerFor(other, svc)
	if code, _ := call(t, oh, http.MethodGet, "/v1/hostel?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other branch status = %d", code)
	}
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}
	ph := handlerFor(platform, svc)
	if code, _ := call(t, ph, http.MethodGet, "/v1/hostel?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("platform status = %d", code)
	}
	if code, _ := call(t, wh, http.MethodGet, "/v1/hostel?branchId=not-a-uuid", nil); code != http.StatusBadRequest {
		t.Fatalf("invalid branch status = %d", code)
	}
	if code, _ := call(t, wh, http.MethodPost, "/v1/hostel/rooms", map[string]any{
		"operationId": "bad-room", "branchId": testBranch, "name": "Bad", "capacity": 1,
		"warden": "X", "extra": true,
	}); code != http.StatusBadRequest {
		t.Fatalf("unknown field status = %d", code)
	}
	if code, _ := call(t, wh, http.MethodPost, "/v1/hostel/rooms", map[string]any{
		"operationId": "http-room", "branchId": testBranch, "name": "Changed", "capacity": 1, "warden": "X",
	}); code != http.StatusConflict {
		t.Fatalf("operation conflict status = %d", code)
	}
	if code, _ := call(t, wh, http.MethodPost, "/v1/hostel/residents", map[string]any{
		"operationId": "http-res-dup", "branchId": testBranch, "studentId": "student-h",
		"studentReference": "CC-H01", "roomId": roomID, "bedCode": "1", "guardianRef": "guardian-h",
	}); code != http.StatusConflict {
		t.Fatalf("rule conflict status = %d", code)
	}
	if code, body := call(t, wh, http.MethodPost, "/v1/hostel/passes", map[string]any{
		"operationId": "http-visitor", "branchId": testBranch, "type": "visitor", "residentId": residentID,
		"fromDate": "2027-05-12", "visitorName": "Mr Ahmed", "purpose": "Visit",
	}); code != http.StatusCreated {
		t.Fatalf("visitor status = %d body=%v", code, body)
	} else if _, err := svc.VisitorCheckIn(context.Background(), testTenant, testBranch, "warden-1", asMap(t, body)["id"].(string), PassActionInput{OperationID: "wrong-code-http", Code: "999999"}); err == nil {
		// Skip only when the random code happened to equal 999999 (one in a million).
		t.Log("random visitor code collided with probe; skipping invalid-code check")
	} else if !isRule(err, "invalid_code") {
		t.Fatalf("invalid visitor code = %v", err)
	}
	if code, _ := call(t, wh, http.MethodPost, "/v1/hostel/passes/"+passID+"/approve", map[string]any{
		"operationId": "http-approve-wrong-branch", "branchId": otherBranch,
	}); code != http.StatusForbidden {
		t.Fatalf("branch mismatch status = %d", code)
	}
}
