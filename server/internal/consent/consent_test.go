package consent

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
	studentID   = "44444444-4444-4444-4444-444444444444"
	student2ID  = "55555555-5555-5555-5555-555555555555"
	guardianID  = "66666666-6666-6666-6666-666666666666"
	staffID     = "77777777-7777-7777-7777-777777777777"
	allRead     = ActionConsentRead + "," + ActionDSRRead + "," + ActionPolicyRead + "," + ActionLegalRead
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

func fullRead() Sections {
	return Sections{Consent: true, DSR: true, Policy: true, Legal: true}
}

func TestConsentRegistryAppendOnlyAndMediaDeletion(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	actor := "compliance-1"

	granted, err := svc.RecordConsent(ctx, testTenant, testBranch, actor, ConsentInput{
		OperationID: "c-1", SubjectType: "student", SubjectID: studentID, Purpose: "media_publication",
		Scope: "media,website", PolicyVersion: "v2", Decision: ConsentGranted, Proof: "signed-form-17",
		MediaIncluded: true, ExpiresAt: "2027-06-30",
	})
	if err != nil || granted.ID == "" || granted.RecordedBy != actor || granted.RecordedAt == "" {
		t.Fatalf("grant: %+v %v", granted, err)
	}
	// Replay with the same operation id returns the same record without appending.
	again, err := svc.RecordConsent(ctx, testTenant, testBranch, actor, ConsentInput{
		OperationID: "c-1", SubjectType: "student", SubjectID: studentID, Purpose: "media_publication",
		Scope: "media,website", PolicyVersion: "v2", Decision: ConsentGranted, Proof: "signed-form-17",
		MediaIncluded: true, ExpiresAt: "2027-06-30",
	})
	if err != nil || again.ID != granted.ID {
		t.Fatalf("replay: %+v %v", again, err)
	}
	if _, err := svc.RecordConsent(ctx, testTenant, testBranch, actor, ConsentInput{
		OperationID: "c-1", SubjectType: "student", SubjectID: studentID, Purpose: "other",
		PolicyVersion: "v2", Decision: ConsentGranted,
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("operation conflict: %v", err)
	}

	view, err := svc.Overview(ctx, testTenant, testBranch, actor, fullRead())
	if err != nil {
		t.Fatal(err)
	}
	if len(view.Consents) != 1 || len(view.EffectiveConsents) != 1 || !view.EffectiveConsents[0].Effective {
		t.Fatalf("effective view: %+v", view)
	}

	withdrawn, err := svc.RecordConsent(ctx, testTenant, testBranch, actor, ConsentInput{
		OperationID: "c-2", SubjectType: "student", SubjectID: studentID, Purpose: "media_publication",
		Scope: "media,website", PolicyVersion: "v2", Decision: ConsentWithdrawn, MediaIncluded: true,
	})
	if err != nil || withdrawn.ID == granted.ID {
		t.Fatalf("withdraw: %+v %v", withdrawn, err)
	}
	view, err = svc.Overview(ctx, testTenant, testBranch, actor, fullRead())
	if err != nil {
		t.Fatal(err)
	}
	if len(view.Consents) != 2 {
		t.Fatalf("append-only history, got %d records", len(view.Consents))
	}
	if len(view.EffectiveConsents) != 1 || view.EffectiveConsents[0].Decision != ConsentWithdrawn || view.EffectiveConsents[0].Effective {
		t.Fatalf("effective after withdrawal: %+v", view.EffectiveConsents)
	}
	if len(view.MediaDeletions) != 1 || view.MediaDeletions[0].Status != "queued" {
		t.Fatalf("media deletion queue: %+v", view.MediaDeletions)
	}
	deletionID := view.MediaDeletions[0].ID

	completed, err := svc.CompleteMediaDeletion(ctx, testTenant, testBranch, actor, deletionID, MediaCompleteInput{OperationID: "md-1"})
	if err != nil || completed.Status != "completed" || completed.CompletedBy != actor {
		t.Fatalf("complete deletion: %+v %v", completed, err)
	}
	if _, err := svc.CompleteMediaDeletion(ctx, testTenant, testBranch, actor, deletionID, MediaCompleteInput{OperationID: "md-2"}); !isRule(err, "deletion_completed") {
		t.Fatalf("double complete: %v", err)
	}
	replay, err := svc.CompleteMediaDeletion(ctx, testTenant, testBranch, actor, deletionID, MediaCompleteInput{OperationID: "md-1"})
	if err != nil || replay.Status != "completed" {
		t.Fatalf("complete replay: %+v %v", replay, err)
	}
	if _, err := svc.CompleteMediaDeletion(ctx, testTenant, testBranch, actor, "88888888-8888-8888-8888-888888888888", MediaCompleteInput{OperationID: "md-3"}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing deletion: %v", err)
	}

	// A granted record without media flag, and a grant withdrawal without media, queue no deletion.
	staffConsent, err := svc.RecordConsent(ctx, testTenant, testBranch, actor, ConsentInput{
		OperationID: "c-3", SubjectType: "staff", SubjectID: staffID, Purpose: "photo_directory",
		PolicyVersion: "v1", Decision: ConsentGranted, MediaIncluded: true,
	})
	if err != nil || !staffConsent.MediaIncluded {
		t.Fatalf("staff grant: %+v %v", staffConsent, err)
	}
	if _, err := svc.RecordConsent(ctx, testTenant, testBranch, actor, ConsentInput{
		OperationID: "c-4", SubjectType: "staff", SubjectID: staffID, Purpose: "photo_directory",
		PolicyVersion: "v1", Decision: ConsentWithdrawn, MediaIncluded: false,
	}); err != nil {
		t.Fatalf("staff withdraw without media: %v", err)
	}
	view, err = svc.Overview(ctx, testTenant, testBranch, actor, fullRead())
	if err != nil {
		t.Fatal(err)
	}
	if len(view.MediaDeletions) != 1 {
		t.Fatalf("only media withdrawals queue deletion, got %d", len(view.MediaDeletions))
	}
	// Expiry is derived from the date.
	expired, err := svc.RecordConsent(ctx, testTenant, testBranch, actor, ConsentInput{
		OperationID: "c-5", SubjectType: "guardian", SubjectID: guardianID, Purpose: "trips",
		PolicyVersion: "v1", Decision: ConsentGranted, ExpiresAt: "2027-03-09",
	})
	if err != nil {
		t.Fatalf("expired grant: %v", err)
	}
	view, err = svc.Overview(ctx, testTenant, testBranch, actor, fullRead())
	if err != nil {
		t.Fatal(err)
	}
	for _, item := range view.EffectiveConsents {
		if item.SubjectID == expired.SubjectID && (item.Effective || item.ExpiresAt != "2027-03-09") {
			t.Fatalf("expired consent must not be effective: %+v", item)
		}
	}

	bad := []ConsentInput{
		{OperationID: "b1", SubjectType: "robot", SubjectID: studentID, Purpose: "sms", PolicyVersion: "v1", Decision: ConsentGranted},
		{OperationID: "b2", SubjectType: "student", SubjectID: "not-a-uuid", Purpose: "sms", PolicyVersion: "v1", Decision: ConsentGranted},
		{OperationID: "b3", SubjectType: "student", SubjectID: studentID, Purpose: "sms", PolicyVersion: "v1", Decision: "maybe"},
		{OperationID: "b4", SubjectType: "student", SubjectID: studentID, Purpose: "", PolicyVersion: "v1", Decision: ConsentGranted},
		{OperationID: "b5", SubjectType: "student", SubjectID: studentID, Purpose: "sms", PolicyVersion: "v1", Decision: ConsentGranted, ExpiresAt: "10-03-2027"},
		{OperationID: "", SubjectType: "student", SubjectID: studentID, Purpose: "sms", PolicyVersion: "v1", Decision: ConsentGranted},
	}
	for i, in := range bad {
		if _, err := svc.RecordConsent(ctx, testTenant, testBranch, actor, in); !errors.Is(err, ErrInvalid) {
			t.Fatalf("bad consent %d: %v", i, err)
		}
	}
}

func TestDataSubjectRequestDeskDueDateExportsAndAccessAudit(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	actor := "compliance-1"

	req, err := svc.CreateRequest(ctx, testTenant, testBranch, actor, DSRInput{
		OperationID: "dsr-1", Requester: "Ayesha Khan", RequesterContact: "guardian@example.test",
		SubjectType: "student", SubjectID: studentID, Kind: "access", Details: "Parent asks for a copy of all records.",
	})
	if err != nil {
		t.Fatalf("create request: %v", err)
	}
	if req.Status != RequestOpen || req.DueAt != "2027-04-09" {
		t.Fatalf("due date default: %+v", req)
	}
	if strings.Join(req.RequiredExports, ",") != "student_record,consent_history,attendance_history" {
		t.Fatalf("required exports: %v", req.RequiredExports)
	}
	replay, err := svc.CreateRequest(ctx, testTenant, testBranch, actor, DSRInput{
		OperationID: "dsr-1", Requester: "Ayesha Khan", RequesterContact: "guardian@example.test",
		SubjectType: "student", SubjectID: studentID, Kind: "access", Details: "Parent asks for a copy of all records.",
	})
	if err != nil || replay.ID != req.ID {
		t.Fatalf("request replay: %+v %v", replay, err)
	}
	for _, tc := range []struct{ op, kind string }{{"dsr-c", "correction"}, {"dsr-d", "deletion"}} {
		out, err := svc.CreateRequest(ctx, testTenant, testBranch, actor, DSRInput{
			OperationID: tc.op, Requester: "Requester", SubjectType: "guardian", SubjectID: guardianID,
			Kind: tc.kind, Details: "Request details.", DueAt: "2027-03-31",
		})
		if err != nil || out.DueAt != "2027-03-31" || len(out.RequiredExports) == 0 {
			t.Fatalf("%s request: %+v %v", tc.kind, out, err)
		}
	}
	if _, err := svc.CreateRequest(ctx, testTenant, testBranch, actor, DSRInput{
		OperationID: "dsr-bad", Requester: "R", SubjectType: "guardian", SubjectID: guardianID, Kind: "portability", Details: "x",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad kind: %v", err)
	}

	// Closing before an export is refused; export moves to in_progress; close succeeds; closed stays closed.
	if _, err := svc.AppendRequestEvent(ctx, testTenant, testBranch, actor, req.ID, DSREventInput{
		OperationID: "ev-close-early", Action: "close", Note: "Closing without export.",
	}); !isRule(err, "required_export_missing") {
		t.Fatalf("early close: %v", err)
	}
	if _, err := svc.AppendRequestEvent(ctx, testTenant, testBranch, actor, req.ID, DSREventInput{
		OperationID: "ev-export", Action: "export", ExportName: "student_record", Note: "Generated from student profile.",
	}); err != nil {
		t.Fatalf("export: %v", err)
	}
	updated, err := svc.AppendRequestEvent(ctx, testTenant, testBranch, actor, req.ID, DSREventInput{
		OperationID: "ev-close", Action: "close", Note: "Evidence pack delivered to guardian.",
	})
	if err != nil {
		t.Fatalf("close: %v", err)
	}
	if updated.Status != RequestClosed || len(updated.Exports) != 1 || len(updated.Events) != 2 {
		t.Fatalf("closed request: %+v", updated)
	}
	if _, err := svc.AppendRequestEvent(ctx, testTenant, testBranch, actor, req.ID, DSREventInput{
		OperationID: "ev-late", Action: "note", Note: "After close.",
	}); !isRule(err, "request_closed") {
		t.Fatalf("after close: %v", err)
	}
	replayed, err := svc.AppendRequestEvent(ctx, testTenant, testBranch, actor, req.ID, DSREventInput{
		OperationID: "ev-close", Action: "close", Note: "Evidence pack delivered to guardian.",
	})
	if err != nil || replayed.Status != RequestClosed {
		t.Fatalf("event replay after close: %+v %v", replayed, err)
	}
	if _, err := svc.AppendRequestEvent(ctx, testTenant, testBranch, actor, "88888888-8888-8888-8888-888888888888", DSREventInput{
		OperationID: "ev-missing", Action: "note", Note: "x",
	}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing request: %v", err)
	}

	// Every request-desk read is access logged; other section reads are not.
	before, err := svc.Overview(ctx, testTenant, testBranch, actor, Sections{DSR: true})
	if err != nil {
		t.Fatal(err)
	}
	if before.AccessCount != 1 || len(before.DSRequests) != 3 || len(before.Consents) != 0 || len(before.Policies) != 0 || len(before.LegalTemplates) != 0 {
		t.Fatalf("dsr read view: %+v", before)
	}
	second, err := svc.Overview(ctx, testTenant, testBranch, "auditor-1", Sections{DSR: true})
	if err != nil {
		t.Fatal(err)
	}
	if second.AccessCount != 2 {
		t.Fatalf("second dsr read must log another access: %d", second.AccessCount)
	}
	other, err := svc.Overview(ctx, testTenant, testBranch, actor, fullRead())
	if err != nil {
		t.Fatal(err)
	}
	if other.AccessCount != 3 || other.AuditCount == 0 {
		t.Fatalf("full read access/audit counts: %+v", other)
	}
	// Audit detail never contains requester contact or request details.
	state, err := svc.Store.Load(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	for _, event := range state.Audit {
		if strings.Contains(event.Detail, "guardian@example.test") || strings.Contains(event.Detail, "Ayesha") {
			t.Fatalf("audit leaked requester PII: %+v", event)
		}
	}
}

func TestPolicyLibraryVersionsAndTamperEvidentAcknowledgements(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	publisher := "principal-1"

	v1, err := svc.PublishPolicy(ctx, testTenant, testBranch, publisher, PolicyInput{
		OperationID: "p-1", PolicyKey: "acceptable-use", Title: "Acceptable use", Body: "Version one.", RequiresAck: true,
	})
	if err != nil || v1.Version != 1 {
		t.Fatalf("publish v1: %+v %v", v1, err)
	}
	replay, err := svc.PublishPolicy(ctx, testTenant, testBranch, publisher, PolicyInput{
		OperationID: "p-1", PolicyKey: "acceptable-use", Title: "Acceptable use", Body: "Version one.", RequiresAck: true,
	})
	if err != nil || replay.ID != v1.ID || replay.Version != 1 {
		t.Fatalf("publish replay: %+v %v", replay, err)
	}
	v2, err := svc.PublishPolicy(ctx, testTenant, testBranch, publisher, PolicyInput{
		OperationID: "p-2", PolicyKey: "acceptable-use", Title: "Acceptable use", Body: "Version two.", RequiresAck: true,
	})
	if err != nil || v2.Version != 2 {
		t.Fatalf("publish v2: %+v %v", v2, err)
	}
	info, err := svc.PublishPolicy(ctx, testTenant, testBranch, publisher, PolicyInput{
		OperationID: "p-3", PolicyKey: "staff-handbook", Title: "Staff handbook", Body: "Info only.", RequiresAck: false,
	})
	if err != nil {
		t.Fatal(err)
	}

	// Staff see unacknowledged required policies; the info-only policy is not listed.
	staffView, err := svc.Overview(ctx, testTenant, testBranch, "teacher-1", Sections{Policy: true})
	if err != nil {
		t.Fatal(err)
	}
	if len(staffView.Unacknowledged) != 1 || staffView.Unacknowledged[0].ID != v2.ID || staffView.AccessCount != 0 {
		t.Fatalf("teacher unacknowledged: %+v", staffView)
	}
	if staffView.AccessCount != 0 {
		t.Fatal("policy read must not write the restricted access log")
	}
	if _, err := svc.AcknowledgePolicy(ctx, testTenant, testBranch, "teacher-1", info.ID, AcknowledgeInput{OperationID: "ack-info"}); !isRule(err, "acknowledgement_not_required") {
		t.Fatalf("ack info policy: %v", err)
	}

	first, err := svc.AcknowledgePolicy(ctx, testTenant, testBranch, "teacher-1", v2.ID, AcknowledgeInput{OperationID: "ack-1"})
	if err != nil || first.PolicyVersionID != v2.ID || first.Actor != "teacher-1" || first.At == "" {
		t.Fatalf("first ack: %+v %v", first, err)
	}
	if first.Digest != digestChain("", v2.ID, "teacher-1", first.At) {
		t.Fatalf("first digest is not the genesis chain value")
	}
	again, err := svc.AcknowledgePolicy(ctx, testTenant, testBranch, "teacher-1", v2.ID, AcknowledgeInput{OperationID: "ack-1"})
	if err != nil || again.ID != first.ID {
		t.Fatalf("ack replay: %+v %v", again, err)
	}
	if _, err := svc.AcknowledgePolicy(ctx, testTenant, testBranch, "teacher-1", v2.ID, AcknowledgeInput{OperationID: "ack-2"}); !isRule(err, "already_acknowledged") {
		t.Fatalf("double ack: %v", err)
	}

	second, err := svc.AcknowledgePolicy(ctx, testTenant, testBranch, "teacher-2", v2.ID, AcknowledgeInput{OperationID: "ack-3"})
	if err != nil || second.Actor != "teacher-2" {
		t.Fatalf("second actor ack: %+v %v", second, err)
	}
	// The second digest chains to the first: any edit of the first entry breaks it.
	if second.Digest != digestChain(first.Digest, v2.ID, "teacher-2", second.At) {
		t.Fatalf("second digest does not chain to the first")
	}
	if second.Digest == first.Digest || first.Digest == "" {
		t.Fatal("acknowledgement digests must differ")
	}
	if _, err := svc.AcknowledgePolicy(ctx, testTenant, testBranch, "teacher-1", "88888888-8888-8888-8888-888888888888", AcknowledgeInput{OperationID: "ack-missing"}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing policy: %v", err)
	}

	after, err := svc.Overview(ctx, testTenant, testBranch, "teacher-1", Sections{Policy: true})
	if err != nil {
		t.Fatal(err)
	}
	if len(after.Unacknowledged) != 0 || len(after.Policies) != 3 || len(after.Acknowledgements) != 2 {
		t.Fatalf("after ack view: %+v", after)
	}
	// Publishing v3 makes the policy unacknowledged again.
	if _, err := svc.PublishPolicy(ctx, testTenant, testBranch, publisher, PolicyInput{
		OperationID: "p-4", PolicyKey: "acceptable-use", Title: "Acceptable use", Body: "Version three.", RequiresAck: true,
	}); err != nil {
		t.Fatal(err)
	}
	after, err = svc.Overview(ctx, testTenant, testBranch, "teacher-1", Sections{Policy: true})
	if err != nil || len(after.Unacknowledged) != 1 || after.Unacknowledged[0].Version != 3 {
		t.Fatalf("v3 unacknowledged: %+v %v", after.Unacknowledged, err)
	}
}

func TestLegalPackTemplatesAndCounselReview(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	actor := "principal-1"

	tpl, err := svc.CreateLegalTemplate(ctx, testTenant, testBranch, actor, LegalInput{
		OperationID: "l-1", Kind: "privacy_notice", Title: "Privacy notice", Body: "We process {{student_name}} data for {{purpose}}.",
		MergeFields: []string{" student_name ", "purpose", "student_name", ""},
	})
	if err != nil {
		t.Fatalf("create template: %v", err)
	}
	if tpl.Version != 1 || tpl.Status != "draft" || strings.Join(tpl.MergeFields, ",") != "student_name,purpose" {
		t.Fatalf("template: %+v", tpl)
	}
	replay, err := svc.CreateLegalTemplate(ctx, testTenant, testBranch, actor, LegalInput{
		OperationID: "l-1", Kind: "privacy_notice", Title: "Privacy notice", Body: "We process {{student_name}} data for {{purpose}}.",
		MergeFields: []string{"student_name", "purpose"},
	})
	if err != nil || replay.ID != tpl.ID {
		t.Fatalf("template replay: %+v %v", replay, err)
	}
	v2, err := svc.CreateLegalTemplate(ctx, testTenant, testBranch, actor, LegalInput{
		OperationID: "l-2", Kind: "privacy_notice", Title: "Privacy notice (2027)", Body: "Updated notice.",
	})
	if err != nil || v2.Version != 2 {
		t.Fatalf("template v2: %+v %v", v2, err)
	}
	for _, kind := range []string{"terms", "parental_consent", "staff_consent"} {
		if _, err := svc.CreateLegalTemplate(ctx, testTenant, testBranch, actor, LegalInput{
			OperationID: "l-" + kind, Kind: kind, Title: kind, Body: "Draft body for counsel.",
		}); err != nil {
			t.Fatalf("%s template: %v", kind, err)
		}
	}
	if _, err := svc.CreateLegalTemplate(ctx, testTenant, testBranch, actor, LegalInput{
		OperationID: "l-bad", Kind: "memo", Title: "Memo", Body: "x",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad kind: %v", err)
	}

	requested, err := svc.ReviewLegalTemplate(ctx, testTenant, testBranch, "counsel-1", tpl.ID, LegalReviewInput{
		OperationID: "lr-1", Decision: "changes_requested", Note: "Clarify the retention period.",
	})
	if err != nil || requested.Status != "changes_requested" || len(requested.Reviews) != 1 {
		t.Fatalf("changes_requested: %+v %v", requested, err)
	}
	approved, err := svc.ReviewLegalTemplate(ctx, testTenant, testBranch, "counsel-1", tpl.ID, LegalReviewInput{
		OperationID: "lr-2", Decision: "approved", Note: "Approved for publication.",
	})
	if err != nil || approved.Status != "approved" || len(approved.Reviews) != 2 {
		t.Fatalf("approved: %+v %v", approved, err)
	}
	replayReview, err := svc.ReviewLegalTemplate(ctx, testTenant, testBranch, "counsel-1", tpl.ID, LegalReviewInput{
		OperationID: "lr-2", Decision: "approved", Note: "Approved for publication.",
	})
	if err != nil || replayReview.Status != "approved" || len(replayReview.Reviews) != 2 {
		t.Fatalf("review replay: %+v %v", replayReview, err)
	}
	if _, err := svc.ReviewLegalTemplate(ctx, testTenant, testBranch, "counsel-1", tpl.ID, LegalReviewInput{
		OperationID: "lr-bad", Decision: "rejected", Note: "x",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad review decision: %v", err)
	}
	if _, err := svc.ReviewLegalTemplate(ctx, testTenant, testBranch, "counsel-1", "88888888-8888-8888-8888-888888888888", LegalReviewInput{
		OperationID: "lr-missing", Decision: "approved", Note: "x",
	}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing template: %v", err)
	}
	view, err := svc.Overview(ctx, testTenant, testBranch, "counsel-1", Sections{Legal: true})
	if err != nil || len(view.LegalTemplates) != 5 {
		t.Fatalf("legal overview: %d %v", len(view.LegalTemplates), err)
	}
}

func TestConsentHTTPPermissionsSectionsAndBranchScope(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	if _, err := svc.RecordConsent(ctx, testTenant, testBranch, "principal-1", ConsentInput{
		OperationID: "seed-c", SubjectType: "student", SubjectID: studentID, Purpose: "sms",
		PolicyVersion: "v1", Decision: ConsentGranted,
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.CreateRequest(ctx, testTenant, testBranch, "principal-1", DSRInput{
		OperationID: "seed-r", Requester: "R", SubjectType: "student", SubjectID: studentID, Kind: "access", Details: "d",
	}); err != nil {
		t.Fatal(err)
	}

	// A policy-read-only staff member gets only the policy section and can acknowledge.
	staff := handlerFor(principal(testTenant, "teacher-1", []string{testBranch}, ActionPolicyRead), svc)
	status, body := call(t, staff, http.MethodGet, "/v1/consent?branchId="+testBranch, nil)
	if status != http.StatusOK {
		t.Fatalf("teacher overview status %d: %v", status, body)
	}
	view := asMap(t, body)
	if view["consents"] == nil || len(view["consents"].([]any)) != 0 {
		t.Fatalf("consent section must be stripped: %v", view["consents"])
	}
	if len(view["dsrRequests"].([]any)) != 0 || len(view["legalTemplates"].([]any)) != 0 {
		t.Fatalf("restricted sections must be stripped: %v", view)
	}
	if status, _ := call(t, staff, http.MethodPost, "/v1/consent/records", ConsentInput{
		BranchID: testBranch, OperationID: "t-consent", SubjectType: "student", SubjectID: studentID,
		Purpose: "sms", PolicyVersion: "v1", Decision: ConsentGranted,
	}); status != http.StatusForbidden {
		t.Fatalf("teacher consent write status %d", status)
	}
	if status, _ := call(t, staff, http.MethodGet, "/v1/consent?branchId="+testBranch, nil); status != http.StatusOK {
		t.Fatalf("teacher overview status %d", status)
	}
	// Two policy-only reads do not add the restricted access log entries.
	_, body = call(t, staff, http.MethodGet, "/v1/consent?branchId="+testBranch, nil)
	if count := asMap(t, body)["accessCount"].(float64); count != 0 {
		t.Fatalf("policy-only reads must not log dsr access: %v", count)
	}

	// An unprivileged role gets 403; platform/no-tenant principals are refused.
	nobody := handlerFor(principal(testTenant, "guardian-1", []string{testBranch}), svc)
	if status, _ := call(t, nobody, http.MethodGet, "/v1/consent?branchId="+testBranch, nil); status != http.StatusForbidden {
		t.Fatalf("no permission status %d", status)
	}
	platform := handlerFor(&httpx.Principal{Subject: "super-1", Platform: true, Permissions: []string{"*"}}, svc)
	if status, _ := call(t, platform, http.MethodGet, "/v1/consent?branchId="+testBranch, nil); status != http.StatusForbidden {
		t.Fatalf("platform status %d", status)
	}
	// Branch scope: a token limited to another branch is refused.
	outOfScope := handlerFor(principal(testTenant, "principal-1", []string{otherBranch}, "*"), svc)
	if status, _ := call(t, outOfScope, http.MethodGet, "/v1/consent?branchId="+testBranch, nil); status != http.StatusForbidden {
		t.Fatalf("other branch status %d", status)
	}
	if status, _ := call(t, outOfScope, http.MethodPost, "/v1/consent/records", ConsentInput{
		BranchID: testBranch, OperationID: "x", SubjectType: "student", SubjectID: studentID,
		Purpose: "sms", PolicyVersion: "v1", Decision: ConsentGranted,
	}); status != http.StatusForbidden {
		t.Fatalf("other branch write status %d", status)
	}

	// Principal does the full flow over HTTP: consent, withdraw, complete deletion, DSR, policy, ack, legal.
	principalH := handlerFor(principal(testTenant, "principal-1", []string{testBranch}, "*"), svc)
	status, body = call(t, principalH, http.MethodPost, "/v1/consent/records", ConsentInput{
		OperationID: "h-c1", BranchID: testBranch, SubjectType: "student", SubjectID: studentID, Purpose: "media_publication",
		Scope: "media", PolicyVersion: "v2", Decision: ConsentGranted, MediaIncluded: true,
	})
	if status != http.StatusCreated {
		t.Fatalf("record consent status %d: %v", status, body)
	}
	status, body = call(t, principalH, http.MethodPost, "/v1/consent/records", ConsentInput{
		OperationID: "h-c2", BranchID: testBranch, SubjectType: "student", SubjectID: studentID, Purpose: "media_publication",
		Scope: "media", PolicyVersion: "v2", Decision: ConsentWithdrawn, MediaIncluded: true,
	})
	if status != http.StatusCreated {
		t.Fatalf("withdraw consent status %d: %v", status, body)
	}
	_, body = call(t, principalH, http.MethodGet, "/v1/consent?branchId="+testBranch, nil)
	fullView := asMap(t, body)
	deletions := fullView["mediaDeletions"].([]any)
	if len(deletions) != 1 {
		t.Fatalf("media deletions: %v", deletions)
	}
	deletionID := asMap(t, deletions[0])["id"].(string)
	status, body = call(t, principalH, http.MethodPost, "/v1/consent/media-deletions/"+deletionID+"/complete", MediaCompleteInput{BranchID: testBranch, OperationID: "h-md"})
	if status != http.StatusOK || asMap(t, body)["status"] != "completed" {
		t.Fatalf("complete deletion status %d: %v", status, body)
	}

	status, body = call(t, principalH, http.MethodPost, "/v1/consent/dsr", DSRInput{
		OperationID: "h-dsr", BranchID: testBranch, Requester: "Ayesha", SubjectType: "student", SubjectID: studentID, Kind: "deletion", Details: "Delete media.",
	})
	if status != http.StatusCreated {
		t.Fatalf("create dsr status %d: %v", status, body)
	}
	requestID := asMap(t, body)["id"].(string)
	status, body = call(t, principalH, http.MethodPost, "/v1/consent/dsr/"+requestID+"/events", DSREventInput{
		OperationID: "h-dsr-exp", BranchID: testBranch, Action: "export", ExportName: "retention_check", Note: "No retention hold.",
	})
	if status != http.StatusOK {
		t.Fatalf("dsr export status %d: %v", status, body)
	}
	status, _ = call(t, principalH, http.MethodPost, "/v1/consent/dsr/"+requestID+"/events", DSREventInput{
		OperationID: "h-dsr-close", BranchID: testBranch, Action: "close", Note: "Closed.",
	})
	if status != http.StatusOK {
		t.Fatalf("dsr close status %d", status)
	}

	status, body = call(t, principalH, http.MethodPost, "/v1/consent/policies", PolicyInput{
		OperationID: "h-pol", BranchID: testBranch, PolicyKey: "code-of-conduct", Title: "Code of conduct", Body: "Rules.", RequiresAck: true,
	})
	if status != http.StatusCreated {
		t.Fatalf("publish policy status %d: %v", status, body)
	}
	policyID := asMap(t, body)["id"].(string)
	status, body = call(t, staff, http.MethodPost, "/v1/consent/policies/"+policyID+"/acknowledge", AcknowledgeInput{BranchID: testBranch, OperationID: "h-ack"})
	if status != http.StatusCreated || asMap(t, body)["actor"] != "teacher-1" {
		t.Fatalf("ack status %d: %v", status, body)
	}
	if status, _ := call(t, staff, http.MethodPost, "/v1/consent/policies/"+policyID+"/acknowledge", AcknowledgeInput{BranchID: testBranch, OperationID: "h-ack-2"}); status != http.StatusConflict {
		t.Fatalf("double ack status %d", status)
	}
	if status, _ := call(t, staff, http.MethodPost, "/v1/consent/media-deletions/"+deletionID+"/complete", MediaCompleteInput{BranchID: testBranch, OperationID: "h-md2"}); status != http.StatusForbidden {
		t.Fatalf("teacher deletion complete status %d", status)
	}

	status, body = call(t, principalH, http.MethodPost, "/v1/consent/legal/templates", LegalInput{
		OperationID: "h-legal", BranchID: testBranch, Kind: "terms", Title: "Terms of service", Body: "Draft.", MergeFields: []string{"school_name"},
	})
	if status != http.StatusCreated {
		t.Fatalf("legal create status %d: %v", status, body)
	}
	templateID := asMap(t, body)["id"].(string)
	status, body = call(t, principalH, http.MethodPost, "/v1/consent/legal/templates/"+templateID+"/reviews", LegalReviewInput{
		OperationID: "h-review", BranchID: testBranch, Decision: "approved", Note: "Approved.",
	})
	if status != http.StatusOK || asMap(t, body)["status"] != "approved" {
		t.Fatalf("legal review status %d: %v", status, body)
	}

	// DSR access is logged and visible to a DSR reader; invalid JSON and unknown fields are 400.
	auditor := handlerFor(principal(testTenant, "auditor-1", []string{testBranch}, ActionDSRRead), svc)
	status, body = call(t, auditor, http.MethodGet, "/v1/consent?branchId="+testBranch, nil)
	if status != http.StatusOK || asMap(t, body)["accessCount"].(float64) != 2 {
		t.Fatalf("auditor dsr read: %d %v", status, body)
	}
	if status, _ := call(t, principalH, http.MethodPost, "/v1/consent/records", map[string]any{"unknown": true}); status != http.StatusBadRequest {
		t.Fatalf("unknown field status %d", status)
	}
	if status, _ := call(t, principalH, http.MethodGet, "/v1/consent?branchId=bad", nil); status != http.StatusBadRequest {
		t.Fatalf("bad branch status %d", status)
	}
}
