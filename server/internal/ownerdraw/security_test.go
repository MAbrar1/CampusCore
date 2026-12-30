package ownerdraw

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"campuscore/server/internal/httpx"
)

func callDevice(t *testing.T, h http.Handler, method, path, body, deviceID string) (int, map[string]any, string) {
	t.Helper()
	var reader io.Reader
	if body != "" {
		reader = bytes.NewBufferString(body)
	}
	req := httptest.NewRequest(method, path, reader)
	if deviceID != "" {
		req.Header.Set(DeviceHeader, deviceID)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out map[string]any
	if rec.Body.Len() > 0 {
		_ = json.Unmarshal(rec.Body.Bytes(), &out)
	}
	return rec.Code, out, rec.Body.String()
}

func TestHTTPRecoveryEnvelopeRotationAndIsolation(t *testing.T) {
	svc, _, v := testService()
	ownerPrincipal := &httpx.Principal{Subject: testOwner, TenantID: testTenant, Branches: []string{testBranch}, Roles: []string{"tenant_admin"}, Permissions: []string{ActionRead, ActionPost}, Admin: true}
	acctPrincipal := &httpx.Principal{Subject: testAcct, TenantID: testTenant, Branches: []string{testBranch}, Roles: []string{"accountant"}, Permissions: []string{ActionRead, ActionPost}}
	ownerH := httpHandler(t, ownerPrincipal, svc, v)
	acctH := httpHandler(t, acctPrincipal, svc, v)
	ct1 := base64.StdEncoding.EncodeToString([]byte("recovery-envelope-one"))
	nonce1 := base64.StdEncoding.EncodeToString([]byte("123456789012"))
	ct2 := base64.StdEncoding.EncodeToString([]byte("recovery-envelope-two"))
	nonce2 := base64.StdEncoding.EncodeToString([]byte("654321098765"))

	if code, _, body := call(t, ownerH, "PUT", "/v1/private-vault/recovery", `{"ciphertext":"`+ct1+`","nonce":"`+nonce1+`","keyVersion":1}`); code != http.StatusOK {
		t.Fatalf("put recovery: %d %s", code, body)
	}
	code, out, body := call(t, ownerH, "GET", "/v1/private-vault/recovery", "")
	if code != http.StatusOK || out["ciphertext"] != ct1 || out["nonce"] != nonce1 {
		t.Fatalf("get recovery: %d %s", code, body)
	}
	// Another user cannot read the owner's recovery envelope.
	if code, out, _ := call(t, acctH, "GET", "/v1/private-vault/recovery", ""); code != http.StatusNotFound || len(out) == 0 {
		t.Fatalf("other user read recovery: %d %+v", code, out)
	}
	// Rotation replaces the row; the old envelope is no longer returned.
	if code, _, body := call(t, ownerH, "PUT", "/v1/private-vault/recovery", `{"ciphertext":"`+ct2+`","nonce":"`+nonce2+`","keyVersion":2}`); code != http.StatusOK {
		t.Fatalf("rotate recovery: %d %s", code, body)
	}
	code, out, body = call(t, ownerH, "GET", "/v1/private-vault/recovery", "")
	if code != http.StatusOK || out["ciphertext"] != ct2 || out["nonce"] != nonce2 || out["keyVersion"].(float64) != 2 {
		t.Fatalf("rotated recovery: %d %s", code, body)
	}
	if strings.Contains(body, ct1) {
		t.Fatal("old recovery envelope still returned")
	}
}

func TestHTTPDeviceRegistrationRemoteWipeAndGuard(t *testing.T) {
	svc, _, v := testService()
	ownerPrincipal := &httpx.Principal{Subject: testOwner, TenantID: testTenant, Branches: []string{testBranch}, Roles: []string{"tenant_admin"}, Permissions: []string{ActionRead, ActionPost}, Admin: true}
	acctPrincipal := &httpx.Principal{Subject: testAcct, TenantID: testTenant, Branches: []string{testBranch}, Roles: []string{"accountant"}, Permissions: []string{ActionRead, ActionPost}}
	ownerH := httpHandler(t, ownerPrincipal, svc, v)
	acctH := httpHandler(t, acctPrincipal, svc, v)
	first := "11111111-aaaa-4aaa-8aaa-111111111111"
	second := "22222222-bbbb-4bbb-8bbb-222222222222"

	check := base64.StdEncoding.EncodeToString([]byte{1, 2, 3})
	if code, _, body := callDevice(t, ownerH, "GET", "/v1/private-vault/records", "", first); code != http.StatusForbidden || !strings.Contains(body, "device_unknown") {
		t.Fatalf("unregistered device must be refused on vault records: %d %s", code, body)
	}
	if code, _, body := callDevice(t, ownerH, "POST", "/v1/private-vault/header", `{"keyVersion":1,"wrappedKeyCheck":"`+check+`"}`, first); code != http.StatusCreated {
		t.Fatalf("header create allows an unknown device before registration: %d %s", code, body)
	}
	if code, out, body := callDevice(t, ownerH, "POST", "/v1/private-vault/devices", `{"deviceId":"`+first+`","deviceName":"Laptop"}`, first); code != http.StatusOK || out["device"].(map[string]any)["state"] != "active" {
		t.Fatalf("register first device: %d %s", code, body)
	}
	if code, _, body := callDevice(t, ownerH, "POST", "/v1/private-vault/header", `{"keyVersion":1,"wrappedKeyCheck":"`+check+`"}`, first); code != http.StatusCreated {
		t.Fatalf("registered device header route: %d %s", code, body)
	}
	if code, _, body := callDevice(t, ownerH, "POST", "/v1/private-vault/devices", `{"deviceId":"`+second+`","deviceName":"Phone"}`, second); code != http.StatusOK {
		t.Fatalf("register second device: %d %s", code, body)
	}
	if code, out, body := callDevice(t, ownerH, "GET", "/v1/private-vault/devices", "", first); code != http.StatusOK || len(out["devices"].([]any)) != 2 {
		t.Fatalf("list devices: %d %s", code, body)
	}
	// Another user sees none of the owner's devices.
	if code, out, _ := callDevice(t, acctH, "GET", "/v1/private-vault/devices", "", ""); code != http.StatusOK || len(out["devices"].([]any)) != 0 {
		t.Fatalf("other user devices: %d %+v", code, out)
	}
	// Owner wipes the phone. The phone is refused and told to erase its key.
	if code, out, body := callDevice(t, ownerH, "POST", "/v1/private-vault/devices/"+second+"/wipe", "", first); code != http.StatusOK || out["device"].(map[string]any)["state"] != "wiped" {
		t.Fatalf("wipe device: %d %s", code, body)
	}
	if code, _, body := callDevice(t, ownerH, "GET", "/v1/private-vault/records", "", second); code != http.StatusForbidden || !strings.Contains(body, "device_wiped") {
		t.Fatalf("wiped device must be refused: %d %s", code, body)
	}
	if code, _, body := callDevice(t, ownerH, "POST", "/v1/private-vault/devices", `{"deviceId":"`+second+`","deviceName":"Phone"}`, second); code != http.StatusForbidden || !strings.Contains(body, "device_wiped") {
		t.Fatalf("wiped device must not reactivate: %d %s", code, body)
	}
	// The other active device still works, and no header still works for old clients.
	if code, _, body := callDevice(t, ownerH, "GET", "/v1/private-vault/records", "", first); code != http.StatusOK {
		t.Fatalf("active device list: %d %s", code, body)
	}
	if code, _, body := call(t, ownerH, "GET", "/v1/private-vault/records", ""); code != http.StatusOK {
		t.Fatalf("no header list: %d %s", code, body)
	}
	// Wiping an unknown device is a not-found error.
	if code, _, _ := callDevice(t, ownerH, "POST", "/v1/private-vault/devices/unknown-device/wipe", "", first); code != http.StatusNotFound {
		t.Fatalf("wipe unknown device status = %d", code)
	}
}
