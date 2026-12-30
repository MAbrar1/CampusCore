// HTTP routes for owner draws (FAM-24: PF-07) and the private vault
// ciphertext endpoints. Vault routes use only the verified user id: tenant
// admin claims, branch scope and platform roles never widen vault access.
package ownerdraw

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
	"campuscore/server/internal/vault"
)

const maxBodyBytes = 256 << 10

// DeviceHeader carries the calling device id on private vault routes so a
// remotely wiped device can be refused and told to erase its local key.
const DeviceHeader = "X-Vault-Device-Id"

// Server mounts the owner-draw and private-vault routes.
type Server struct {
	Service  *Service
	Vault    vault.Store
	Security VaultSecurityStore
	log      *slog.Logger
}

func NewServer(service *Service, vaultStore vault.Store, logger *slog.Logger) (*Server, error) {
	if service == nil || service.Store == nil {
		return nil, ErrStore
	}
	if vaultStore == nil {
		return nil, rule("vault_unavailable", "The private vault is not configured on this server.")
	}
	if logger == nil {
		logger = slog.Default()
	}
	service.Vault = vaultStore
	return &Server{Service: service, Vault: vaultStore, Security: NewMemorySecurityStore(), log: logger}, nil
}

func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/private-vault/header", s.vaultHeader)
	mux.HandleFunc("POST /v1/private-vault/records", s.vaultAppend)
	mux.HandleFunc("GET /v1/private-vault/records", s.vaultList)
	mux.HandleFunc("PUT /v1/private-vault/recovery", s.putRecovery)
	mux.HandleFunc("GET /v1/private-vault/recovery", s.getRecovery)
	mux.HandleFunc("POST /v1/private-vault/devices", s.registerDevice)
	mux.HandleFunc("GET /v1/private-vault/devices", s.listDevices)
	mux.HandleFunc("POST /v1/private-vault/devices/{deviceId}/wipe", s.wipeDevice)
	mux.HandleFunc("POST /v1/owner-draws/requests", s.createRequest)
	mux.HandleFunc("GET /v1/owner-draws/requests", s.listRequests)
	mux.HandleFunc("GET /v1/owner-draws", s.listDraws)
	mux.HandleFunc("POST /v1/owner-draws/requests/{requestId}/approve", s.approve)
	mux.HandleFunc("POST /v1/owner-draws/requests/{requestId}/reject", s.reject)
}

func callerOf(r *http.Request) Caller {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		return Caller{}
	}
	perms := make(map[string]bool, len(p.Permissions))
	for _, raw := range p.Permissions {
		code := strings.TrimSpace(raw)
		if code != "" {
			perms[code] = true
		}
	}
	branches := make(map[string]bool, len(p.Branches))
	for _, raw := range p.Branches {
		branch := strings.TrimSpace(raw)
		if branch != "" {
			branches[branch] = true
		}
	}
	admin := p.Admin || perms["*"]
	return Caller{ID: p.Subject, Permissions: perms, Branches: branches, Admin: admin}
}

func (s *Server) authenticate(w http.ResponseWriter, r *http.Request) (*httpx.Principal, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return nil, false
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant user token is required.")
		return nil, false
	}
	return p, true
}

func (s *Server) authorizeDraw(w http.ResponseWriter, r *http.Request, action string) (*httpx.Principal, bool) {
	p, ok := s.authenticate(w, r)
	if !ok {
		return nil, false
	}
	if p.Admin {
		return p, true
	}
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions},
		action, policy.Resource{TenantID: p.TenantID}, policy.Entitlements{}, "",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "You do not have permission for this action.")
		return nil, false
	}
	return p, true
}

func branchScope(w http.ResponseWriter, r *http.Request, branchID string) (string, bool) {
	branch := strings.TrimSpace(branchID)
	if !isUUID(branch) {
		writeProblem(w, http.StatusBadRequest, "invalid_branch", "branchId is required and must be a valid UUID.")
		return "", false
	}
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", false
	}
	if p.Admin || len(p.Branches) == 0 {
		return branch, true
	}
	for _, permitted := range p.Branches {
		if strings.TrimSpace(permitted) == "*" || strings.EqualFold(permitted, branch) {
			return branch, true
		}
	}
	writeProblem(w, http.StatusForbidden, "branch_scope", "The token is not valid for this branch.")
	return "", false
}

func decode(w http.ResponseWriter, r *http.Request, dst any) bool {
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must be a JSON object with known fields.")
		return false
	}
	if err := dec.Decode(&struct{}{}); !errors.Is(err, io.EOF) {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must contain one JSON object.")
		return false
	}
	return true
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	var ruleErr *RuleError
	switch {
	case errors.As(err, &ruleErr):
		writeProblem(w, http.StatusConflict, ruleErr.Code, ruleErr.Message)
	case errors.Is(err, ErrVaultHeaderMissing):
		writeProblem(w, http.StatusConflict, "vault_header_missing", "Create the private vault header first.")
	case errors.Is(err, ErrOpConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used with different data.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "state_conflict", "The record changed; reload and try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No owner draw record matches those details.")
	case errors.Is(err, ErrScope), errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(strings.TrimPrefix(err.Error(), ErrScope.Error()+": "), ErrInvalid.Error()+": "))
	case errors.Is(err, vault.ErrInvalidInput):
		writeProblem(w, http.StatusBadRequest, "invalid_request", "The vault record is invalid.")
	case errors.Is(err, ErrStore), errors.Is(err, vault.ErrStoreClosed):
		writeProblem(w, http.StatusServiceUnavailable, "ownerdraw_not_configured", "The owner draw service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("owner draw route failure", "kind", "internal")
		}
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
	}
}

type vaultHeaderInput struct {
	KeyVersion      int    `json:"keyVersion"`
	WrappedKeyCheck string `json:"wrappedKeyCheck"`
}

// guardDevice checks the optional device header. A device registered as wiped
// is refused on every vault route; an unknown device id is refused except on
// routes that register a device or fetch a recovery envelope for a new device.
func (s *Server) guardDevice(w http.ResponseWriter, r *http.Request, p *httpx.Principal, allowUnknown bool) bool {
	deviceID := strings.TrimSpace(r.Header.Get(DeviceHeader))
	if deviceID == "" || s.Security == nil {
		return true
	}
	state, found, err := s.Security.DeviceState(r.Context(), p.Subject, deviceID)
	if err != nil {
		s.fail(w, err)
		return false
	}
	if found && state == "wiped" {
		writeProblem(w, http.StatusForbidden, "device_wiped", "This device key was wiped by the vault owner. Erase the local vault and register again.")
		return false
	}
	if !found && !allowUnknown {
		writeProblem(w, http.StatusForbidden, "device_unknown", "Register this device before using the private vault.")
		return false
	}
	return true
}

func (s *Server) vaultHeader(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authenticate(w, r)
	if ok {
		// Unknown device ids may create the header before registering; wiped
		// ids are still refused.
		ok = s.guardDevice(w, r, p, true)
	}
	if !ok {
		return
	}
	if !isUUID(p.Subject) {
		writeProblem(w, http.StatusBadRequest, "invalid_subject", "The user id must be a UUID.")
		return
	}
	var body vaultHeaderInput
	if !decode(w, r, &body) {
		return
	}
	check, err := base64.StdEncoding.DecodeString(strings.TrimSpace(body.WrappedKeyCheck))
	if err != nil || len(check) == 0 || body.KeyVersion <= 0 {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "keyVersion and wrappedKeyCheck are required.")
		return
	}
	if err := s.Vault.UpsertHeader(r.Context(), p.Subject, body.KeyVersion, check); err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"saved": true, "keyVersion": body.KeyVersion})
}

type vaultRecordInput struct {
	OperationID string `json:"operationId"`
	RecordType  string `json:"recordType"`
	Ciphertext  string `json:"ciphertext"`
	Nonce       string `json:"nonce"`
	KeyVersion  int    `json:"keyVersion"`
}

var vaultTypes = map[string]bool{
	"account": true, "income": true, "expense": true, "bill": true,
	"budget": true, "loan": true, "goal": true, "note": true,
}

func (s *Server) vaultAppend(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authenticate(w, r)
	if ok {
		ok = s.guardDevice(w, r, p, false)
	}
	if !ok {
		return
	}
	if !isUUID(p.Subject) {
		writeProblem(w, http.StatusBadRequest, "invalid_subject", "The user id must be a UUID.")
		return
	}
	var body vaultRecordInput
	if !decode(w, r, &body) {
		return
	}
	recordType := strings.TrimSpace(body.RecordType)
	if !vaultTypes[recordType] || !isUUID(body.OperationID) || body.KeyVersion <= 0 {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "operationId, recordType, keyVersion, ciphertext and nonce are required.")
		return
	}
	ciphertext, cerr := base64.StdEncoding.DecodeString(strings.TrimSpace(body.Ciphertext))
	nonce, nerr := base64.StdEncoding.DecodeString(strings.TrimSpace(body.Nonce))
	if cerr != nil || nerr != nil || len(ciphertext) == 0 || len(nonce) == 0 {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "ciphertext and nonce must be base64.")
		return
	}
	err := s.Vault.Append(r.Context(), p.Subject, vault.Record{
		RecordType:        recordType,
		Ciphertext:        ciphertext,
		Nonce:             nonce,
		KeyVersion:        body.KeyVersion,
		DeviceOperationID: strings.TrimSpace(body.OperationID),
	})
	if err != nil {
		if strings.Contains(strings.ToLower(err.Error()), "foreign key") {
			s.fail(w, ErrVaultHeaderMissing)
			return
		}
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"saved": true})
}

type vaultRecordView struct {
	ID          string `json:"id"`
	RecordType  string `json:"recordType"`
	Ciphertext  string `json:"ciphertext"`
	Nonce       string `json:"nonce"`
	KeyVersion  int    `json:"keyVersion"`
	OperationID string `json:"operationId"`
	CreatedAt   string `json:"createdAt"`
}

func (s *Server) vaultList(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authenticate(w, r)
	if ok {
		ok = s.guardDevice(w, r, p, false)
	}
	if !ok {
		return
	}
	if !isUUID(p.Subject) {
		writeProblem(w, http.StatusBadRequest, "invalid_subject", "The user id must be a UUID.")
		return
	}
	records, err := s.Vault.List(r.Context(), p.Subject)
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]vaultRecordView, 0, len(records))
	for _, rec := range records {
		out = append(out, vaultRecordView{
			ID:          rec.ID,
			RecordType:  rec.RecordType,
			Ciphertext:  base64.StdEncoding.EncodeToString(rec.Ciphertext),
			Nonce:       base64.StdEncoding.EncodeToString(rec.Nonce),
			KeyVersion:  rec.KeyVersion,
			OperationID: rec.DeviceOperationID,
			CreatedAt:   rec.CreatedAt.UTC().Format(time.RFC3339),
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"records": out})
}

type recoveryInput struct {
	Ciphertext string `json:"ciphertext"`
	Nonce      string `json:"nonce"`
	KeyVersion int    `json:"keyVersion"`
}

func (s *Server) putRecovery(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authenticate(w, r)
	if ok {
		ok = s.guardDevice(w, r, p, false)
	}
	if !ok {
		return
	}
	var body recoveryInput
	if !decode(w, r, &body) {
		return
	}
	ct, cerr := base64.StdEncoding.DecodeString(strings.TrimSpace(body.Ciphertext))
	nonce, nerr := base64.StdEncoding.DecodeString(strings.TrimSpace(body.Nonce))
	if cerr != nil || nerr != nil || len(ct) == 0 || len(nonce) == 0 || body.KeyVersion <= 0 {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "ciphertext, nonce and keyVersion are required.")
		return
	}
	if err := s.Security.PutRecovery(r.Context(), p.Subject, RecoveryEnvelope{Ciphertext: ct, Nonce: nonce, KeyVersion: body.KeyVersion}); err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"saved": true, "keyVersion": body.KeyVersion})
}

func (s *Server) getRecovery(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authenticate(w, r)
	if ok {
		ok = s.guardDevice(w, r, p, true)
	}
	if !ok {
		return
	}
	env, found, err := s.Security.GetRecovery(r.Context(), p.Subject)
	if err != nil {
		s.fail(w, err)
		return
	}
	if !found {
		writeProblem(w, http.StatusNotFound, "recovery_not_found", "No recovery envelope is saved for this vault.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ciphertext": base64.StdEncoding.EncodeToString(env.Ciphertext),
		"nonce":      base64.StdEncoding.EncodeToString(env.Nonce),
		"keyVersion": env.KeyVersion,
		"updatedAt":  env.UpdatedAt,
	})
}

type deviceInput struct {
	DeviceID   string `json:"deviceId"`
	DeviceName string `json:"deviceName"`
}

type deviceView struct {
	DeviceID   string `json:"deviceId"`
	DeviceName string `json:"deviceName"`
	State      string `json:"state"`
	CreatedAt  string `json:"createdAt"`
	LastSeenAt string `json:"lastSeenAt"`
	WipedAt    string `json:"wipedAt,omitempty"`
}

func viewDevice(d VaultDevice) deviceView {
	return deviceView{DeviceID: d.DeviceID, DeviceName: d.DeviceName, State: d.State, CreatedAt: d.CreatedAt, LastSeenAt: d.LastSeenAt, WipedAt: d.WipedAt}
}

func (s *Server) registerDevice(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authenticate(w, r)
	if ok {
		ok = s.guardDevice(w, r, p, true)
	}
	if !ok {
		return
	}
	var body deviceInput
	if !decode(w, r, &body) {
		return
	}
	deviceID := strings.TrimSpace(body.DeviceID)
	if header := strings.TrimSpace(r.Header.Get(DeviceHeader)); header != "" && header != deviceID {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "The device header and body must name the same device.")
		return
	}
	dev, err := s.Security.RegisterDevice(r.Context(), p.Subject, deviceID, body.DeviceName)
	if err != nil {
		s.fail(w, err)
		return
	}
	if dev.State == "wiped" {
		writeProblem(w, http.StatusForbidden, "device_wiped", "This device key was wiped by the vault owner. Erase the local vault and register again.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"device": viewDevice(dev)})
}

func (s *Server) listDevices(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authenticate(w, r)
	if ok {
		ok = s.guardDevice(w, r, p, false)
	}
	if !ok {
		return
	}
	devices, err := s.Security.ListDevices(r.Context(), p.Subject)
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]deviceView, 0, len(devices))
	for _, d := range devices {
		out = append(out, viewDevice(d))
	}
	writeJSON(w, http.StatusOK, map[string]any{"devices": out})
}

func (s *Server) wipeDevice(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authenticate(w, r)
	if ok {
		ok = s.guardDevice(w, r, p, false)
	}
	if !ok {
		return
	}
	deviceID := strings.TrimSpace(r.PathValue("deviceId"))
	if deviceID == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "deviceId is required.")
		return
	}
	dev, err := s.Security.WipeDevice(r.Context(), p.Subject, deviceID, time.Now().UTC())
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"device": viewDevice(dev)})
}

func (s *Server) createRequest(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorizeDraw(w, r, ActionPost)
	if !ok {
		return
	}
	var body CreateRequestJSON
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	ct, cerr := base64.StdEncoding.DecodeString(strings.TrimSpace(body.CiphertextB64))
	nonce, nerr := base64.StdEncoding.DecodeString(strings.TrimSpace(body.NonceB64))
	if cerr != nil || nerr != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "ciphertext and nonce must be base64.")
		return
	}
	req, err := s.Service.CreateRequest(r.Context(), p.TenantID, branch, callerOf(r), CreateInput{
		BranchID: branch, OperationID: body.OperationID, Direction: body.Direction,
		AmountMinor: body.AmountMinor, Currency: body.Currency, Purpose: body.Purpose,
		VaultRef: body.VaultRef, Ciphertext: ct, Nonce: nonce, KeyVersion: body.KeyVersion,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, CreateResult{Request: req})
}

func (s *Server) listRequests(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorizeDraw(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	items, err := s.Service.Requests(r.Context(), p.TenantID, branch, callerOf(r))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"requests": items})
}

func (s *Server) listDraws(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorizeDraw(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	items, err := s.Service.List(r.Context(), p.TenantID, branch, callerOf(r))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"draws": items})
}

func (s *Server) approve(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorizeDraw(w, r, ActionPost)
	if !ok {
		return
	}
	var body DecisionInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	res, err := s.Service.Approve(r.Context(), p.TenantID, branch, r.PathValue("requestId"), callerOf(r), DecisionInput{BranchID: branch, OperationID: body.OperationID})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, res)
}

func (s *Server) reject(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorizeDraw(w, r, ActionPost)
	if !ok {
		return
	}
	var body DecisionInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	res, err := s.Service.Reject(r.Context(), p.TenantID, branch, r.PathValue("requestId"), callerOf(r), DecisionInput{BranchID: branch, OperationID: body.OperationID})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, res)
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if v != nil {
		_ = json.NewEncoder(w).Encode(v)
	}
}

func writeProblem(w http.ResponseWriter, status int, code, detail string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type": "about:blank", "title": http.StatusText(status),
		"status": status, "code": code, "detail": detail,
	})
}
