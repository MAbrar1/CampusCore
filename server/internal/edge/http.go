package edge

import (
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strings"
)

const (
	maxBodyBytes = 4 << 20
	maxBatch     = 100
)

type pushRequest struct {
	TenantID   string      `json:"tenantId"`
	DeviceID   string      `json:"deviceId"`
	Operations []Operation `json:"operations"`
}

type pushResponse struct {
	Results []Result `json:"results"`
	Mode    Mode     `json:"mode"`
	Pending int      `json:"pending"`
}

type relayResponse struct {
	Forwarded int  `json:"forwarded"`
	Pending   int  `json:"pending"`
	Mode      Mode `json:"mode"`
}

type Server struct {
	svc *Service
	log *slog.Logger
}

func NewServer(svc *Service) (*Server, error) {
	if svc == nil {
		return nil, errors.New("edge: a service is required")
	}
	return &Server{svc: svc, log: svc.Logger}, nil
}

func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/edge/push", s.push)
	mux.HandleFunc("POST /v1/edge/relay", s.relay)
	mux.HandleFunc("GET /v1/edge/status", s.status)
}

func (s *Server) push(w http.ResponseWriter, r *http.Request) {
	if s.svc.Signer == nil {
		writeProblem(w, http.StatusServiceUnavailable, "receipt_signing_not_configured",
			"Receipt signing is not configured on this node.")
		return
	}
	var req pushRequest
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request",
			"Body must be a JSON object with known fields.")
		return
	}
	req.TenantID = strings.TrimSpace(req.TenantID)
	req.DeviceID = strings.TrimSpace(req.DeviceID)
	if len(req.Operations) == 0 || len(req.Operations) > maxBatch {
		writeProblem(w, http.StatusBadRequest, "invalid_batch",
			"operations must contain between 1 and 100 entries.")
		return
	}

	results, err := s.svc.Push(r.Context(), req.TenantID, req.DeviceID, req.Operations)
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_operation", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, pushResponse{
		Results: results,
		Mode:    Ladder(false, true, false),
		Pending: s.svc.Store.PendingCount(),
	})
}

func (s *Server) relay(w http.ResponseWriter, r *http.Request) {
	if s.svc.Forwarder == nil {
		writeProblem(w, http.StatusServiceUnavailable, "cloud_not_configured",
			"The cloud forwarding address is not configured.")
		return
	}
	forwarded, err := s.svc.Relay(r.Context())
	if err != nil {
		writeProblem(w, http.StatusServiceUnavailable, "cloud_unreachable",
			"The cloud did not accept the relay. Operations stay queued and durable.")
		return
	}
	writeJSON(w, http.StatusOK, relayResponse{
		Forwarded: forwarded,
		Pending:   s.svc.Store.PendingCount(),
		Mode:      s.svc.Status().Mode,
	})
}

func (s *Server) status(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, s.svc.Status())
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
