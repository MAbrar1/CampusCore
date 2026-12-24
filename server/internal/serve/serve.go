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
	"slices"
	"strings"
	"syscall"
	"time"
)

const (
	defaultReadinessTimeout = 2 * time.Second
	defaultShutdownTimeout  = 10 * time.Second
)

// Checker reports whether one dependency is ready.
type Checker func(ctx context.Context) error

// Health registers /healthz (liveness) and /readyz (503 until all checkers pass).
func Health(mux *http.ServeMux, service string, checks map[string]Checker) {
	if mux == nil {
		return
	}

	svcName := strings.TrimSpace(service)
	if svcName == "" {
		svcName = "service"
	}

	// Snapshot checker names and handlers so callers mutating the map later cannot race.
	names := make([]string, 0, len(checks))
	snapshot := make(map[string]Checker, len(checks))
	for name, chk := range checks {
		trimmed := strings.TrimSpace(name)
		if trimmed == "" {
			continue
		}
		names = append(names, trimmed)
		snapshot[trimmed] = chk
	}
	slices.Sort(names)

	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusOK)
		_ = json.NewEncoder(w).Encode(map[string]string{
			"status":  "ok",
			"service": svcName,
		})
	})

	mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), defaultReadinessTimeout)
		defer cancel()

		failed := make([]string, 0, len(names))
		for _, name := range names {
			chk := snapshot[name]
			if chk == nil {
				failed = append(failed, name)
				continue
			}
			if err := chk(ctx); err != nil {
				failed = append(failed, name)
			}
		}

		w.Header().Set("Content-Type", "application/json")
		if len(names) == 0 || len(failed) > 0 {
			w.WriteHeader(http.StatusServiceUnavailable)
			reason := "no_adapters_registered"
			if len(failed) > 0 {
				reason = "adapters_not_ready"
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"status": "not_ready",
				"reason": reason,
				"failed": failed,
			})
			return
		}

		w.WriteHeader(http.StatusOK)
		_ = json.NewEncoder(w).Encode(map[string]string{
			"status": "ready",
		})
	})
}

// Run serves until SIGINT/SIGTERM then shuts down within 10 seconds.
func Run(addr string, h http.Handler, log *slog.Logger) error {
	return RunContext(context.Background(), addr, h, log)
}

// RunContext serves until ctx is cancelled or SIGINT/SIGTERM arrives, then shuts down
// gracefully within 10 seconds.
func RunContext(ctx context.Context, addr string, h http.Handler, log *slog.Logger) error {
	if ctx == nil {
		ctx = context.Background()
	}
	if log == nil {
		log = slog.Default()
	}
	if h == nil {
		h = http.NotFoundHandler()
	}

	srv := &http.Server{
		Addr:              addr,
		Handler:           h,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    16 << 10,
	}

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)
	defer signal.Stop(stop)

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
	case <-ctx.Done():
	case <-stop:
	}

	shutdownCtx, cancel := context.WithTimeout(context.Background(), defaultShutdownTimeout)
	defer cancel()

	if err := srv.Shutdown(shutdownCtx); err != nil {
		_ = srv.Close()
		return err
	}
	return nil
}
