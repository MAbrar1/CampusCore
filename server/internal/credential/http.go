package credential

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const (
	ActionRead  = "credentials.read"
	ActionWrite = "credentials.write"
	ActionGate  = "gate.scan"

	defaultCredentialLifetime = 24 * time.Hour
	maxBodyBytes              = 1 << 20
)

// IssueInput asks the credential service to issue one credential.
type IssueInput struct {
	BranchID    string
	SubjectKind string
	SubjectID   string
	Audience    string
	ExpiresAt   time.Time
	ValidFor    time.Duration
	State       State
	Actor       string
	Reason      string
}

// TransitionInput asks the credential service to move one credential through
// the state machine.
type TransitionInput struct {
	BranchID string
	ToState  State
	Actor    string
	Reason   string
}

// ReissueInput asks the credential service to replace an existing credential.
type ReissueInput struct {
	BranchID  string
	ExpiresAt time.Time
	ValidFor  time.Duration
	Actor     string
	Reason    string
}

// IssueResult is the record plus the one-time sealed token.
type IssueResult struct {
	Credential
	Token string `json:"token"`
}

// CredentialView is a credential with its append-only lifecycle history.
type CredentialView struct {
	Credential
	History []Event `json:"history"`
}

// Service issues, reissues and revokes credentials over a Store and keyring.
type Service struct {
	Store    Store
	Keys     *Keyring
	Audience string
	Now      func() time.Time
	NewRef   func() string
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) newRef() string {
	if s != nil && s.NewRef != nil {
		if ref := strings.TrimSpace(s.NewRef()); ref != "" {
			return ref
		}
	}
	return "cred-" + newOpaqueID()
}

func validateCredentialScope(tenantID, branchID, ref string) (string, string, string, error) {
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	credRef := strings.TrimSpace(ref)
	if tenant == "" || branch == "" || credRef == "" {
		return "", "", "", ErrInvalid
	}
	return tenant, branch, credRef, nil
}

func validateSubject(kind, subjectID string) (string, string, error) {
	k := strings.ToLower(strings.TrimSpace(kind))
	id := strings.TrimSpace(subjectID)
	if id == "" {
		return "", "", ErrInvalid
	}
	if k != "student" && k != "staff" {
		return "", "", ErrInvalid
	}
	return k, id, nil
}

func (s *Service) tokenFor(tenantID string, cred Credential) (string, error) {
	claims := Claims{
		CredRef:       cred.CredRef,
		SubjectKind:   cred.SubjectKind,
		StatusVersion: cred.Version,
		Branch:        cred.BranchID,
	}
	if cred.SubjectKind == "staff" {
		claims.StaffID = cred.SubjectID
	} else {
		claims.StudentID = cred.SubjectID
	}
	return Issue(s.Keys, tenantID, cred.Audience, claims, cred.IssuedAt, cred.ExpiresAt)
}

// Issue creates one credential in draft or issued state and returns its token.
func (s *Service) Issue(ctx context.Context, tenantID string, in IssueInput) (IssueResult, error) {
	if s == nil || s.Store == nil || s.Keys == nil {
		return IssueResult{}, ErrNotReady
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(in.BranchID)
	if tenant == "" || branch == "" {
		return IssueResult{}, ErrInvalid
	}
	kind, subjectID, err := validateSubject(in.SubjectKind, in.SubjectID)
	if err != nil {
		return IssueResult{}, err
	}
	state := in.State
	if state == "" {
		state = StateIssued
	}
	if state != StateDraft && state != StateIssued {
		return IssueResult{}, fmtInvalid("initial state must be draft or issued")
	}
	audience := strings.TrimSpace(in.Audience)
	if audience == "" {
		audience = strings.TrimSpace(s.Audience)
	}
	if audience == "" {
		audience = "gate"
	}
	at := s.now()
	expires := in.ExpiresAt.UTC()
	if in.ExpiresAt.IsZero() {
		lifetime := in.ValidFor
		if lifetime <= 0 {
			lifetime = defaultCredentialLifetime
		}
		expires = at.Add(lifetime)
	}
	if !expires.After(at) {
		return IssueResult{}, fmtInvalid("expiresAt must be in the future")
	}
	cred := Credential{
		ID: newOpaqueID(), TenantID: tenant, BranchID: branch,
		CredRef: s.newRef(), SubjectKind: kind, SubjectID: subjectID,
		Audience: audience, Version: 1, State: state,
		IssuedAt: at, ExpiresAt: expires, KeyID: s.Keys.Active, UpdatedAt: at,
	}
	token, err := s.tokenFor(tenant, cred)
	if err != nil {
		return IssueResult{}, err
	}
	event := Event{
		ID: newOpaqueID(), CredRef: cred.CredRef, ToState: state, Version: 1,
		Actor: strings.TrimSpace(in.Actor), Reason: strings.TrimSpace(in.Reason), RecordedAt: at,
	}
	if err := s.Store.Create(ctx, tenant, cred, event); err != nil {
		return IssueResult{}, err
	}
	return IssueResult{Credential: cred, Token: token}, nil
}

// Transition moves one credential through an allowed state transition.
func (s *Service) Transition(ctx context.Context, tenantID, credRef string, in TransitionInput) (Credential, error) {
	if s == nil || s.Store == nil {
		return Credential{}, ErrNotReady
	}
	tenant, branch, ref, err := validateCredentialScope(tenantID, in.BranchID, credRef)
	if err != nil {
		return Credential{}, err
	}
	toState := State(strings.ToLower(strings.TrimSpace(string(in.ToState))))
	if toState == "" {
		return Credential{}, fmtInvalid("toState is required")
	}
	reason := strings.TrimSpace(in.Reason)
	if (toState == StateRevoked || toState == StateReplaced) && reason == "" {
		return Credential{}, fmtInvalid("reason is required for this state")
	}
	current, err := s.Store.Get(ctx, tenant, ref)
	if err != nil {
		return Credential{}, err
	}
	if current.BranchID != branch {
		return Credential{}, ErrNotFound
	}
	if !CanTransition(current.State, toState) {
		return Credential{}, ErrConflict
	}
	return s.Store.Update(ctx, tenant, ref, current.State, toState, strings.TrimSpace(in.Actor), reason, s.now())
}

// Revoke moves one credential to revoked and adds it to the revocation list.
func (s *Service) Revoke(ctx context.Context, tenantID, credRef string, in TransitionInput) (Credential, error) {
	in.ToState = StateRevoked
	return s.Transition(ctx, tenantID, credRef, in)
}

// Reissue replaces an existing credential with a new version and opaque ref.
// The previous ref is marked replaced and enters the revocation list so a cache
// refresh rejects tokens that still carry it.
func (s *Service) Reissue(ctx context.Context, tenantID, credRef string, in ReissueInput) (IssueResult, error) {
	if s == nil || s.Store == nil || s.Keys == nil {
		return IssueResult{}, ErrNotReady
	}
	tenant, branch, ref, err := validateCredentialScope(tenantID, in.BranchID, credRef)
	if err != nil {
		return IssueResult{}, err
	}
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		return IssueResult{}, fmtInvalid("reason is required for reissue")
	}
	current, err := s.Store.Get(ctx, tenant, ref)
	if err != nil {
		return IssueResult{}, err
	}
	if current.BranchID != branch {
		return IssueResult{}, ErrNotFound
	}
	if current.State == StateRevoked || current.State == StateReplaced {
		return IssueResult{}, ErrConflict
	}
	at := s.now()
	expires := in.ExpiresAt.UTC()
	if in.ExpiresAt.IsZero() {
		lifetime := in.ValidFor
		if lifetime <= 0 {
			lifetime = current.ExpiresAt.Sub(current.IssuedAt)
			if lifetime <= 0 {
				lifetime = defaultCredentialLifetime
			}
		}
		expires = at.Add(lifetime)
	}
	if !expires.After(at) {
		return IssueResult{}, fmtInvalid("expiresAt must be in the future")
	}
	next := Credential{
		ID: newOpaqueID(), TenantID: tenant, BranchID: branch,
		CredRef: s.newRef(), SubjectKind: current.SubjectKind, SubjectID: current.SubjectID,
		Audience: current.Audience, Version: current.Version + 1, State: StateIssued,
		IssuedAt: at, ExpiresAt: expires, KeyID: s.Keys.Active, UpdatedAt: at,
	}
	token, err := s.tokenFor(tenant, next)
	if err != nil {
		return IssueResult{}, err
	}
	if err := s.Store.Reissue(ctx, tenant, ref, next, strings.TrimSpace(in.Actor), reason, at); err != nil {
		return IssueResult{}, err
	}
	return IssueResult{Credential: next, Token: token}, nil
}

// Get returns one credential and its lifecycle history.
func (s *Service) Get(ctx context.Context, tenantID, branchID, credRef string) (CredentialView, error) {
	if s == nil || s.Store == nil {
		return CredentialView{}, ErrNotReady
	}
	tenant, branch, ref, err := validateCredentialScope(tenantID, branchID, credRef)
	if err != nil {
		return CredentialView{}, err
	}
	cred, err := s.Store.Get(ctx, tenant, ref)
	if err != nil {
		return CredentialView{}, err
	}
	if cred.BranchID != branch {
		return CredentialView{}, ErrNotFound
	}
	history, err := s.Store.History(ctx, tenant, ref)
	if err != nil {
		return CredentialView{}, err
	}
	return CredentialView{Credential: cred, History: history}, nil
}

// Revocations returns the tenant (or branch-scoped) revocation list.
func (s *Service) Revocations(ctx context.Context, tenantID, branchID string, sinceVersion int64) (RevocationList, error) {
	if s == nil || s.Store == nil {
		return RevocationList{}, ErrNotReady
	}
	tenant := strings.TrimSpace(tenantID)
	if tenant == "" {
		return RevocationList{}, ErrInvalid
	}
	return s.Store.RevocationList(ctx, tenant, strings.TrimSpace(branchID), sinceVersion)
}

func fmtInvalid(detail string) error {
	return fmtErrorf("%w: %s", ErrInvalid, detail)
}

// Server mounts the credential routes.
type Server struct {
	Service *Service
	log     *slog.Logger
}

// NewServer needs a configured service.
func NewServer(svc *Service, logger *slog.Logger) (*Server, error) {
	if svc == nil || svc.Store == nil {
		return nil, ErrNotReady
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{Service: svc, log: logger}, nil
}

// Mount registers the credential routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/credentials/issue", s.issue)
	mux.HandleFunc("GET /v1/credentials/revocations", s.revocations)
	mux.HandleFunc("POST /v1/credentials/{credentialRef}/transition", s.transition)
	mux.HandleFunc("POST /v1/credentials/{credentialRef}/revoke", s.revoke)
	mux.HandleFunc("POST /v1/credentials/{credentialRef}/reissue", s.reissue)
	mux.HandleFunc("GET /v1/credentials/{credentialRef}", s.get)
}

type issueBody struct {
	BranchID        string `json:"branchId"`
	SubjectKind     string `json:"subjectKind"`
	SubjectID       string `json:"subjectId"`
	Audience        string `json:"audience"`
	ExpiresAt       string `json:"expiresAt"`
	ValidForSeconds int64  `json:"validForSeconds"`
	State           string `json:"state"`
	Reason          string `json:"reason"`
}

type transitionBody struct {
	BranchID string `json:"branchId"`
	ToState  string `json:"toState"`
	Reason   string `json:"reason"`
}

type reissueBody struct {
	BranchID        string `json:"branchId"`
	ExpiresAt       string `json:"expiresAt"`
	ValidForSeconds int64  `json:"validForSeconds"`
	Reason          string `json:"reason"`
}

type revokeBody struct {
	BranchID string `json:"branchId"`
	Reason   string `json:"reason"`
}

func (s *Server) issue(w http.ResponseWriter, r *http.Request) {
	tenant, actor, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body issueBody
	if !decode(w, r, &body) {
		return
	}
	if _, ok := branchScope(w, r, body.BranchID); !ok {
		return
	}
	expires, ok := parseTime(w, body.ExpiresAt)
	if !ok {
		return
	}
	if body.ValidForSeconds < 0 {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "validForSeconds must not be negative.")
		return
	}
	result, err := s.Service.Issue(r.Context(), tenant, IssueInput{
		BranchID: body.BranchID, SubjectKind: body.SubjectKind, SubjectID: body.SubjectID,
		Audience: body.Audience, ExpiresAt: expires,
		ValidFor: time.Duration(body.ValidForSeconds) * time.Second,
		State:    State(strings.ToLower(strings.TrimSpace(body.State))),
		Actor:    actor, Reason: body.Reason,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) transition(w http.ResponseWriter, r *http.Request) {
	tenant, actor, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body transitionBody
	if !decode(w, r, &body) {
		return
	}
	if _, ok := branchScope(w, r, body.BranchID); !ok {
		return
	}
	cred, err := s.Service.Transition(r.Context(), tenant, r.PathValue("credentialRef"), TransitionInput{
		BranchID: body.BranchID, ToState: State(strings.ToLower(strings.TrimSpace(body.ToState))),
		Actor: actor, Reason: body.Reason,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, cred)
}

func (s *Server) revoke(w http.ResponseWriter, r *http.Request) {
	tenant, actor, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body revokeBody
	if !decode(w, r, &body) {
		return
	}
	if _, ok := branchScope(w, r, body.BranchID); !ok {
		return
	}
	cred, err := s.Service.Revoke(r.Context(), tenant, r.PathValue("credentialRef"), TransitionInput{
		BranchID: body.BranchID, Actor: actor, Reason: body.Reason,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, cred)
}

func (s *Server) reissue(w http.ResponseWriter, r *http.Request) {
	tenant, actor, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body reissueBody
	if !decode(w, r, &body) {
		return
	}
	if _, ok := branchScope(w, r, body.BranchID); !ok {
		return
	}
	expires, ok := parseTime(w, body.ExpiresAt)
	if !ok {
		return
	}
	if body.ValidForSeconds < 0 {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "validForSeconds must not be negative.")
		return
	}
	result, err := s.Service.Reissue(r.Context(), tenant, r.PathValue("credentialRef"), ReissueInput{
		BranchID: body.BranchID, ExpiresAt: expires,
		ValidFor: time.Duration(body.ValidForSeconds) * time.Second,
		Actor:    actor, Reason: body.Reason,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) get(w http.ResponseWriter, r *http.Request) {
	tenant, _, ok := s.authorize(w, r, ActionRead, ActionGate)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	view, err := s.Service.Get(r.Context(), tenant, branch, r.PathValue("credentialRef"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) revocations(w http.ResponseWriter, r *http.Request) {
	tenant, _, ok := s.authorize(w, r, ActionRead, ActionGate)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	var since int64
	if raw := strings.TrimSpace(r.URL.Query().Get("sinceVersion")); raw != "" {
		parsed, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || parsed < 0 {
			writeProblem(w, http.StatusBadRequest, "invalid_request", "sinceVersion must be a non-negative integer.")
			return
		}
		since = parsed
	}
	list, err := s.Service.Revocations(r.Context(), tenant, branch, since)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, list)
}

func (s *Server) authorize(w http.ResponseWriter, r *http.Request, actions ...string) (string, string, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", "", false
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant token is required.")
		return "", "", false
	}
	for _, action := range actions {
		decision := policy.Decide(
			&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions},
			action, policy.Resource{TenantID: p.TenantID}, policy.Entitlements{}, "",
		)
		if decision.Allow {
			return p.TenantID, p.Subject, true
		}
	}
	writeProblem(w, http.StatusForbidden, "permission_denied", "You do not have permission for this action.")
	return "", "", false
}

func branchScope(w http.ResponseWriter, r *http.Request, branchID string) (string, bool) {
	branch := strings.TrimSpace(branchID)
	if branch == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_branch", "branchId is required.")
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
	for _, allowed := range p.Branches {
		if strings.TrimSpace(allowed) == "*" || strings.EqualFold(allowed, branch) {
			return branch, true
		}
	}
	writeProblem(w, http.StatusForbidden, "branch_scope", "The token is not valid for this branch.")
	return "", false
}

func parseTime(w http.ResponseWriter, raw string) (time.Time, bool) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return time.Time{}, true
	}
	parsed, err := time.Parse(time.RFC3339Nano, trimmed)
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_time", "expiresAt must be an RFC 3339 time.")
		return time.Time{}, false
	}
	return parsed.UTC(), true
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
	switch {
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No such credential in this branch.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "state_conflict", "The credential state does not allow this action.")
	case errors.Is(err, ErrNotReady):
		writeProblem(w, http.StatusServiceUnavailable, "credential_not_configured", "Credential service is not configured on this server.")
	default:
		s.log.Error("credential failure", "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeProblem(w http.ResponseWriter, status int, code, detail string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type": "about:blank", "title": http.StatusText(status),
		"status": status, "code": code, "detail": detail,
	})
}

func fmtErrorf(format string, args ...any) error {
	return fmt.Errorf(format, args...)
}
