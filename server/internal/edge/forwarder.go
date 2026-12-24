package edge

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

const defaultForwardTimeout = 15 * time.Second

// HTTPForwarder relays operations to the cloud push endpoint unchanged. It adds only
// transport fields: tenantId, deviceId and the bearer token. The cloud still authorises
// every operation, so the edge cannot grant authority.
type HTTPForwarder struct {
	URL    string
	Token  string
	Client *http.Client
}

func (f *HTTPForwarder) Push(ctx context.Context, tenantID, deviceID string, ops []Operation) ([]CloudResult, error) {
	if f == nil || strings.TrimSpace(f.URL) == "" {
		return nil, fmt.Errorf("edge: cloud URL is not configured")
	}
	body, err := json.Marshal(map[string]any{
		"tenantId":   tenantID,
		"deviceId":   deviceID,
		"operations": ops,
	})
	if err != nil {
		return nil, fmt.Errorf("edge: encode relay: %w", err)
	}
	client := f.Client
	if client == nil {
		client = &http.Client{Timeout: defaultForwardTimeout}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, f.URL, bytes.NewReader(body))
	if err != nil {
		return nil, fmt.Errorf("edge: relay request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")
	if strings.TrimSpace(f.Token) != "" {
		req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(f.Token))
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("edge: relay transport: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		snippet, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		return nil, fmt.Errorf("edge: cloud answered %d: %s", resp.StatusCode, strings.TrimSpace(string(snippet)))
	}
	var decoded struct {
		Results []struct {
			OperationID string `json:"operationId"`
			Disposition string `json:"disposition"`
			Receipt     string `json:"receipt"`
		} `json:"results"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 4<<20)).Decode(&decoded); err != nil {
		return nil, fmt.Errorf("edge: decode cloud answer: %w", err)
	}
	results := make([]CloudResult, 0, len(decoded.Results))
	for _, item := range decoded.Results {
		results = append(results, CloudResult{
			OperationID: item.OperationID,
			Disposition: item.Disposition,
			Receipt:     item.Receipt,
		})
	}
	return results, nil
}
