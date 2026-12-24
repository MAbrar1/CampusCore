// CampusCore Edge Node. It accepts branch device pushes, stores them durably and relays
// them unchanged to the cloud when the WAN is up. It never applies operations or grants
// authority; the cloud still authorises every operation.
package main

import (
	"context"
	"encoding/json"
	"log/slog"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"campuscore/server/internal/edge"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/serve"
	"campuscore/server/internal/sync"
)

const (
	serviceName   = "campuscore-edge"
	defaultAddr   = "127.0.0.1:8081"
	defaultStore  = "edge-journal.jsonl"
	relayInterval = 20 * time.Second
	maxBodyBytes  = 4 << 20 // 4 MiB: the push route enforces its own batch limit
	bootstrapMode = "bootstrap_only"
)

var Version = "dev"

type metaResponse struct {
	Service   string    `json:"service"`
	Version   string    `json:"version"`
	Mode      string    `json:"mode"`
	Authority bool      `json:"authority"`
	NodeID    string    `json:"node_id,omitempty"`
	Pending   int       `json:"pending"`
	Ladder    edge.Mode `json:"ladder"`
}

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	if err := run(log); err != nil {
		log.Error("edge stopped", "error", err)
		os.Exit(1)
	}
}

func run(log *slog.Logger) error {
	if log == nil {
		log = slog.Default()
	}

	nodeID := strings.TrimSpace(os.Getenv("CAMPUSCORE_EDGE_NODE_ID"))
	addr := strings.TrimSpace(os.Getenv("CAMPUSCORE_EDGE_ADDR"))
	if addr == "" {
		addr = defaultAddr
	}
	storePath := strings.TrimSpace(os.Getenv("CAMPUSCORE_EDGE_STORE"))
	if storePath == "" {
		storePath = filepath.Join(".", defaultStore)
	}

	store, err := edge.OpenStore(storePath)
	if err != nil {
		return err
	}
	defer store.Close()

	var signer syncapi.ReceiptSigner
	if key := strings.TrimSpace(os.Getenv("CAMPUSCORE_EDGE_RECEIPT_SIGNING_KEY")); key != "" {
		signer, err = syncapi.NewHMACSigner(
			strings.TrimSpace(os.Getenv("CAMPUSCORE_EDGE_RECEIPT_KEY_ID")),
			[]byte(key),
		)
		if err != nil {
			return err
		}
	}

	var forwarder edge.Forwarder
	if cloudURL := strings.TrimSpace(os.Getenv("CAMPUSCORE_CLOUD_SYNC_URL")); cloudURL != "" {
		forwarder = &edge.HTTPForwarder{
			URL:   cloudURL,
			Token: strings.TrimSpace(os.Getenv("CAMPUSCORE_CLOUD_TOKEN")),
		}
	}

	svc, err := edge.NewService(store, signer, forwarder, nodeID, log)
	if err != nil {
		return err
	}
	mux := http.NewServeMux()
	serve.Health(mux, serviceName, nil)
	edgeServer, err := edge.NewServer(svc)
	if err != nil {
		return err
	}
	edgeServer.Mount(mux)

	mux.HandleFunc("GET /v1/meta", func(w http.ResponseWriter, _ *http.Request) {
		status := svc.Status()
		mode := string(status.Mode)
		if signer == nil {
			mode = bootstrapMode
		}
		payload := metaResponse{
			Service:   serviceName,
			Version:   Version,
			Mode:      mode,
			Authority: false,
			NodeID:    nodeID,
			Pending:   status.Pending,
			Ladder:    status.Mode,
		}
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusOK)
		_ = json.NewEncoder(w).Encode(payload)
	})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	if forwarder != nil {
		go svc.RunRelay(ctx, relayInterval)
	}

	handler := httpx.Chain(mux, log, nil, maxBodyBytes)
	return serve.Run(addr, handler, log)
}
