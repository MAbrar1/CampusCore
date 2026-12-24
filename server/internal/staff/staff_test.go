package staff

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
	svc := &Service{Store: store, Now: func() time.Time { return now }, VaultKey: []byte("0123456789abcdef0123456789abcdef")}
	return store, svc, &now
}

func handlerFor(t *testing.T, p *httpx.Principal, svc *Service) http.Handler {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := &Server{Service: svc, log: log}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, log, fixedAuth{p}, 1<<20)
}

func unauthHandler(t *testing.T, svc *Service) http.Handler {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := &Server{Service: svc, log: log}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, log, nil, 1<<20)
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

func createProfile(t *testing.T, svc *Service, op, number string) Profile {
	t.Helper()
	profile, err := svc.SaveProfile(context.Background(), testTenant, testBranch, "hr-1", ProfileInput{
		OperationID: op, EmployeeNumber: number, LegalName: "Ayesha Malik",
		Department: "Science", Designation: "Teacher", EmploymentStatus: EmploymentActive,
	})
	if err != nil {
		t.Fatalf("create profile: %v", err)
	}
	return profile
}

func TestStaffProfilesDocumentsAndPermissions(t *testing.T) {
	store, svc, _ := newService()
	writer := principal(testTenant, "hr-1", []string{testBranch}, ActionRead, ActionWrite)
	reader := principal(testTenant, "auditor-1", []string{testBranch}, ActionRead)
	noPerm := principal(testTenant, "teacher-1", []string{testBranch})
	otherBranchUser := principal(testTenant, "hr-2", []string{otherBranch}, ActionRead, ActionWrite)
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}

	profileBody := map[string]any{
		"branchId": testBranch, "operationId": "p-1", "employeeNumber": "EMP-001",
		"legalName": "Ayesha Malik", "department": "Science", "designation": "Teacher",
		"employmentStatus": "active", "contractEndDate": "2027-04-09",
	}
	code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/staff/profiles", profileBody)
	if code != http.StatusOK {
		t.Fatalf("create profile status %d: %v", code, out)
	}
	profile := asMap(t, out)
	staffID := profile["id"].(string)
	if profile["legalName"] != "Ayesha Malik" {
		t.Fatalf("profile = %v", profile)
	}
	// Same operation replays; a changed payload is refused.
	if code, replay := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/staff/profiles", profileBody); code != http.StatusOK || asMap(t, replay)["id"] != staffID {
		t.Fatalf("profile replay status %d: %v", code, replay)
	}
	if code, _ := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/staff/profiles", map[string]any{
		"branchId": testBranch, "operationId": "p-1", "employeeNumber": "EMP-001",
		"legalName": "Changed Name", "department": "Science", "designation": "Teacher", "employmentStatus": "active",
	}); code != http.StatusConflict {
		t.Fatalf("profile op conflict status %d", code)
	}

	// Sensitive document content is encrypted and never returned.
	plain := "35202-1234567-8"
	code, docOut := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/staff/profiles/"+staffID+"/documents", map[string]any{
		"branchId": testBranch, "operationId": "doc-1", "kind": "cnic", "label": "CNIC copy", "plaintext": plain,
	})
	if code != http.StatusCreated {
		t.Fatalf("upload document status %d: %v", code, docOut)
	}
	rawDoc, _ := json.Marshal(docOut)
	if strings.Contains(string(rawDoc), plain) {
		t.Fatalf("document response leaked plaintext: %s", rawDoc)
	}
	state, err := store.Load(context.Background(), testTenant, testBranch)
	if err != nil || len(state.Documents) != 1 {
		t.Fatalf("stored documents = %+v err=%v", state.Documents, err)
	}
	if state.Documents[0].Ciphertext == "" || state.Documents[0].Ciphertext == plain {
		t.Fatalf("document is not encrypted: %+v", state.Documents[0])
	}
	if plainText, err := decryptContent(svc.VaultKey, state.Documents[0].Ciphertext, state.Documents[0].Nonce); err != nil || plainText != plain {
		t.Fatalf("decrypt = %q err=%v", plainText, err)
	}
	if code, docs := call(t, handlerFor(t, writer, svc), http.MethodGet, "/v1/staff/profiles/"+staffID+"/documents?branchId="+testBranch, nil); code != http.StatusOK || len(docs.([]any)) != 1 {
		t.Fatalf("hr documents status %d: %v", code, docs)
	}

	// A staff.read holder without staff.write sees the directory but no documents.
	code, overview := call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/staff?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("auditor overview status %d: %v", code, overview)
	}
	dir := asMap(t, overview)
	if _, leaked := dir["documents"]; leaked {
		t.Fatalf("auditor overview must not include documents: %v", dir)
	}
	if len(dir["profiles"].([]any)) != 1 {
		t.Fatalf("auditor profiles = %v", dir["profiles"])
	}
	if code, out := call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/staff/profiles/"+staffID+"/documents?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("auditor documents status %d: %v", code, out)
	}
	if code, _ := call(t, handlerFor(t, writer, svc), http.MethodGet, "/v1/staff/profiles/not-a-uuid/documents?branchId="+testBranch, nil); code != http.StatusBadRequest {
		t.Fatalf("invalid staff id documents status %d", code)
	}
	if code, _ := call(t, handlerFor(t, reader, svc), http.MethodPost, "/v1/staff/profiles", profileBody); code != http.StatusForbidden {
		t.Fatalf("auditor write status %d", code)
	}
	if code, _ := call(t, handlerFor(t, noPerm, svc), http.MethodGet, "/v1/staff?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("no permission status %d", code)
	}
	if code, _ := call(t, handlerFor(t, platform, svc), http.MethodGet, "/v1/staff?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("platform status %d", code)
	}
	if code, _ := call(t, handlerFor(t, otherBranchUser, svc), http.MethodGet, "/v1/staff?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other branch status %d", code)
	}
	if code, _ := call(t, unauthHandler(t, svc), http.MethodGet, "/v1/staff?branchId="+testBranch, nil); code != http.StatusUnauthorized {
		t.Fatalf("unauth status %d", code)
	}
	if code, _ := call(t, handlerFor(t, writer, svc), http.MethodGet, "/v1/staff?branchId=bad", nil); code != http.StatusBadRequest {
		t.Fatalf("bad branch status %d", code)
	}
}

func TestStaffAttendanceLeaveBalanceAndSubstitution(t *testing.T) {
	store, svc, now := newService()
	ctx := context.Background()
	profile := createProfile(t, svc, "p-1", "EMP-001")
	attendanceBody := AttendanceInput{
		OperationID: "att-1", StaffID: profile.ID, Date: "2027-03-10", Method: MethodQR, Status: AttendancePresent,
	}
	first, err := svc.RecordAttendance(ctx, testTenant, testBranch, "hr-1", attendanceBody)
	if err != nil || first.StaffID != profile.ID {
		t.Fatalf("attendance = %+v err=%v", first, err)
	}
	if replay, err := svc.RecordAttendance(ctx, testTenant, testBranch, "hr-1", attendanceBody); err != nil || replay.ID != first.ID {
		t.Fatalf("attendance replay = %+v err=%v", replay, err)
	}
	duplicate := attendanceBody
	duplicate.OperationID = "att-2"
	if _, err := svc.RecordAttendance(ctx, testTenant, testBranch, "hr-1", duplicate); err == nil {
		t.Fatal("duplicate day attendance accepted")
	} else {
		var rule *RuleError
		if !errors.As(err, &rule) || rule.Code != "duplicate_attendance" {
			t.Fatalf("duplicate attendance err = %v", err)
		}
	}
	geo := attendanceBody
	geo.OperationID, geo.StaffID, geo.Date, geo.Method = "att-geo", profile.ID, "2027-03-11", MethodGeofence
	if _, err := svc.RecordAttendance(ctx, testTenant, testBranch, "hr-1", geo); err == nil {
		t.Fatal("geofence without coordinates accepted")
	}
	geo.Latitude, geo.Longitude = 24.86, 67.01
	if _, err := svc.RecordAttendance(ctx, testTenant, testBranch, "hr-1", geo); err != nil {
		t.Fatalf("geofence attendance: %v", err)
	}

	leave, err := svc.CreateLeave(ctx, testTenant, testBranch, "hr-1", LeaveInput{
		OperationID: "leave-1", StaffID: profile.ID, LeaveType: LeaveCasual,
		FromDate: "2027-03-15", ToDate: "2027-03-16", Reason: "Family event",
	})
	if err != nil || leave.Days != 2 || leave.Status != StatusPending {
		t.Fatalf("leave = %+v err=%v", leave, err)
	}
	if _, err := svc.CreateLeave(ctx, testTenant, testBranch, "hr-1", LeaveInput{
		OperationID: "leave-overlap", StaffID: profile.ID, LeaveType: LeaveCasual,
		FromDate: "2027-03-16", ToDate: "2027-03-17", Reason: "Overlaps",
	}); err == nil {
		t.Fatal("overlapping leave accepted")
	} else {
		var rule *RuleError
		if !errors.As(err, &rule) || rule.Code != "leave_overlap" {
			t.Fatalf("overlap err = %v", err)
		}
	}
	approved, err := svc.DecideLeave(ctx, testTenant, testBranch, "hr-1", leave.ID, DecisionInput{
		OperationID: "leave-decide", Decision: "approve", Reason: "Approved",
	})
	if err != nil || approved.Status != StatusApproved || approved.DecidedAt == nil {
		t.Fatalf("approved = %+v err=%v", approved, err)
	}
	state, _ := store.Load(ctx, testTenant, testBranch)
	if len(state.Substitutions) != 2 {
		t.Fatalf("substitution queue = %+v, want 2 days", state.Substitutions)
	}
	overview, err := svc.Overview(ctx, testTenant, testBranch, false)
	if err != nil {
		t.Fatal(err)
	}
	var casual LeaveBalance
	for _, balance := range overview.Balances {
		if balance.StaffID == profile.ID && balance.LeaveType == LeaveCasual {
			casual = balance
		}
	}
	if casual.Entitlement != 12 || casual.Used != 2 || casual.Remaining != 10 {
		t.Fatalf("casual balance = %+v", casual)
	}
	if _, err := svc.DecideLeave(ctx, testTenant, testBranch, "hr-1", leave.ID, DecisionInput{
		OperationID: "leave-decide-2", Decision: "reject",
	}); err == nil {
		t.Fatal("decided leave changed again")
	}
	tooLong, err := svc.CreateLeave(ctx, testTenant, testBranch, "hr-1", LeaveInput{
		OperationID: "leave-long", StaffID: profile.ID, LeaveType: LeaveSick,
		FromDate: "2027-04-01", ToDate: "2027-04-20", Reason: "Too long",
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.DecideLeave(ctx, testTenant, testBranch, "hr-1", tooLong.ID, DecisionInput{
		OperationID: "leave-long-decide", Decision: "approve",
	}); err == nil {
		t.Fatal("leave beyond balance accepted")
	} else {
		var rule *RuleError
		if !errors.As(err, &rule) || rule.Code != "leave_balance" {
			t.Fatalf("leave balance err = %v", err)
		}
	}
	// Replay of the approval returns the same result without new substitutions.
	replay, err := svc.DecideLeave(ctx, testTenant, testBranch, "hr-1", leave.ID, DecisionInput{
		OperationID: "leave-decide", Decision: "approve", Reason: "Approved",
	})
	if err != nil || replay.ID != leave.ID {
		t.Fatalf("leave replay = %+v err=%v", replay, err)
	}
	state, _ = store.Load(ctx, testTenant, testBranch)
	if len(state.Substitutions) != 2 {
		t.Fatalf("substitution replay duplicated entries: %+v", state.Substitutions)
	}
	_ = now
}

func TestStaffSelfServiceRequests(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	profile := createProfile(t, svc, "p-1", "EMP-001")
	request, err := svc.CreateRequest(ctx, testTenant, testBranch, "hr-1", SelfServiceInput{
		OperationID: "req-1", StaffID: profile.ID, Kind: RequestSalary, Note: "For bank loan",
	})
	if err != nil || request.Status != StatusPending {
		t.Fatalf("request = %+v err=%v", request, err)
	}
	approved, err := svc.DecideRequest(ctx, testTenant, testBranch, "hr-1", request.ID, DecisionInput{
		OperationID: "req-decide", Decision: "approve", Reason: "Verified",
	})
	if err != nil || approved.Status != StatusApproved || !strings.Contains(approved.Template, profile.LegalName) {
		t.Fatalf("approved request = %+v err=%v", approved, err)
	}
	if _, err := svc.DecideRequest(ctx, testTenant, testBranch, "hr-1", request.ID, DecisionInput{
		OperationID: "req-decide-2", Decision: "reject",
	}); err == nil {
		t.Fatal("decided request changed again")
	}
}

func TestStaffContractExpiryAlertsOnce(t *testing.T) {
	store, svc, now := newService()
	ctx := context.Background()
	soon := createProfile(t, svc, "p-soon", "EMP-001")
	if _, err := svc.SaveProfile(ctx, testTenant, testBranch, "hr-1", ProfileInput{
		OperationID: "p-soon-update", StaffID: soon.ID, EmployeeNumber: "EMP-001",
		LegalName: "Ayesha Malik", Department: "Science", Designation: "Teacher",
		EmploymentStatus: EmploymentActive, ContractEndDate: addDays(dateOf(*now), 20),
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.SaveProfile(ctx, testTenant, testBranch, "hr-1", ProfileInput{
		OperationID: "p-later", EmployeeNumber: "EMP-002", LegalName: "Bilal Ahmed",
		Department: "Maths", Designation: "Teacher", EmploymentStatus: EmploymentActive,
		ContractEndDate: addDays(dateOf(*now), 90),
	}); err != nil {
		t.Fatal(err)
	}
	first, err := svc.RunContractAlerts(ctx, testTenant, testBranch, "hr-1", AlertRunInput{OperationID: "alert-1"})
	if err != nil || len(first) != 1 || first[0].StaffID != soon.ID || first[0].DaysLeft != 20 {
		t.Fatalf("alerts = %+v err=%v", first, err)
	}
	second, err := svc.RunContractAlerts(ctx, testTenant, testBranch, "hr-1", AlertRunInput{OperationID: "alert-2"})
	if err != nil || len(second) != 1 || second[0].StaffID != soon.ID {
		t.Fatalf("second alerts = %+v err=%v", second, err)
	}
	state, _ := store.Load(ctx, testTenant, testBranch)
	if len(state.ContractAlerts) != 1 {
		t.Fatalf("stored alerts = %+v", state.ContractAlerts)
	}
	audits := 0
	for _, event := range state.Audit {
		if event.Action == "staff.contract_expiry_alerted" {
			audits++
		}
	}
	if audits != 1 {
		t.Fatalf("contract alert audits = %d, want 1", audits)
	}
	// A contract that enters the 30-day window later stays out of an existing
	// operation replay, and a new operation alerts it once.
	later := createProfile(t, svc, "p-new", "EMP-003")
	if _, err := svc.SaveProfile(ctx, testTenant, testBranch, "hr-1", ProfileInput{
		OperationID: "p-new-update", StaffID: later.ID, EmployeeNumber: "EMP-003",
		LegalName: "Sana Khan", Department: "Arts", Designation: "Teacher",
		EmploymentStatus: EmploymentActive, ContractEndDate: addDays(dateOf(*now), 5),
	}); err != nil {
		t.Fatal(err)
	}
	replayed, err := svc.RunContractAlerts(ctx, testTenant, testBranch, "hr-1", AlertRunInput{OperationID: "alert-1"})
	if err != nil || len(replayed) != 1 || replayed[0].StaffID != soon.ID {
		t.Fatalf("replayed alerts = %+v err=%v", replayed, err)
	}
	state, _ = store.Load(ctx, testTenant, testBranch)
	if len(state.ContractAlerts) != 1 {
		t.Fatalf("replay created alerts: %+v", state.ContractAlerts)
	}
	third, err := svc.RunContractAlerts(ctx, testTenant, testBranch, "hr-1", AlertRunInput{OperationID: "alert-3"})
	if err != nil || len(third) != 2 {
		t.Fatalf("third alerts = %+v err=%v", third, err)
	}
	state, _ = store.Load(ctx, testTenant, testBranch)
	audits = 0
	for _, event := range state.Audit {
		if event.Action == "staff.contract_expiry_alerted" {
			audits++
		}
	}
	if len(state.ContractAlerts) != 2 || audits != 2 {
		t.Fatalf("final alerts = %d audits = %d", len(state.ContractAlerts), audits)
	}
}

func TestStaffValidationAndConflicts(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	empty, err := svc.Overview(ctx, testTenant, testBranch, false)
	if err != nil || empty.Balances == nil {
		t.Fatalf("empty overview balances = %#v err=%v", empty.Balances, err)
	}
	if err := validateScope("bad", testBranch); !errors.Is(err, ErrScope) {
		t.Fatalf("scope err = %v", err)
	}
	if _, err := svc.SaveProfile(ctx, testTenant, testBranch, "hr-1", ProfileInput{
		OperationID: "bad-status", EmployeeNumber: "EMP-9", LegalName: "Bad", EmploymentStatus: "unknown",
	}); err == nil {
		t.Fatal("unknown employment status accepted")
	}
	profile := createProfile(t, svc, "p-1", "EMP-001")
	if _, err := svc.SaveProfile(ctx, testTenant, testBranch, "hr-1", ProfileInput{
		OperationID: "p-dup", EmployeeNumber: "EMP-001", LegalName: "Other",
		Department: "Arts", Designation: "Teacher", EmploymentStatus: EmploymentActive,
	}); err == nil {
		t.Fatal("duplicate employee number accepted")
	}
	if _, err := svc.CreateLeave(ctx, testTenant, testBranch, "hr-1", LeaveInput{
		OperationID: "bad-leave", StaffID: profile.ID, LeaveType: "holiday", FromDate: "2027-03-10", ToDate: "2027-03-11",
	}); err == nil {
		t.Fatal("unknown leave type accepted")
	}
	if _, err := svc.CreateRequest(ctx, testTenant, testBranch, "hr-1", SelfServiceInput{
		OperationID: "bad-req", StaffID: profile.ID, Kind: "unknown",
	}); err == nil {
		t.Fatal("unknown request kind accepted")
	}
	if _, err := svc.SaveProfile(ctx, testTenant, testBranch, "hr-1", ProfileInput{
		OperationID: "p-1", EmployeeNumber: "EMP-001", LegalName: "Other",
		Department: "Arts", Designation: "Teacher", EmploymentStatus: EmploymentActive,
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("op conflict = %v", err)
	}
}
