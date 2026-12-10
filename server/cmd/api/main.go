// CampusCore cloud API. Business routes are added behind httpx.Chain with a real
// Authenticator, tenant policy, idempotency and audit; until adapters are registered
// /readyz stays 503 so the service is never advertised as ready prematurely.
package main

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"os"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/serve"
)

// Version is injected with -ldflags "-X main.Version=...".
var Version = "dev"

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	mux := http.NewServeMux()
	serve.Health(mux, "campuscore-api", nil)
	mux.HandleFunc("GET /v1/meta", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]string{"service": "campuscore-api", "version": Version})
	})
	addr := os.Getenv("CAMPUSCORE_HTTP_ADDR")
	if addr == "" {
		addr = "127.0.0.1:8080"
	}
	if err := serve.Run(addr, httpx.Chain(mux, log, nil, 1<<20), log); err != nil {
		log.Error("server stopped", "error", err)
		os.Exit(1)
	}
}
