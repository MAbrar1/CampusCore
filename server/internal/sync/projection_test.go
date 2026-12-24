package syncapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
	"time"

	"campuscore/server/internal/httpx"
)

func seededStudents() []ProjectedStudent {
	base := time.Date(2026, 8, 1, 9, 0, 0, 0, time.UTC)
	return []ProjectedStudent{
		{ID: "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", BranchID: branchUUID, Name: "Ayesha Khan", AdmissionNumber: "ADM-1", UpdatedAt: base},
		{ID: "bbbbbbbb-bbbb-7bbb-8bbb-bbbbbbbbbbbb", BranchID: branchUUID, Name: "Bilal Ahmed", AdmissionNumber: "ADM-2", UpdatedAt: base.Add(time.Minute)},
		{ID: "cccccccc-cccc-7ccc-8ccc-cccccccccccc", BranchID: otherUUID, Name: "Sana Malik", AdmissionNumber: "ADM-3", UpdatedAt: base.Add(2 * time.Minute)},
	}
}

func sendStudents(t *testing.T, handler http.Handler, query url.Values) (*httptest.ResponseRecorder, StudentProjection) {
	t.Helper()
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/v1/sync/projection/students?"+query.Encode(), nil)
	handler.ServeHTTP(rec, req)
	var page StudentProjection
	if rec.Code == http.StatusOK {
		if err := json.Unmarshal(rec.Body.Bytes(), &page); err != nil {
			t.Fatalf("decode: %v (%s)", err, rec.Body.String())
		}
	}
	return rec, page
}

func TestStudentProjectionPagesWithACursor(t *testing.T) {
	store := NewMemoryStore()
	store.Students = seededStudents()
	handler := newTestServer(t, store, testSigner(t))

	query := url.Values{"deviceId": {deviceUUID}, "branchId": {branchUUID}, "limit": {"1"}}
	rec, first := sendStudents(t, handler, query)
	if rec.Code != http.StatusOK {
		t.Fatalf("first page: %d %s", rec.Code, rec.Body.String())
	}
	if len(first.Students) != 1 || !first.HasMore {
		t.Fatalf("first page: %+v", first)
	}
	if first.Students[0].Name != "Ayesha Khan" || first.Students[0].AdmissionNumber != "ADM-1" {
		t.Fatalf("first row: %+v", first.Students[0])
	}
	if first.NextSince == "" || first.NextID != "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa" {
		t.Fatalf("cursor: %+v", first)
	}

	query.Set("since", first.NextSince)
	query.Set("afterId", first.NextID)
	_, second := sendStudents(t, handler, query)
	if len(second.Students) != 1 || second.HasMore || second.Students[0].Name != "Bilal Ahmed" {
		t.Fatalf("second page: %+v", second)
	}

	// The other branch is never in a scoped page.
	query.Set("since", second.NextSince)
	query.Set("afterId", second.NextID)
	_, last := sendStudents(t, handler, query)
	if len(last.Students) != 0 || last.HasMore {
		t.Fatalf("third page: %+v", last)
	}
}

func TestStudentProjectionRefusesAWiderBranch(t *testing.T) {
	store := NewMemoryStore()
	store.Students = seededStudents()
	srv, err := NewServer(store, testSigner(t), testLogger())
	if err != nil {
		t.Fatalf("server: %v", err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	principal := testPrincipal()
	principal.Admin = false
	principal.Branches = []string{branchUUID}
	scoped := httpx.Chain(mux, testLogger(), fixedAuth{principal}, 1<<20)

	rec, _ := sendStudents(t, scoped, url.Values{"deviceId": {deviceUUID}, "branchId": {otherUUID}})
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status = %d, want 403: %s", rec.Code, rec.Body.String())
	}

	// A branch-limited token must name its branch; it cannot ask for everything.
	rec, _ = sendStudents(t, scoped, url.Values{"deviceId": {deviceUUID}})
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400: %s", rec.Code, rec.Body.String())
	}

	rec, page := sendStudents(t, scoped, url.Values{"deviceId": {deviceUUID}, "branchId": {branchUUID}})
	if rec.Code != http.StatusOK || len(page.Students) != 2 {
		t.Fatalf("scoped page: %d %+v", rec.Code, page)
	}
}

func TestStudentProjectionValidation(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), testSigner(t))
	cases := map[string]url.Values{
		"device not a uuid": {"deviceId": {"not-a-uuid"}},
		"branch not a uuid": {"deviceId": {deviceUUID}, "branchId": {"nope"}},
		"bad since":         {"deviceId": {deviceUUID}, "since": {"yesterday"}},
		"bad afterId":       {"deviceId": {deviceUUID}, "afterId": {"nope"}},
		"limit zero":        {"deviceId": {deviceUUID}, "limit": {"0"}},
		"limit too large":   {"deviceId": {deviceUUID}, "limit": {"501"}},
	}
	for name, query := range cases {
		rec, _ := sendStudents(t, handler, query)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("%s: status = %d, want 400: %s", name, rec.Code, rec.Body.String())
		}
	}
}

func TestStudentProjectionNeedsAnActiveDevice(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore("someone-else\x00not-this-device"), testSigner(t))
	rec, _ := sendStudents(t, handler, url.Values{"deviceId": {deviceUUID}})
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status = %d, want 403: %s", rec.Code, rec.Body.String())
	}
}
