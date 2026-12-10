// CampusCore Edge Node bootstrap. It does NOT implement LAN sync yet and reports
// "bootstrap_only" so no operator mistakes it for a working branch authority.
package main

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"os"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/serve"
)

var Version = "dev"

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	mux := http.NewServeMux()
	serve.Health(mux, "campuscore-edge", nil)
	mux.HandleFunc("GET /v1/meta", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]string{"service": "campuscore-edge", "version": Version, "mode": "bootstrap_only"})
	})
	addr := os.Getenv("CAMPUSCORE_EDGE_ADDR")
	if addr == "" {
		addr = "127.0.0.1:8081"
	}
	if err := serve.Run(addr, httpx.Chain(mux, log, nil, 1<<20), log); err != nil {
		log.Error("edge stopped", "error", err)
		os.Exit(1)
	}
}
