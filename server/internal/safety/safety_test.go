package safety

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
	allSections = "incidents,protection,counselling,health"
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

func isRule(err error, code string) bool {
	var ruleErr *RuleError
	return errors.As(err, &ruleErr) && ruleErr.Code == code
}

func fullSections() Sections {
	return Sections{Incidents: true, Protection: true, Counselling: true, Health: true}
}

func TestSafetyIncidentsProtectionCounsellingAndHealth(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	actor := "wellbeing-1"

	// Incidents: create, replay, follow-up with a minimal parent notice, validation.
	incidentInput := IncidentInput{
		OperationID: "inc-1", Kind: "injury", Severity: "medium", Title: "Playground fall",
		Description: "Student scraped a knee during break.", StudentID: "s-1", Location: "Field",
	}
	incident, err := svc.RecordIncident(ctx, testTenant, testBranch, actor, incidentInput)
	if err != nil || incident.ID == "" || incident.Status != IncidentStatusOpen {
		t.Fatalf("incident = %+v err=%v", incident, err)
	}
	replayed, err := svc.RecordIncident(ctx, testTenant, testBranch, actor, incidentInput)
	if err != nil || replayed.ID != incident.ID {
		t.Fatalf("incident replay = %+v err=%v", replayed, err)
	}
	if _, err := svc.RecordIncident(ctx, testTenant, testBranch, actor, IncidentInput{
		OperationID: "inc-bad", Kind: "injury", Severity: "huge", Title: "Bad", Description: "Bad",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad severity = %v", err)
	}
	followInput := FollowUpInput{OperationID: "inc-f1", Note: "Guardian called.", Status: IncidentStatusFollowUp, ParentNotice: true}
	updated, err := svc.AddIncidentFollowUp(ctx, testTenant, testBranch, actor, incident.ID, followInput)
	if err != nil || !updated.ParentNotified || len(updated.FollowUps) != 1 || updated.Status != IncidentStatusFollowUp {
		t.Fatalf("follow-up = %+v err=%v", updated, err)
	}
	if updated.FollowUps[0].Message != "An incident record needs your attention. Please contact the school office." {
		t.Fatalf("parent notice message = %q", updated.FollowUps[0].Message)
	}
	again, err := svc.AddIncidentFollowUp(ctx, testTenant, testBranch, actor, incident.ID, followInput)
	if err != nil || len(again.FollowUps) != 1 {
		t.Fatalf("follow-up replay = %+v err=%v", again, err)
	}
	if _, err := svc.AddIncidentFollowUp(ctx, testTenant, testBranch, actor, "missing", FollowUpInput{
		OperationID: "inc-f2", Note: "No case",
	}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing incident follow-up = %v", err)
	}

	// Child protection: named lead, mandatory report step before close, evidence.
	if _, err := svc.OpenProtectionCase(ctx, testTenant, testBranch, actor, ProtectionInput{
		OperationID: "pc-bad", StudentID: "s-2", Concern: "Concern", Severity: "high",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("case without safeguarding lead = %v", err)
	}
	caseInput := ProtectionInput{
		OperationID: "pc-1", StudentID: "s-2", Concern: "Repeated unexplained bruises", Severity: "high", SafeguardingLead: "Ms Safeguard",
	}
	pc, err := svc.OpenProtectionCase(ctx, testTenant, testBranch, actor, caseInput)
	if err != nil || pc.Status != CaseStatusOpen || pc.SafeguardingLead != "Ms Safeguard" {
		t.Fatalf("case = %+v err=%v", pc, err)
	}
	if replayedCase, err := svc.OpenProtectionCase(ctx, testTenant, testBranch, actor, caseInput); err != nil || replayedCase.ID != pc.ID {
		t.Fatalf("case replay = %+v err=%v", replayedCase, err)
	}
	if _, err := svc.AddProtectionStep(ctx, testTenant, testBranch, actor, pc.ID, ProtectionStepInput{
		OperationID: "pc-close-early", Kind: "close", Note: "Closing",
	}); !isRule(err, "mandatory_report_required") {
		t.Fatalf("close before report = %v", err)
	}
	if _, err := svc.AddProtectionStep(ctx, testTenant, testBranch, actor, pc.ID, ProtectionStepInput{
		OperationID: "pc-report", Kind: "report", Note: "Reported to child protection authority.",
	}); err != nil {
		t.Fatalf("report step: %v", err)
	}
	withEvidence, err := svc.AddProtectionStep(ctx, testTenant, testBranch, actor, pc.ID, ProtectionStepInput{
		OperationID: "pc-evidence", Kind: "evidence", Title: "Photo record", Note: "Stored in evidence vault.",
	})
	if err != nil || len(withEvidence.Evidence) != 1 || withEvidence.Status != CaseStatusReported {
		t.Fatalf("evidence = %+v err=%v", withEvidence, err)
	}
	closed, err := svc.AddProtectionStep(ctx, testTenant, testBranch, actor, pc.ID, ProtectionStepInput{
		OperationID: "pc-close", Kind: "close", Note: "Authority accepted the report.",
	})
	if err != nil || closed.Status != CaseStatusClosed {
		t.Fatalf("close = %+v err=%v", closed, err)
	}
	againCase, err := svc.AddProtectionStep(ctx, testTenant, testBranch, actor, pc.ID, ProtectionStepInput{
		OperationID: "pc-evidence", Kind: "evidence", Title: "Photo record", Note: "Stored in evidence vault.",
	})
	if err != nil || len(againCase.Evidence) != 1 {
		t.Fatalf("step replay = %+v err=%v", againCase, err)
	}

	// Counselling: append-only confidential sessions.
	sessionInput := CounsellingInput{
		OperationID: "cs-1", StudentID: "s-3", SessionAt: "2027-03-10", Notes: "Discussed exam stress.",
		RiskLevel: "medium", Referral: "Follow-up in two weeks",
	}
	session, err := svc.RecordCounsellingSession(ctx, testTenant, testBranch, actor, sessionInput)
	if err != nil || session.Counsellor != actor {
		t.Fatalf("session = %+v err=%v", session, err)
	}
	if replayedSession, err := svc.RecordCounsellingSession(ctx, testTenant, testBranch, actor, sessionInput); err != nil || replayedSession.ID != session.ID {
		t.Fatalf("session replay = %+v err=%v", replayedSession, err)
	}
	if _, err := svc.RecordCounsellingSession(ctx, testTenant, testBranch, actor, CounsellingInput{
		OperationID: "cs-bad", StudentID: "s-3", SessionAt: "2027-03-10", Notes: "Note", RiskLevel: "extreme",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad risk = %v", err)
	}

	// Health room: consent gates visits, medication, reminders, cards; withdrawal stops access.
	if _, err := svc.RecordHealthVisit(ctx, testTenant, testBranch, actor, HealthVisitInput{
		OperationID: "hv-noconsent", StudentID: "s-4", Complaint: "Headache", Care: "Rest",
	}); !isRule(err, "consent_required") {
		t.Fatalf("visit without consent = %v", err)
	}
	consent, err := svc.RecordHealthConsent(ctx, testTenant, testBranch, actor, ConsentInput{
		OperationID: "hc-1", StudentID: "s-4", GuardianID: "g-4", Granted: true, Note: "Signed form",
	})
	if err != nil || !consent.Granted {
		t.Fatalf("consent = %+v err=%v", consent, err)
	}
	if replayedConsent, err := svc.RecordHealthConsent(ctx, testTenant, testBranch, actor, ConsentInput{
		OperationID: "hc-1", StudentID: "s-4", GuardianID: "g-4", Granted: true, Note: "Signed form",
	}); err != nil || replayedConsent.ID != consent.ID {
		t.Fatalf("consent replay = %+v err=%v", replayedConsent, err)
	}
	visit, err := svc.RecordHealthVisit(ctx, testTenant, testBranch, actor, HealthVisitInput{
		OperationID: "hv-1", StudentID: "s-4", Complaint: "Headache", Care: "Rest and water", GuardianNotified: true,
	})
	if err != nil || visit.ID == "" {
		t.Fatalf("health visit = %+v err=%v", visit, err)
	}
	med, err := svc.RecordMedication(ctx, testTenant, testBranch, actor, MedicationInput{
		OperationID: "hm-1", StudentID: "s-4", Medicine: "Paracetamol", Dose: "250 mg", GuardianNotified: true,
	})
	if err != nil || med.Medicine != "Paracetamol" {
		t.Fatalf("medication = %+v err=%v", med, err)
	}
	reminder, err := svc.AddHealthReminder(ctx, testTenant, testBranch, actor, ReminderInput{
		OperationID: "hr-1", StudentID: "s-4", Kind: "immunisation", Label: "Tetanus booster", DueAt: "2027-03-20",
	})
	if err != nil || reminder.ID == "" {
		t.Fatalf("reminder = %+v err=%v", reminder, err)
	}
	if _, err := svc.AddHealthReminder(ctx, testTenant, testBranch, actor, ReminderInput{
		OperationID: "hr-bad", StudentID: "s-4", Kind: "dental", Label: "Check", DueAt: "2027-03-20",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad reminder kind = %v", err)
	}
	card, err := svc.RecordEmergencyCard(ctx, testTenant, testBranch, actor, EmergencyCardInput{
		OperationID: "card-1", StudentID: "s-4", BloodGroup: "O+", Allergies: "Peanuts", EmergencyContact: "0300-0000000",
	})
	if err != nil || card.BloodGroup != "O+" {
		t.Fatalf("card = %+v err=%v", card, err)
	}
	outbreak, err := svc.FlagOutbreak(ctx, testTenant, testBranch, actor, OutbreakInput{
		OperationID: "ob-1", Condition: "Flu", Cases: 4, Note: "Grade 4",
	})
	if err != nil || outbreak.Cases != 4 {
		t.Fatalf("outbreak = %+v err=%v", outbreak, err)
	}

	view, err := svc.Overview(ctx, testTenant, testBranch, actor, fullSections())
	if err != nil || len(view.Incidents) != 1 || len(view.ProtectionCases) != 1 || len(view.Counselling) != 1 ||
		len(view.HealthVisits) != 1 || len(view.HealthCards) != 1 || view.AccessCount != 4 {
		t.Fatalf("overview = %+v err=%v", view, err)
	}
	// Withdraw consent: cards and records are no longer served, and new writes stop.
	if _, err := svc.RecordHealthConsent(ctx, testTenant, testBranch, actor, ConsentInput{
		OperationID: "hc-2", StudentID: "s-4", GuardianID: "g-4", Granted: false, Note: "Withdrawn",
	}); err != nil {
		t.Fatalf("withdraw consent: %v", err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch, actor, fullSections())
	if len(view.HealthCards) != 0 {
		t.Fatalf("card served after withdrawal: %+v", view.HealthCards)
	}
	if _, err := svc.RecordMedication(ctx, testTenant, testBranch, actor, MedicationInput{
		OperationID: "hm-2", StudentID: "s-4", Medicine: "Paracetamol", Dose: "250 mg",
	}); !isRule(err, "consent_required") {
		t.Fatalf("medication after withdrawal = %v", err)
	}

	// Section gating: incident-only reader gets no restricted sections and access is logged.
	incidentOnly, err := svc.Overview(ctx, testTenant, testBranch, "principal-1", Sections{Incidents: true})
	if err != nil || len(incidentOnly.Incidents) != 1 || len(incidentOnly.ProtectionCases) != 0 ||
		len(incidentOnly.Counselling) != 0 || len(incidentOnly.HealthVisits) != 0 || len(incidentOnly.HealthCards) != 0 {
		t.Fatalf("incident-only overview = %+v err=%v", incidentOnly, err)
	}
	state, _ := svc.Store.Load(ctx, testTenant, testBranch)
	last := state.AccessLog[len(state.AccessLog)-1]
	if last.Actor != "principal-1" || last.Section != "incidents" {
		t.Fatalf("access log = %+v", last)
	}
	if _, err := svc.Overview(ctx, testTenant, testBranch, "teacher-1", Sections{}); !isRule(err, "permission_denied") {
		t.Fatalf("no sections overview = %v", err)
	}
}

func TestSafetyHTTPPermissionsSectionStrippingScopeAndConflicts(t *testing.T) {
	_, svc, _ := newService()
	full := principal(testTenant, "wellbeing-1", []string{testBranch},
		ActionIncidentsRead, ActionIncidentsWrite, ActionProtectionRead, ActionProtectionWrite,
		ActionCounsellingRead, ActionCounsellingWrite, ActionHealthRead, ActionHealthWrite)
	fh := handlerFor(full, svc)
	code, body := call(t, fh, http.MethodPost, "/v1/safety/incidents", map[string]any{
		"branchId": testBranch, "operationId": "h-inc", "kind": "discipline", "severity": "low",
		"title": "Late to class", "description": "Arrived late twice.",
	})
	if code != http.StatusCreated {
		t.Fatalf("incident status = %d body=%v", code, body)
	}
	incidentID := asMap(t, body)["id"].(string)
	code, caseBody := call(t, fh, http.MethodPost, "/v1/safety/protection/cases", map[string]any{
		"branchId": testBranch, "operationId": "h-case", "studentId": "s-1", "concern": "Concern",
		"severity": "high", "safeguardingLead": "Ms Safeguard",
	})
	if code != http.StatusCreated {
		t.Fatalf("case status = %d body=%v", code, caseBody)
	}
	caseID := asMap(t, caseBody)["id"].(string)
	if code, _ := call(t, fh, http.MethodPost, "/v1/safety/counselling/sessions", map[string]any{
		"branchId": testBranch, "operationId": "h-cs", "studentId": "s-1", "sessionAt": "2027-03-10",
		"notes": "Confidential notes", "riskLevel": "low",
	}); code != http.StatusCreated {
		t.Fatalf("session status = %d", code)
	}
	// Health visit without consent is a rule conflict.
	if code, body := call(t, fh, http.MethodPost, "/v1/safety/health/visits", map[string]any{
		"branchId": testBranch, "operationId": "h-hv", "studentId": "s-2", "complaint": "Fever", "care": "Rest",
	}); code != http.StatusConflict || asMap(t, body)["code"] != "consent_required" {
		t.Fatalf("health visit without consent = %d body=%v", code, body)
	}
	if code, _ := call(t, fh, http.MethodPost, "/v1/safety/health/consent", map[string]any{
		"branchId": testBranch, "operationId": "h-hc", "studentId": "s-2", "guardianId": "g-2", "granted": true,
	}); code != http.StatusCreated {
		t.Fatalf("consent status = %d", code)
	}
	if code, _ := call(t, fh, http.MethodPost, "/v1/safety/health/visits", map[string]any{
		"branchId": testBranch, "operationId": "h-hv", "studentId": "s-2", "complaint": "Fever", "care": "Rest",
	}); code != http.StatusCreated {
		t.Fatalf("health visit status = %d", code)
	}
	// Replaying the same operation id with a different payload is a conflict.
	if code, body := call(t, fh, http.MethodPost, "/v1/safety/incidents", map[string]any{
		"branchId": testBranch, "operationId": "h-inc", "kind": "discipline", "severity": "low",
		"title": "Different title", "description": "Arrived late twice.",
	}); code != http.StatusConflict || asMap(t, body)["code"] != "operation_conflict" {
		t.Fatalf("op conflict = %d body=%v", code, body)
	}
	// Follow-up appends and parent notice stays minimal.
	if code, body := call(t, fh, http.MethodPost, "/v1/safety/incidents/"+incidentID+"/followups", map[string]any{
		"branchId": testBranch, "operationId": "h-fu", "note": "Called guardian.", "parentNotice": true,
	}); code != http.StatusOK || asMap(t, body)["parentNotified"] != true {
		t.Fatalf("follow-up = %d body=%v", code, body)
	}

	// Principal with only incidents.read gets incidents and no restricted sections.
	principalP := principal(testTenant, "principal-1", []string{testBranch}, ActionIncidentsRead)
	ph := handlerFor(principalP, svc)
	code, body = call(t, ph, http.MethodGet, "/v1/safety?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("principal overview = %d body=%v", code, body)
	}
	pv := asMap(t, body)
	if len(pv["incidents"].([]any)) != 1 || len(pv["protectionCases"].([]any)) != 0 ||
		len(pv["counsellingSessions"].([]any)) != 0 || len(pv["healthVisits"].([]any)) != 0 ||
		len(pv["healthCards"].([]any)) != 0 || len(pv["healthConsents"].([]any)) != 0 {
		t.Fatalf("principal overview leaked sections: %v", pv)
	}
	if code, _ := call(t, ph, http.MethodPost, "/v1/safety/protection/cases/"+caseID+"/steps", map[string]any{
		"branchId": testBranch, "operationId": "p-step", "kind": "report", "note": "Nope",
	}); code != http.StatusForbidden {
		t.Fatalf("principal protection write status = %d", code)
	}
	// Teacher holds no safety permission.
	teacher := principal(testTenant, "teacher-1", []string{testBranch})
	if code, _ := call(t, handlerFor(teacher, svc), http.MethodGet, "/v1/safety?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("teacher overview status = %d", code)
	}
	// Other branch is refused by the token branch scope.
	if code, _ := call(t, fh, http.MethodGet, "/v1/safety?branchId="+otherBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other branch overview status = %d", code)
	}
	// Other tenant reads its own empty branch state and never sees this tenant's records.
	other := principal("99999999-9999-9999-9999-999999999999", "wellbeing-1", []string{testBranch}, ActionIncidentsRead)
	code, body = call(t, handlerFor(other, svc), http.MethodGet, "/v1/safety?branchId="+testBranch, nil)
	if code != http.StatusOK || len(asMap(t, body)["incidents"].([]any)) != 0 {
		t.Fatalf("other tenant overview = %d body=%v", code, body)
	}
}
