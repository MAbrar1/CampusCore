package parent

import (
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

type fakeStore struct {
	activation  Session
	activateErr error
	lastRequest ActivateRequest
	sessions    map[string]TokenSession
	homes       map[string]Home
	homeErr     error
}

func (f *fakeStore) Activate(_ context.Context, in ActivateRequest) (Session, error) {
	f.lastRequest = in
	if f.activateErr != nil {
		return Session{}, f.activateErr
	}
	if f.sessions == nil {
		f.sessions = map[string]TokenSession{}
	}
	f.sessions[hex.EncodeToString(in.TokenHash)] = TokenSession{
		TenantID: f.activation.TenantID, BranchID: f.activation.BranchID,
		GuardianID: f.activation.GuardianID,
	}
	return f.activation, nil
}

func (f *fakeStore) ResolveSession(_ context.Context, tokenHash []byte) (TokenSession, error) {
	session, ok := f.sessions[hex.EncodeToString(tokenHash)]
	if !ok {
		return TokenSession{}, ErrSession
	}
	return session, nil
}

func (f *fakeStore) Home(_ context.Context, tenantID, branchID, guardianID, childID string) (Home, error) {
	if f.homeErr != nil {
		return Home{}, f.homeErr
	}
	home, ok := f.homes[tenantID+"|"+branchID+"|"+guardianID+"|"+childID]
	if !ok {
		return Home{}, ErrGuardianScope
	}
	return home, nil
}

const (
	testTenant   = "11111111-1111-4111-8111-111111111111"
	testBranch   = "22222222-2222-4222-8222-222222222222"
	testGuardian = "33333333-3333-4333-8333-333333333333"
	testChild    = "44444444-4444-4444-8444-444444444444"
)

func newTestServer(t *testing.T, store *fakeStore) *httptest.Server {
	t.Helper()
	srv, err := NewServer(store, nil)
	if err != nil {
		t.Fatalf("new server: %v", err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httptest.NewServer(mux)
}

func seedFakeStore() *fakeStore {
	return &fakeStore{
		activation: Session{
			GuardianID: testGuardian, GuardianName: "Mr. Raza",
			TenantID: testTenant, BranchID: testBranch,
			Children: []Child{{
				ID: testChild, LegalName: "Hassan Raza", CallName: "Hassan",
				ClassLabel: "7", SectionLabel: "B", AdmissionNumber: "GR-2042",
			}},
		},
		homes: map[string]Home{
			testTenant + "|" + testBranch + "|" + testGuardian + "|" + testChild: {
				GuardianID: testGuardian, ChildID: testChild,
				FeeItems: []FeeItem{{
					ID: "fee-1", Title: "Outstanding fees", ChildID: testChild,
					AmountMinor: 1200000, Currency: "PKR", DueOn: "2026-12-15",
					PaymentID: "PAY-GR-2042-PKR",
				}},
				Attendance:     AttendanceSummary{Percent: 91, PresentDays: 10, AbsentDays: 1},
				EstimatedBytes: 8704,
			},
		},
	}
}

func TestParentActivationAndHomeHTTP(t *testing.T) {
	store := seedFakeStore()
	ts := newTestServer(t, store)
	defer ts.Close()

	// Unknown fields are refused.
	resp, err := http.Post(ts.URL+"/v1/parent/activate", "application/json",
		strings.NewReader(`{"schoolCode":"sch-1","activationCode":"ACT-123456","pin":"1234","extra":true}`))
	if err != nil {
		t.Fatalf("activate request: %v", err)
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("unknown field status = %d, want 400", resp.StatusCode)
	}

	// A short PIN is refused before the store is called.
	resp, err = http.Post(ts.URL+"/v1/parent/activate", "application/json",
		strings.NewReader(`{"schoolCode":"sch-1","activationCode":"ACT-123456","pin":"12"}`))
	if err != nil {
		t.Fatalf("short pin request: %v", err)
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("short pin status = %d, want 400", resp.StatusCode)
	}

	// Valid activation returns a token and the linked children.
	resp, err = http.Post(ts.URL+"/v1/parent/activate", "application/json",
		strings.NewReader(`{"schoolCode":"SCH-1","activationCode":"ACT-123456","pin":"1234"}`))
	if err != nil {
		t.Fatalf("activate: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("activate status = %d, want 200", resp.StatusCode)
	}
	var session Session
	if err := json.NewDecoder(resp.Body).Decode(&session); err != nil {
		t.Fatalf("decode session: %v", err)
	}
	if session.Token == "" || session.GuardianID != testGuardian || len(session.Children) != 1 {
		t.Fatalf("session = %+v", session)
	}
	if store.lastRequest.SchoolCode != "sch-1" {
		t.Fatalf("normalized school code = %q", store.lastRequest.SchoolCode)
	}
	if !bytes.Equal(store.lastRequest.CodeHash, HashSecret("ACT-123456")) {
		t.Fatal("activation code hash mismatch")
	}
	if !bytes.Equal(store.lastRequest.PinHash, HashSecret("1234")) {
		t.Fatal("PIN hash mismatch")
	}
	if !bytes.Equal(store.lastRequest.TokenHash, HashSecret(session.Token)) {
		t.Fatal("session token hash mismatch")
	}

	// Wrong activation code maps to 401 activation_invalid.
	store.activateErr = ErrActivation
	bad, err := http.Post(ts.URL+"/v1/parent/activate", "application/json",
		strings.NewReader(`{"schoolCode":"SCH-1","activationCode":"ACT-999999","pin":"1234"}`))
	if err != nil {
		t.Fatalf("bad activate: %v", err)
	}
	_ = bad.Body.Close()
	if bad.StatusCode != http.StatusUnauthorized {
		t.Fatalf("bad activation status = %d, want 401", bad.StatusCode)
	}
	store.activateErr = nil

	// Home needs the parent session header.
	homeURL := ts.URL + "/v1/parent/home?guardianId=" + testGuardian + "&childId=" + testChild
	noToken, err := http.Get(homeURL)
	if err != nil {
		t.Fatalf("home without token: %v", err)
	}
	_ = noToken.Body.Close()
	if noToken.StatusCode != http.StatusUnauthorized {
		t.Fatalf("home without token status = %d, want 401", noToken.StatusCode)
	}

	req, _ := http.NewRequest(http.MethodGet, homeURL, nil)
	req.Header.Set(parentSessionHdr, session.Token)
	good, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("home: %v", err)
	}
	defer good.Body.Close()
	if good.StatusCode != http.StatusOK {
		t.Fatalf("home status = %d, want 200", good.StatusCode)
	}
	var home Home
	if err := json.NewDecoder(good.Body).Decode(&home); err != nil {
		t.Fatalf("decode home: %v", err)
	}
	if home.ChildID != testChild || home.Attendance.Percent != 91 || len(home.FeeItems) != 1 || home.FeeItems[0].AmountMinor != 1200000 {
		t.Fatalf("home = %+v", home)
	}

	// A token for one guardian cannot read another guardian's query.
	otherGuardian := "55555555-5555-4555-8555-555555555555"
	req, _ = http.NewRequest(http.MethodGet, ts.URL+"/v1/parent/home?guardianId="+otherGuardian+"&childId="+testChild, nil)
	req.Header.Set(parentSessionHdr, session.Token)
	denied, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("home other guardian: %v", err)
	}
	_ = denied.Body.Close()
	if denied.StatusCode != http.StatusForbidden {
		t.Fatalf("other guardian status = %d, want 403", denied.StatusCode)
	}

	// An unlinked child is refused by the store.
	otherChild := "66666666-6666-4666-8666-666666666666"
	req, _ = http.NewRequest(http.MethodGet, ts.URL+"/v1/parent/home?guardianId="+testGuardian+"&childId="+otherChild, nil)
	req.Header.Set(parentSessionHdr, session.Token)
	unlinked, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("home unlinked child: %v", err)
	}
	_ = unlinked.Body.Close()
	if unlinked.StatusCode != http.StatusForbidden {
		t.Fatalf("unlinked child status = %d, want 403", unlinked.StatusCode)
	}

	// A bad token maps to 401 parent_session_invalid.
	req, _ = http.NewRequest(http.MethodGet, homeURL, nil)
	req.Header.Set(parentSessionHdr, "not-a-session")
	invalid, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("home bad token: %v", err)
	}
	_ = invalid.Body.Close()
	if invalid.StatusCode != http.StatusUnauthorized {
		t.Fatalf("bad token status = %d, want 401", invalid.StatusCode)
	}
}

func TestParentStoreErrorIsHonest(t *testing.T) {
	if _, err := NewServer(nil, nil); !errors.Is(err, ErrStore) {
		t.Fatalf("nil store err = %v, want ErrStore", err)
	}
	store := seedFakeStore()
	store.homeErr = ErrStore
	ts := newTestServer(t, store)
	defer ts.Close()

	// Activate first so a session exists.
	body, _ := json.Marshal(map[string]string{"schoolCode": "sch-1", "activationCode": "ACT-123456", "pin": "1234"})
	resp, err := http.Post(ts.URL+"/v1/parent/activate", "application/json", bytes.NewReader(body))
	if err != nil {
		t.Fatalf("activate: %v", err)
	}
	var session Session
	_ = json.NewDecoder(resp.Body).Decode(&session)
	_ = resp.Body.Close()

	req, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/parent/home?guardianId="+testGuardian+"&childId="+testChild, nil)
	req.Header.Set(parentSessionHdr, session.Token)
	got, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("home: %v", err)
	}
	_ = got.Body.Close()
	if got.StatusCode != http.StatusServiceUnavailable {
		t.Fatalf("store unavailable status = %d, want 503", got.StatusCode)
	}
}
