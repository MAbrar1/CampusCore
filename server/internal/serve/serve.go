// Package serve runs an HTTP server with safe timeouts and graceful shutdown,
// and provides health/readiness handlers driven by registered checkers.
package serve

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

// Checker reports whether one dependency is ready.
type Checker func(ctx context.Context) error

// Health returns /healthz (liveness) and /readyz (503 until all checkers pass).
func Health(mux *http.ServeMux, service string, checks map[string]Checker) {
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]string{"status": "ok", "service": service})
	})
	mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		failed := []string{}
		for name, c := range checks {
			if err := c(ctx); err != nil {
				failed = append(failed, name)
			}
		}
		w.Header().Set("Content-Type", "application/json")
		if len(checks) == 0 || len(failed) > 0 {
			w.WriteHeader(http.StatusServiceUnavailable)
			reason := "no_adapters_registered"
			if len(failed) > 0 {
				reason = "adapters_not_ready"
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"status": "not_ready", "reason": reason, "failed": failed})
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]string{"status": "ready"})
	})
}

// Run serves until SIGINT/SIGTERM then shuts down within 10 seconds.
func Run(addr string, h http.Handler, log *slog.Logger) error {
	srv := &http.Server{Addr: addr, Handler: h, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 15 * time.Second,
		WriteTimeout: 30 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16 << 10}
	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)
	errc := make(chan error, 1)
	go func() {
		log.Info("listening", "addr", addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errc <- err
		}
	}()
	select {
	case err := <-errc:
		return err
	case <-stop:
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return srv.Shutdown(ctx)
}
