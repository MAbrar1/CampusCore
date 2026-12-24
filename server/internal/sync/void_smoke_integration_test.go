//go:build integration

// The quick collect and void smoke test drives the real HTTP handlers, real
// PostgreSQL stores and the real schema in the app's order: the device pushes a
// collected payment, requests a void, a non-owner approver is refused, the owner
// approves, the mirrored reversal is written, and the trail report is read back.
package syncapi

import (
	"bytes"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/fees"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/identity"
	"campuscore/server/internal/testsupport"
)

type smokeVoidAuth struct {
	tenantID string
	branchID string
}

func (a smokeVoidAuth) Authenticate(r *http.Request) (*httpx.Principal, error) {
	subject := strings.TrimSpace(r.Header.Get("X-Test-Actor"))
	if subject == "" {
		return nil, nil
	}
	roles := splitHeader(r.Header.Get("X-Test-Roles"))
	return &httpx.Principal{
		Subject:     subject,
		TenantID:    a.tenantID,
		Branches:    []string{a.branchID},
		Roles:       roles,
		Permissions: identity.TenantPermissionsFor(roles),
	}, nil
}

func splitHeader(raw string) []string {
	out := []string{}
	for _, part := range strings.Split(raw, ",") {
		if value := strings.TrimSpace(part); value != "" {
			out = append(out, value)
		}
	}
	return out
}

func smokeSeed(t *testing.T, db *sql.DB) (tenantID, branchID, studentID, deviceID string) {
	t.Helper()
	operator := testsupport.SeedOperator(t, db)
	tenantID = testsupport.SeedTenant(t, db, operator)
	branchID = testsupport.UUID()
	studentID = testsupport.UUID()
	deviceID = testsupport.UUID()

	var operatorID string
	if err := db.QueryRow(`SELECT id::text FROM platform.platform_users WHERE subject_id = $1`, operator).Scan(&operatorID); err != nil {
		t.Fatalf("operator id: %v", err)
	}
	if _, err := db.Exec(`
		INSERT INTO platform.tenant_branches
			(id, tenant_id, branch_code, branch_name, timezone_id, status, assigned_by)
		VALUES ($1::uuid, $2::uuid, $3, 'Smoke Campus', 'Asia/Karachi', 'active', $4::uuid)`,
		branchID, tenantID, "smoke-"+branchID[:8], operatorID); err != nil {
		t.Fatalf("seed platform branch: %v", err)
	}
	if _, err := db.Exec(`
		INSERT INTO school.branches (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Smoke Campus', 'Asia/Karachi', 'active')`,
		branchID, tenantID, "b-"+branchID[:8]); err != nil {
		t.Fatalf("seed school branch: %v", err)
	}
	if _, err := db.Exec(`
		INSERT INTO school.students (id, tenant_id, branch_id, admission_number, legal_name, status)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, 'Smoke Learner', 'active')`,
		studentID, tenantID, branchID, "adm-"+studentID[:8]); err != nil {
		t.Fatalf("seed student: %v", err)
	}
	keyHash := sha256.Sum256([]byte(deviceID))
	if _, err := db.Exec(`
		INSERT INTO platform.devices
			(id, tenant_id, branch_id, device_kind, public_key, public_key_sha256, status)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'windows_desktop', $4, $5, 'active')`,
		deviceID, tenantID, branchID, []byte{1, 2, 3, 4}, keyHash[:]); err != nil {
		t.Fatalf("seed device: %v", err)
	}
	return tenantID, branchID, studentID, deviceID
}

type smokeClient struct {
	t       *testing.T
	handler http.Handler
}

func (c smokeClient) do(method, path, actor, roles string, body any) (int, map[string]any) {
	c.t.Helper()
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			c.t.Fatalf("marshal %s: %v", path, err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Test-Actor", actor)
	req.Header.Set("X-Test-Roles", roles)
	rec := httptest.NewRecorder()
	c.handler.ServeHTTP(rec, req)
	var out map[string]any
	if strings.TrimSpace(rec.Body.String()) != "" {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			c.t.Fatalf("decode %s %s: %v (%s)", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func TestSmokeQuickCollectAndVoidAgainstRealAPIAndPostgres(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenantID, branchID, studentID, deviceID := smokeSeed(t, db)

	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	syncStore, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("sync store: %v", err)
	}
	defer syncStore.Close()
	syncStore.Effects = PaymentLedger{}
	signer, err := NewHMACSigner("smoke-key", []byte("smoke-receipt-signing-key-32"))
	if err != nil {
		t.Fatalf("signer: %v", err)
	}
	syncSrv, err := NewServer(syncStore, signer, log)
	if err != nil {
		t.Fatalf("sync server: %v", err)
	}

	feeStore, err := fees.NewPostgres(url)
	if err != nil {
		t.Fatalf("fee store: %v", err)
	}
	defer feeStore.Close()
	voids := &fees.VoidService{
		Store:  fees.NewAuditVoidStore(feeStore),
		Ledger: feeStore,
		Policy: fees.VoidPolicy{OwnerApprovalOnly: true},
	}
	feeSrv, err := fees.NewServer(feeStore, nil, log)
	if err != nil {
		t.Fatalf("fee server: %v", err)
	}
	feeSrv.Voids = fees.NewVoidServer(voids, log)

	mux := http.NewServeMux()
	syncSrv.Mount(mux)
	feeSrv.Mount(mux)
	client := smokeClient{
		t:       t,
		handler: httpx.Chain(mux, log, smokeVoidAuth{tenantID: tenantID, branchID: branchID}, 1<<20),
	}

	requester := testsupport.UUID()
	otherAccountant := testsupport.UUID()
	owner := testsupport.UUID()
	const requesterRoles = "fee_cashier"
	const nonOwnerRoles = "accountant"
	const ownerRoles = "tenant_admin"

	collectedAt := time.Now().UTC().Add(-time.Minute).Truncate(time.Second)
	const receiptAmount int64 = 150000
	receiptKeys := make([]string, 0, 3)

	// Three quick collects, so the report can also prove the anomaly flag.
	for i := 1; i <= 3; i++ {
		operationID := testsupport.UUID()
		payload := map[string]any{
			"schemaVersion":  1,
			"reference":      "RC-" + operationID[:8],
			"studentId":      studentID,
			"amountMinor":    receiptAmount,
			"currency":       "PKR",
			"method":         "cash",
			"lines":          []any{},
			"advanceMinor":   0,
			"collectedAt":    collectedAt.Format(time.RFC3339),
			"idempotencyKey": operationID,
		}
		push := PushRequest{
			TenantID: tenantID,
			DeviceID: deviceID,
			Operations: []PushOperation{{
				OperationID:    operationID,
				BranchID:       branchID,
				ActorID:        requester,
				EntityType:     "finance_ledger",
				EntityID:       "fee_receipt_" + operationID,
				OperationType:  "create",
				BaseRevision:   0,
				SchemaVersion:  1,
				DeviceSequence: int64(i),
				PayloadHash:    hashedHex(payloadHash(payload)),
				Payload:        payload,
			}},
		}
		code, out := client.do(http.MethodPost, "/v1/sync/push", requester, requesterRoles, push)
		if code != http.StatusOK {
			t.Fatalf("collect %d status %d: %v", i, code, out)
		}
		results, _ := out["results"].([]any)
		if len(results) != 1 {
			t.Fatalf("collect %d results = %v", i, out)
		}
		result, _ := results[0].(map[string]any)
		if result["disposition"] != DispositionAccepted || result["receipt"] == "" {
			t.Fatalf("collect %d result = %v", i, result)
		}

		receiptKey := fees.PaymentKey(operationID)
		receiptKeys = append(receiptKeys, receiptKey)

		// Request the void as the collecting accountant.
		code, request := client.do(http.MethodPost, "/v1/fees/voids/requests", requester, requesterRoles,
			map[string]any{"branchId": branchID, "receiptKey": receiptKey, "reason": "wrong class charged"})
		if code != http.StatusCreated {
			t.Fatalf("void request %d status %d: %v", i, code, request)
		}
		requestID, _ := request["id"].(string)
		if requestID == "" || request["state"] != fees.VoidPending || request["requestedBy"] != requester {
			t.Fatalf("void request %d = %v", i, request)
		}
		amount, _ := request["amountMinor"].(float64)
		if int64(amount) != receiptAmount {
			t.Fatalf("void request %d amount = %v, want %d", i, request["amountMinor"], receiptAmount)
		}

		// Owner-only policy: another accountant cannot approve it.
		code, denied := client.do(http.MethodPost, "/v1/fees/voids/decisions", otherAccountant, nonOwnerRoles,
			map[string]any{"branchId": branchID, "requestId": requestID, "decision": "approve"})
		if code != http.StatusForbidden || denied["code"] != "approver_role" {
			t.Fatalf("non-owner decision %d status %d: %v", i, code, denied)
		}

		// The owner approves; one mirrored reversal is written, original stays.
		code, approved := client.do(http.MethodPost, "/v1/fees/voids/decisions", owner, ownerRoles,
			map[string]any{"branchId": branchID, "requestId": requestID, "decision": "approve"})
		if code != http.StatusOK {
			t.Fatalf("owner decision %d status %d: %v", i, code, approved)
		}
		if approved["state"] != fees.VoidApproved || approved["decidedBy"] != owner {
			t.Fatalf("approved %d = %v", i, approved)
		}
		reversalKey, _ := approved["reversalKey"].(string)
		if reversalKey != fees.ReversalKey(receiptKey) {
			t.Fatalf("approved %d reversalKey = %q, want %q", i, reversalKey, fees.ReversalKey(receiptKey))
		}

		ctx := context.Background()
		original, err := feeStore.FindEntry(ctx, tenantID, branchID, receiptKey)
		if err != nil {
			t.Fatalf("read original %d: %v", i, err)
		}
		if original.EntryType != "payment" || original.AmountMinor != receiptAmount {
			t.Fatalf("original %d changed: %+v", i, original)
		}
		reversal, err := feeStore.FindEntry(ctx, tenantID, branchID, reversalKey)
		if err != nil {
			t.Fatalf("read reversal %d: %v", i, err)
		}
		if reversal.EntryType != fees.EntryTypeReversal || reversal.AmountMinor != -receiptAmount ||
			reversal.ReversesEntryID != original.ID {
			t.Fatalf("reversal %d = %+v", i, reversal)
		}
	}

	// The trail and report come back from the real API and the audit chain.
	code, trail := client.do(http.MethodGet,
		"/v1/fees/voids?branchId="+branchID, owner, ownerRoles, nil)
	if code != http.StatusOK {
		t.Fatalf("trail status %d: %v", code, trail)
	}
	items, _ := trail["items"].([]any)
	if len(items) != 3 {
		t.Fatalf("trail items = %d, want 3: %v", len(items), trail)
	}
	for _, raw := range items {
		item, _ := raw.(map[string]any)
		if item["state"] != fees.VoidApproved || item["reversalKey"] == "" {
			t.Fatalf("trail item = %v", item)
		}
	}
	report, _ := trail["report"].(map[string]any)
	if report["total"] != float64(3) || report["approved"] != float64(3) ||
		report["pending"] != float64(0) || report["rejected"] != float64(0) {
		t.Fatalf("report counts = %v", report)
	}
	if int64(report["voidedMinor"].(float64)) != receiptAmount*3 {
		t.Fatalf("voidedMinor = %v, want %d", report["voidedMinor"], receiptAmount*3)
	}
	if report["ownerApprovalOnly"] != true || report["flagThreshold"] != float64(3) ||
		report["windowDays"] != float64(30) {
		t.Fatalf("report policy = %v", report)
	}
	flagged, _ := report["flaggedUsers"].([]any)
	if len(flagged) != 1 || flagged[0] != requester {
		t.Fatalf("flaggedUsers = %v, want [%s]", report["flaggedUsers"], requester)
	}
	byReason, _ := report["byReason"].([]any)
	if len(byReason) == 0 {
		t.Fatalf("byReason is empty: %v", report)
	}
	firstReason, _ := byReason[0].(map[string]any)
	if firstReason["reason"] != "wrong class charged" || firstReason["count"] != float64(3) {
		t.Fatalf("byReason first = %v", firstReason)
	}
}
