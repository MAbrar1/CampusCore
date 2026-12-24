package exam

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

func call(t *testing.T, h http.Handler, method, path string, payload any) (int, map[string]any) {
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
	var out map[string]any
	if rec.Body.Len() > 0 && strings.Contains(rec.Header().Get("Content-Type"), "json") {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode %s %s: %v (%s)", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

type fakeStudents struct{ items []StudentCandidate }

func (f fakeStudents) Students(context.Context, string, string) ([]StudentCandidate, error) {
	return append([]StudentCandidate{}, f.items...), nil
}

func testService(t *testing.T) (*MemoryStore, *Service, *time.Time) {
	t.Helper()
	store := NewMemoryStore()
	now := time.Date(2027, 2, 8, 9, 0, 0, 0, time.UTC)
	svc := &Service{
		Store: store,
		Now:   func() time.Time { return now },
		Students: fakeStudents{items: []StudentCandidate{
			{ID: "s-1", DisplayName: "Ayesha", ClassLabel: "Grade 5-A", SectionLabel: "A"},
			{ID: "s-2", DisplayName: "Bilal", ClassLabel: "Grade 5-A", SectionLabel: "A"},
			{ID: "s-3", DisplayName: "Chand", ClassLabel: "Grade 6-B", SectionLabel: "B"},
			{ID: "s-4", DisplayName: "Danish", ClassLabel: "Grade 6-B", SectionLabel: "B"},
		}},
	}
	key, err := NewVaultKey("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
	if err != nil {
		t.Fatal(err)
	}
	svc.VaultKey = key
	return store, svc, &now
}

func paperInput(op, title string) PaperInput {
	return PaperInput{
		BranchID: testBranch, OperationID: op, Title: title, ClassLabel: "Grade 5-A",
		Subject: "Maths", ExamDate: "2027-03-01", StartTime: "09:00", EndTime: "11:00",
		MaxMarks: 100, Content: "Question 1: 2+2", UnlockFrom: "2027-03-01T08:50:00Z", UnlockUntil: "2027-03-01T11:10:00Z",
	}
}

func TestPaperVaultEncryptsTimeBoxesAndLogs(t *testing.T) {
	store, svc, now := testService(t)
	ctx := context.Background()
	paper, err := svc.SavePaper(ctx, testTenant, testBranch, "controller-1", paperInput("op-paper", "Mid Term Maths"))
	if err != nil {
		t.Fatalf("save paper: %v", err)
	}
	if paper.Status != paperDraft || !paper.HasContent || paper.Version != 1 {
		t.Fatalf("paper = %+v", paper)
	}
	state, _ := store.Load(ctx, testTenant, testBranch)
	if strings.Contains(string(examJSONBytes(state)), "Question 1: 2+2") {
		t.Fatal("paper content was stored in plaintext")
	}
	// Replay and operation conflict.
	replay, err := svc.SavePaper(ctx, testTenant, testBranch, "controller-1", paperInput("op-paper", "Mid Term Maths"))
	if err != nil || replay.ID != paper.ID || replay.Version != 1 {
		t.Fatalf("replay = %+v err=%v", replay, err)
	}
	changed := paperInput("op-paper", "Changed")
	if _, err := svc.SavePaper(ctx, testTenant, testBranch, "controller-1", changed); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("op conflict = %v", err)
	}
	// Unapproved cannot open.
	session, err := svc.SaveSession(ctx, testTenant, testBranch, "controller-1", SessionInput{
		OperationID: "op-session", Title: "Morning", PaperIDs: []string{paper.ID}, DevicePolicy: "No phones",
		ReleaseFrom: "2027-03-01T08:55:00Z", ReleaseUntil: "2027-03-01T11:15:00Z", Invigilators: []string{"inv-1"},
	})
	if err != nil {
		t.Fatalf("save session: %v", err)
	}
	if _, err := svc.ReleaseSession(ctx, testTenant, testBranch, "controller-1", session.ID, SessionActionInput{OperationID: "op-release-early", Reason: "Exam"}); err == nil {
		t.Fatal("released session with draft paper")
	}
	if _, err := svc.ApprovePaper(ctx, testTenant, testBranch, "controller-1", paper.ID, PaperActionInput{OperationID: "op-approve", Reason: "Checked"}); err != nil {
		t.Fatalf("approve: %v", err)
	}
	seating, err := svc.GenerateSeating(ctx, testTenant, testBranch, "controller-1", paper.ID, SeatingInput{
		OperationID: "op-seat", Rooms: []string{"Hall A", "Hall B"}, SeatsPerRoom: 2, Invigilators: []string{"inv-1", "inv-2"},
	})
	if err != nil {
		t.Fatalf("seating: %v", err)
	}
	// Accommodation routes student needs to a named room and carries to seat.
	if _, err := svc.SaveAccommodation(ctx, testTenant, testBranch, "controller-1", AccommodationInput{
		OperationID: "op-acc", StudentID: "s-1", ExtraTimeMinutes: 30, Reader: true, RoomNeeds: "Hall B", Reason: "Learning support plan",
	}); err != nil {
		t.Fatalf("accommodation: %v", err)
	}
	seating, err = svc.GenerateSeating(ctx, testTenant, testBranch, "controller-1", paper.ID, SeatingInput{
		OperationID: "op-seat-2", Rooms: []string{"Hall A", "Hall B"}, SeatsPerRoom: 2, Invigilators: []string{"inv-1", "inv-2"},
	})
	if err != nil {
		t.Fatalf("seating with accommodation: %v", err)
	}
	if len(seating.Seats) != 4 || len(seating.Roster) != 2 {
		t.Fatalf("seating = %+v", seating)
	}
	for _, seat := range seating.Seats {
		if seat.StudentID == "s-1" {
			if seat.Room != "Hall B" || seat.Accommodations.ExtraTimeMinutes != 30 || !seat.Accommodations.Reader {
				t.Fatalf("accommodation seat = %+v", seat)
			}
		}
	}
	// Same-class adjacency check in Hall A (s-2 and s-3/s-4 mix).
	if len(seating.Roster) != 2 || seating.Roster[0].InvigilatorID == seating.Roster[1].InvigilatorID {
		t.Fatalf("invigilator roster not balanced: %+v", seating.Roster)
	}
	if seating.Roster[0].InvigilatorID == "inv-1" && seating.Loads[0].Duties < 1 {
		t.Fatalf("loads = %+v", seating.Loads)
	}
	released, err := svc.ReleaseSession(ctx, testTenant, testBranch, "controller-1", session.ID, SessionActionInput{OperationID: "op-release", Reason: "Exam"})
	if err != nil || released.Status != sessionReleased || released.SnapshotHash == "" {
		t.Fatalf("release = %+v err=%v", released, err)
	}
	// Frozen paper cannot change, nor seating regenerate.
	if _, err := svc.SavePaper(ctx, testTenant, testBranch, "controller-1", PaperInput{
		OperationID: "op-edit-frozen", ID: paper.ID, Title: "Edited", ClassLabel: "Grade 5-A", Subject: "Maths",
		ExamDate: "2027-03-01", StartTime: "09:00", EndTime: "11:00", MaxMarks: 100, Content: "Leak",
	}); err == nil || !strings.Contains(err.Error(), "cannot be changed") {
		t.Fatalf("frozen edit err = %v", err)
	}
	if _, err := svc.GenerateSeating(ctx, testTenant, testBranch, "controller-1", paper.ID, SeatingInput{
		OperationID: "op-seat-frozen", Rooms: []string{"Hall A"}, SeatsPerRoom: 4, Invigilators: []string{"inv-1"},
	}); err == nil {
		t.Fatal("frozen seating regenerated")
	}
	// Wrong invigilator is denied and logged.
	*now = time.Date(2027, 3, 1, 9, 0, 0, 0, time.UTC)
	if _, err := svc.OpenSession(ctx, testTenant, testBranch, "outsider", session.ID, SessionActionInput{OperationID: "op-open-denied"}); err == nil {
		t.Fatal("outsider opened session")
	} else {
		var rule *RuleError
		if !errors.As(err, &rule) || rule.Code != "not_invigilator" {
			t.Fatalf("outsider err = %v", err)
		}
	}
	*now = time.Date(2027, 3, 1, 8, 52, 0, 0, time.UTC)
	if _, err := svc.OpenPaper(ctx, testTenant, testBranch, "inv-1", paper.ID, VaultOpenInput{OperationID: "op-vault-early", SessionID: session.ID}); err == nil {
		t.Fatal("paper opened before release window")
	} else {
		var rule *RuleError
		if !errors.As(err, &rule) || rule.Code != "release_window" {
			t.Fatalf("early vault err = %v", err)
		}
	}
	*now = time.Date(2027, 3, 1, 9, 5, 0, 0, time.UTC)
	opened, err := svc.OpenSession(ctx, testTenant, testBranch, "inv-1", session.ID, SessionActionInput{OperationID: "op-open-1"})
	if err != nil || len(opened.Papers) != 1 || len(opened.Seating) != 1 || opened.DevicePolicy != "No phones" {
		t.Fatalf("open session = %+v err=%v", opened, err)
	}
	vault, err := svc.OpenPaper(ctx, testTenant, testBranch, "inv-1", paper.ID, VaultOpenInput{OperationID: "op-vault-1", SessionID: session.ID, Reason: "Invigilation"})
	if err != nil {
		t.Fatalf("open paper: %v", err)
	}
	if vault.Content != "Question 1: 2+2" || vault.CopyID == "" || !strings.Contains(vault.Watermark, "staff=inv-1") {
		t.Fatalf("vault = %+v", vault)
	}
	logs, err := svc.AccessLogs(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	outcomes := map[string]int{}
	for _, log := range logs {
		outcomes[log.Outcome]++
		if log.Kind == "vault" && log.Outcome == "allowed" && log.CopyID == "" {
			t.Fatal("allowed vault log has no copy id")
		}
	}
	if outcomes["denied_unauthorized"] != 1 || outcomes["denied_early"] < 1 || outcomes["allowed"] != 2 {
		t.Fatalf("access log outcomes = %v logs=%+v", outcomes, logs)
	}
	ev, err := svc.EvidenceLog(ctx, testTenant, testBranch)
	if err != nil || !ev.Valid || len(ev.Items) < 3 {
		t.Fatalf("evidence = %+v err=%v", ev, err)
	}
	// Tampering is detected.
	state, _ = store.Load(ctx, testTenant, testBranch)
	state.Evidence[1].Reason = "tampered"
	if ok, broken := VerifyEvidence(state.Evidence); ok || broken != 1 {
		t.Fatalf("tamper verify = %v %d", ok, broken)
	}
}

func TestSeatingAvoidsSameClassAdjacency(t *testing.T) {
	students := []StudentCandidate{
		{ID: "a1", DisplayName: "A1", ClassLabel: "A", SectionLabel: "1"},
		{ID: "a2", DisplayName: "A2", ClassLabel: "A", SectionLabel: "1"},
		{ID: "b1", DisplayName: "B1", ClassLabel: "B", SectionLabel: "1"},
		{ID: "b2", DisplayName: "B2", ClassLabel: "B", SectionLabel: "1"},
		{ID: "a3", DisplayName: "A3", ClassLabel: "A", SectionLabel: "1"},
		{ID: "b3", DisplayName: "B3", ClassLabel: "B", SectionLabel: "1"},
	}
	plan, err := buildSeatingPlan("plan", "paper", []string{"R1"}, 6, []string{"inv"}, students, map[string]Accommodation{}, nil, "actor", time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	cols := 3
	for i := 1; i < len(plan.Seats); i++ {
		if plan.Seats[i].ClassLabel == plan.Seats[i-1].ClassLabel {
			t.Fatalf("adjacent same class horizontally at seat %d: %+v", i+1, plan.Seats)
		}
		if i >= cols && plan.Seats[i].ClassLabel == plan.Seats[i-cols].ClassLabel {
			t.Fatalf("adjacent same class vertically at seat %d: %+v", i+1, plan.Seats)
		}
	}
}

func TestPolicyPreviewApplyAndApprovalLog(t *testing.T) {
	_, svc, _ := testService(t)
	ctx := context.Background()
	policy, err := svc.SavePolicy(ctx, testTenant, testBranch, "controller-1", PolicyInput{
		OperationID: "op-policy", Policy: GracePolicy{
			GlobalCapX100: 200, ModerationDeltaX100: 0, DifferenceThresholdX100: 500,
			SubjectCapsX100: map[string]int{"Maths": 500}, SubjectDeltasX100: map[string]int{"Maths": 100},
		},
	})
	if err != nil || policy.SubjectCapsX100["Maths"] != 500 {
		t.Fatalf("policy = %+v err=%v", policy, err)
	}
	entries := []MarkEntry{{StudentID: "s-1", Subject: "Maths", MarksX100: 8000, MaxMarksX100: 10000}}
	preview, err := svc.PreviewPolicy(ctx, testTenant, testBranch, PolicyPreviewInput{Entries: entries})
	if err != nil || len(preview.Entries) != 1 || preview.Entries[0].AfterX100 != 8600 || preview.AppliedCount != 1 {
		t.Fatalf("preview = %+v err=%v", preview, err)
	}
	applied, err := svc.ApplyPolicy(ctx, testTenant, testBranch, "controller-1", PolicyApplyInput{
		OperationID: "op-apply", Reason: "Board approved", Entries: entries,
	})
	if err != nil || applied.ID == "" || applied.Preview.TotalBeforeX100 != 8000 || applied.Preview.TotalAfterX100 != 8600 {
		t.Fatalf("applied = %+v err=%v", applied, err)
	}
	replay, err := svc.ApplyPolicy(ctx, testTenant, testBranch, "controller-1", PolicyApplyInput{
		OperationID: "op-apply", Reason: "Board approved", Entries: entries,
	})
	if err != nil || replay.ID != applied.ID {
		t.Fatalf("replay = %+v err=%v", replay, err)
	}
	if _, err := svc.ApplyPolicy(ctx, testTenant, testBranch, "controller-1", PolicyApplyInput{
		OperationID: "op-apply-no-reason", Reason: "", Entries: entries,
	}); err == nil {
		t.Fatal("policy applied without reason")
	}
	overview, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil || len(overview.MarkChanges) != 1 || overview.MarkChanges[0].BeforeX100 != 8000 || overview.MarkChanges[0].AfterX100 != 8600 {
		t.Fatalf("overview = %+v err=%v", overview, err)
	}
	// Clamp at max.
	entries[0].MarksX100 = 9900
	clamped, err := svc.PreviewPolicy(ctx, testTenant, testBranch, PolicyPreviewInput{Entries: entries})
	if err != nil || clamped.Entries[0].AfterX100 != 10000 {
		t.Fatalf("clamped = %+v err=%v", clamped, err)
	}
}

func TestDoubleBlindModerationRecheckAndMarkAudit(t *testing.T) {
	_, svc, _ := testService(t)
	ctx := context.Background()
	paper, err := svc.SavePaper(ctx, testTenant, testBranch, "controller-1", paperInput("op-paper-mod", "Moderation Paper"))
	if err != nil {
		t.Fatal(err)
	}
	first, err := svc.SaveModerationMark(ctx, testTenant, testBranch, "marker-1", ModerationMarkInput{
		OperationID: "op-m1", PaperID: paper.ID, StudentID: "s-1", MarkerID: "marker-1", MarksX100: 7000, MaxMarksX100: 10000, HideNames: true,
	})
	if err != nil || first.Status != "first_marked" || first.StudentID != "" || first.CandidateCode == "" {
		t.Fatalf("first = %+v err=%v", first, err)
	}
	if _, err := svc.SaveModerationMark(ctx, testTenant, testBranch, "marker-1", ModerationMarkInput{
		OperationID: "op-same", PaperID: paper.ID, StudentID: "s-1", MarkerID: "marker-1", MarksX100: 7100, MaxMarksX100: 10000,
	}); err == nil {
		t.Fatal("same marker allowed as second marker")
	}
	second, err := svc.SaveModerationMark(ctx, testTenant, testBranch, "marker-2", ModerationMarkInput{
		OperationID: "op-m2", PaperID: paper.ID, StudentID: "s-1", MarkerID: "marker-2", MarksX100: 6200, MaxMarksX100: 10000, HideNames: true,
	})
	if err != nil || !second.Flagged || second.Status != "flagged" || second.DifferenceX100 != 800 || second.SecondMarkerID != "marker-2" || second.StudentID != "" {
		t.Fatalf("second = %+v err=%v", second, err)
	}
	resolved, err := svc.ResolveModerationCase(ctx, testTenant, testBranch, "controller-1", second.ID, ResolveCaseInput{
		OperationID: "op-resolve", FinalMarksX100: 6600, Reason: "Script re-marked",
	})
	if err != nil || resolved.Status != "resolved" || resolved.FinalMarksX100 != 6600 || resolved.ResolvedBy != "controller-1" {
		t.Fatalf("resolved = %+v err=%v", resolved, err)
	}
	if _, err := svc.ResolveModerationCase(ctx, testTenant, testBranch, "controller-1", second.ID, ResolveCaseInput{
		OperationID: "op-resolve-2", FinalMarksX100: 6600, Reason: "Again",
	}); err == nil {
		t.Fatal("resolved case changed twice")
	}
	// Parent recheck with fee, approve, mark-change audit.
	recheck, err := svc.RequestRecheck(ctx, testTenant, testBranch, "front-desk", RecheckInput{
		OperationID: "op-recheck", StudentID: "s-1", PaperID: paper.ID, Reason: "Totals not added", FeeMinor: 50000,
	})
	if err != nil || recheck.Status != "requested" || recheck.FeeMinor != 50000 || recheck.OriginalMarksX100 != 6600 {
		t.Fatalf("recheck = %+v err=%v", recheck, err)
	}
	decided, err := svc.DecideRecheck(ctx, testTenant, testBranch, "controller-1", recheck.ID, RecheckDecisionInput{
		OperationID: "op-decide", Decision: "approve", RevisedMarksX100: 6800, Reason: "Two marks missed",
	})
	if err != nil || decided.Status != "completed" || decided.RevisedMarksX100 != 6800 || decided.DecidedBy != "controller-1" {
		t.Fatalf("decided = %+v err=%v", decided, err)
	}
	if _, err := svc.DecideRecheck(ctx, testTenant, testBranch, "controller-1", recheck.ID, RecheckDecisionInput{
		OperationID: "op-decide-2", Decision: "reject", Reason: "Again",
	}); err == nil {
		t.Fatal("recheck decided twice")
	}
	overview, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	// 1 moderation change (7000 -> 6600) + 1 recheck change (6600 -> 6800).
	if len(overview.MarkChanges) != 2 || overview.MarkChanges[0].AfterX100 != 6600 || overview.MarkChanges[1].AfterX100 != 6800 {
		t.Fatalf("mark changes = %+v", overview.MarkChanges)
	}
	// Without hideNames, student id is shown; agreed case not flagged.
	noHide, err := svc.SaveModerationMark(ctx, testTenant, testBranch, "marker-1", ModerationMarkInput{
		OperationID: "op-m3", PaperID: paper.ID, StudentID: "s-2", MarkerID: "marker-1", MarksX100: 5000, MaxMarksX100: 10000,
	})
	if err != nil || noHide.StudentID != "s-2" {
		t.Fatalf("visible student id = %+v err=%v", noHide, err)
	}
	agreed, err := svc.SaveModerationMark(ctx, testTenant, testBranch, "marker-2", ModerationMarkInput{
		OperationID: "op-m4", PaperID: paper.ID, StudentID: "s-2", MarkerID: "marker-2", MarksX100: 5200, MaxMarksX100: 10000,
	})
	if err != nil || agreed.Flagged || agreed.Status != "agreed" {
		t.Fatalf("agreed = %+v err=%v", agreed, err)
	}
}

func TestAttendanceAndAccommodationAppendOnlyVersions(t *testing.T) {
	_, svc, _ := testService(t)
	ctx := context.Background()
	paper, err := svc.SavePaper(ctx, testTenant, testBranch, "controller-1", paperInput("op-p", "Attendance Paper"))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.ApprovePaper(ctx, testTenant, testBranch, "controller-1", paper.ID, PaperActionInput{OperationID: "op-a", Reason: "Ok"}); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.GenerateSeating(ctx, testTenant, testBranch, "controller-1", paper.ID, SeatingInput{
		OperationID: "op-s", Rooms: []string{"Hall A"}, SeatsPerRoom: 10, Invigilators: []string{"inv-1"},
	}); err != nil {
		t.Fatal(err)
	}
	att, err := svc.RecordAttendance(ctx, testTenant, testBranch, "inv-1", paper.ID, AttendanceInput{
		OperationID: "op-att", Records: []AttendanceMarkInput{{StudentID: "s-1", Status: "present"}, {StudentID: "s-2", Status: "absent"}},
	})
	if err != nil || len(att) != 2 {
		t.Fatalf("attendance = %+v err=%v", att, err)
	}
	replay, err := svc.RecordAttendance(ctx, testTenant, testBranch, "inv-1", paper.ID, AttendanceInput{
		OperationID: "op-att", Records: []AttendanceMarkInput{{StudentID: "s-1", Status: "present"}, {StudentID: "s-2", Status: "absent"}},
	})
	if err != nil || len(replay) != 2 {
		t.Fatalf("attendance replay = %+v err=%v", replay, err)
	}
	if _, err := svc.RecordAttendance(ctx, testTenant, testBranch, "inv-1", paper.ID, AttendanceInput{
		OperationID: "op-att-bad", Records: []AttendanceMarkInput{{StudentID: "unknown", Status: "present"}},
	}); err == nil {
		t.Fatal("unseated student attendance accepted")
	}
	v1, err := svc.SaveAccommodation(ctx, testTenant, testBranch, "controller-1", AccommodationInput{
		OperationID: "op-acc1", StudentID: "s-1", ExtraTimeMinutes: 15, Reason: "Initial plan",
	})
	if err != nil || v1.Version != 1 {
		t.Fatalf("v1 = %+v err=%v", v1, err)
	}
	v2, err := svc.SaveAccommodation(ctx, testTenant, testBranch, "controller-1", AccommodationInput{
		OperationID: "op-acc2", StudentID: "s-1", ExtraTimeMinutes: 25, Scribe: true, Reason: "Updated plan",
	})
	if err != nil || v2.Version != 2 || v2.ID == v1.ID {
		t.Fatalf("v2 = %+v err=%v", v2, err)
	}
	state, _ := svc.Store.Load(ctx, testTenant, testBranch)
	if len(state.Accommodations) != 2 {
		t.Fatalf("accommodation versions not append-only: %d", len(state.Accommodations))
	}
	current, err := svc.CurrentAccommodations(ctx, testTenant, testBranch)
	if err != nil || len(current) != 1 || current[0].Version != 2 || current[0].ExtraTimeMinutes != 25 {
		t.Fatalf("current = %+v err=%v", current, err)
	}
}

func TestCustodySealsTransitionsHoldsAndEvidence(t *testing.T) {
	_, svc, _ := testService(t)
	ctx := context.Background()
	paper, err := svc.SavePaper(ctx, testTenant, testBranch, "controller-1", paperInput("op-paper-c", "Custody Paper"))
	if err != nil {
		t.Fatal(err)
	}
	bundle, err := svc.CreateBundle(ctx, testTenant, testBranch, "controller-1", CustodyBundleInput{
		OperationID: "op-bundle", PaperIDs: []string{paper.ID}, SealIDs: []string{"SEAL-1", "SEAL-2"}, Custodian: "custodian-1", Reason: "High stakes",
	})
	if err != nil || bundle.Status != bundleSealed || len(bundle.SealIDs) != 2 || bundle.EvidenceHash == "" {
		t.Fatalf("bundle = %+v err=%v", bundle, err)
	}
	// Duplicate seal across bundle raises a hold.
	dup, err := svc.CreateBundle(ctx, testTenant, testBranch, "controller-1", CustodyBundleInput{
		OperationID: "op-dup", PaperIDs: []string{paper.ID}, SealIDs: []string{"SEAL-1"}, Custodian: "custodian-2", Reason: "Duplicate",
	})
	if err == nil {
		t.Fatalf("duplicate seal accepted: %+v", dup)
	}
	var rule *RuleError
	if !errors.As(err, &rule) || rule.Code != "seal_hold" {
		t.Fatalf("duplicate err = %v", err)
	}
	// Missing seal on issue raises a hold and blocks further transitions.
	if _, err := svc.TransitionBundle(ctx, testTenant, testBranch, "controller-1", bundle.ID, CustodyTransitionInput{
		OperationID: "op-issue-bad", Transition: "issue", SealIDs: []string{"SEAL-1"}, Custodian: "custodian-2", Reason: "Issue",
	}); err == nil {
		t.Fatal("missing seal issue accepted")
	} else {
		var rule *RuleError
		if !errors.As(err, &rule) || rule.Code != "seal_hold" {
			t.Fatalf("missing seal err = %v", err)
		}
	}
	state, _ := svc.Store.Load(ctx, testTenant, testBranch)
	if len(state.Holds) < 2 {
		t.Fatalf("holds = %+v", state.Holds)
	}
	bundleAfter, _ := findBundle(state.Bundles, bundle.ID)
	if !bundleAfter.Held {
		t.Fatalf("bundle not held: %+v", bundleAfter)
	}
	// Create a fresh bundle for valid transitions.
	fresh, err := svc.CreateBundle(ctx, testTenant, testBranch, "controller-1", CustodyBundleInput{
		OperationID: "op-bundle-2", PaperIDs: []string{paper.ID}, SealIDs: []string{"SEAL-3"}, Custodian: "custodian-1", Reason: "High stakes",
	})
	if err != nil {
		t.Fatal(err)
	}
	issued, err := svc.TransitionBundle(ctx, testTenant, testBranch, "controller-1", fresh.ID, CustodyTransitionInput{
		OperationID: "op-issue", Transition: "issue", SealIDs: []string{"SEAL-3"}, Custodian: "custodian-2", Reason: "Handover",
	})
	if err != nil || issued.Status != bundleIssued || issued.Custodian != "custodian-2" {
		t.Fatalf("issued = %+v err=%v", issued, err)
	}
	// Only the current custodian can open.
	if _, err := svc.TransitionBundle(ctx, testTenant, testBranch, "custodian-1", fresh.ID, CustodyTransitionInput{
		OperationID: "op-open-wrong", Transition: "open", SealIDs: []string{"SEAL-3"}, Reason: "Open",
	}); err == nil {
		t.Fatal("non-custodian opened bundle")
	} else {
		var rule *RuleError
		if !errors.As(err, &rule) || rule.Code != "forbidden_custodian" {
			t.Fatalf("non-custodian err = %v", err)
		}
	}
	opened, err := svc.TransitionBundle(ctx, testTenant, testBranch, "custodian-2", fresh.ID, CustodyTransitionInput{
		OperationID: "op-open", Transition: "open", SealIDs: []string{"SEAL-3"}, Reason: "Open in exam hall",
	})
	if err != nil || opened.Status != bundleOpened || opened.OpenedAt == nil {
		t.Fatalf("opened = %+v err=%v", opened, err)
	}
	returned, err := svc.TransitionBundle(ctx, testTenant, testBranch, "controller-1", fresh.ID, CustodyTransitionInput{
		OperationID: "op-return", Transition: "return", SealIDs: []string{"SEAL-3"}, Custodian: "custodian-3", Reason: "Return",
	})
	if err != nil || returned.Status != bundleReturned || returned.Custodian != "custodian-3" {
		t.Fatalf("returned = %+v err=%v", returned, err)
	}
	verified, err := svc.TransitionBundle(ctx, testTenant, testBranch, "auditor-1", fresh.ID, CustodyTransitionInput{
		OperationID: "op-verify", Transition: "verify", SealIDs: []string{"SEAL-3"}, Reason: "Spot check",
	})
	if err != nil || verified.Status != bundleReturned {
		t.Fatalf("verified = %+v err=%v", verified, err)
	}
	ev, err := svc.EvidenceLog(ctx, testTenant, testBranch)
	if err != nil || !ev.Valid {
		t.Fatalf("evidence = %+v err=%v", ev, err)
	}
	if len(ev.Items) < 7 {
		t.Fatalf("evidence items = %d", len(ev.Items))
	}
	for i := 1; i < len(ev.Items); i++ {
		if ev.Items[i].PrevHash != ev.Items[i-1].Hash {
			t.Fatalf("evidence chain broken at %d", i)
		}
	}
}

func findBundle(bundles []CustodyBundle, id string) (*CustodyBundle, bool) {
	for i := range bundles {
		if bundles[i].ID == id {
			return &bundles[i], true
		}
	}
	return nil, false
}

func TestExamHTTPPermissionsTenantAndBranch(t *testing.T) {
	_, svc, _ := testService(t)
	reader := principal(testTenant, "reader-1", []string{testBranch}, ActionRead)
	writer := principal(testTenant, "writer-1", []string{testBranch}, ActionRead, ActionWrite)
	noPerm := principal(testTenant, "no-perm", []string{testBranch})
	otherBranchUser := principal(testTenant, "other-branch", []string{otherBranch}, ActionRead, ActionWrite)
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}

	body := map[string]any{
		"branchId": testBranch, "operationId": "http-paper", "title": "HTTP Paper", "classLabel": "Grade 5-A",
		"subject": "Maths", "examDate": "2027-03-01", "startTime": "09:00", "endTime": "11:00", "maxMarks": 100, "content": "Secret",
	}
	if code, _ := call(t, handlerFor(t, reader, svc), http.MethodPost, "/v1/exam/papers", body); code != http.StatusForbidden {
		t.Fatalf("reader write status %d", code)
	}
	if code, _ := call(t, handlerFor(t, noPerm, svc), http.MethodGet, "/v1/exam?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("no permission status %d", code)
	}
	if code, _ := call(t, handlerFor(t, platform, svc), http.MethodGet, "/v1/exam?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("platform status %d", code)
	}
	if code, _ := call(t, handlerFor(t, otherBranchUser, svc), http.MethodGet, "/v1/exam?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other branch status %d", code)
	}
	if code, _ := call(t, unauthHandler(t, svc), http.MethodGet, "/v1/exam?branchId="+testBranch, nil); code != http.StatusUnauthorized {
		t.Fatalf("unauth status %d", code)
	}
	code, saved := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/exam/papers", body)
	if code != http.StatusOK || saved["id"] == "" || saved["status"] != "draft" {
		t.Fatalf("save paper status %d: %v", code, saved)
	}
	paperID := saved["id"].(string)
	code, replay := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/exam/papers", body)
	if code != http.StatusOK || replay["id"] != paperID || replay["version"].(float64) != 1 {
		t.Fatalf("paper replay status %d: %v", code, replay)
	}
	if code, out := call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/exam?branchId="+testBranch, nil); code != http.StatusOK || len(out["papers"].([]any)) != 1 || out["evidenceValid"] != true {
		t.Fatalf("overview status %d: %v", code, out)
	}
	// Restricted routes require marks.write even for read-shaped endpoints.
	if code, _ := call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/exam/access-logs?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("reader access logs status %d", code)
	}
	if code, _ := call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/exam/evidence?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("reader evidence status %d", code)
	}
	if code, _ := call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/exam/accommodations?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("reader accommodations status %d", code)
	}
	// Validation and not-found mapping.
	bad := map[string]any{"branchId": testBranch, "operationId": "http-bad", "title": ""}
	if code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/exam/papers", bad); code != http.StatusBadRequest || out["code"] != "invalid_request" {
		t.Fatalf("bad paper status %d: %v", code, out)
	}
	if code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/exam/papers/missing/approve", map[string]any{
		"branchId": testBranch, "operationId": "http-missing", "reason": "Check",
	}); code != http.StatusNotFound || out["code"] != "not_found" {
		t.Fatalf("missing approve status %d: %v", code, out)
	}
	if code, _ := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/exam/papers/"+paperID+"/approve", map[string]any{
		"branchId": testBranch, "operationId": "http-approve", "reason": "Checked",
	}); code != http.StatusOK {
		t.Fatalf("approve status %d", code)
	}
	if code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/exam/papers/"+paperID+"/open", map[string]any{
		"branchId": testBranch, "operationId": "http-open", "sessionId": "missing",
	}); code != http.StatusNotFound {
		t.Fatalf("open missing session status %d: %v", code, out)
	}
	otherWriter := principal(testTenant, "other-writer", []string{otherBranch}, ActionRead, ActionWrite)
	if code, out := call(t, handlerFor(t, otherWriter, svc), http.MethodGet, "/v1/exam?branchId="+otherBranch, nil); code != http.StatusOK || len(out["papers"].([]any)) != 0 {
		t.Fatalf("other branch state status %d: %v", code, out)
	}
}

func TestExamServiceOutOfRangeKeysAndValidation(t *testing.T) {
	if _, err := NewVaultKey("short"); err == nil {
		t.Fatal("short vault key accepted")
	}
	if key, err := NewVaultKey(""); err != nil || len(key) != 32 {
		t.Fatalf("random key len=%d err=%v", len(key), err)
	}
	store, svc, _ := testService(t)
	svc.VaultKey = []byte("short")
	ctx := context.Background()
	if _, err := svc.SavePaper(ctx, testTenant, testBranch, "a", paperInput("op-no-key", "No key")); !errors.Is(err, ErrVault) {
		t.Fatalf("short key save err = %v", err)
	}
	if err := validateScope("not-uuid", testBranch); !errors.Is(err, ErrScope) {
		t.Fatalf("scope err = %v", err)
	}
	if code, _ := call(t, handlerFor(t, principal(testTenant, "writer", []string{testBranch}, ActionRead, ActionWrite), svc),
		http.MethodGet, "/v1/exam?branchId=bad", nil); code != http.StatusBadRequest {
		t.Fatalf("bad branch status %d", code)
	}
	if code, out := call(t, handlerFor(t, principal(testTenant, "writer", []string{testBranch}, ActionRead, ActionWrite), svc),
		http.MethodGet, "/v1/exam/evidence?branchId="+testBranch, nil); code != http.StatusOK || out["valid"] != true {
		t.Fatalf("evidence status %d: %v", code, out)
	}
	state, _ := store.Load(ctx, testTenant, testBranch)
	if len(state.Papers) != 0 {
		t.Fatalf("paper persisted despite bad key: %+v", state.Papers)
	}
}
