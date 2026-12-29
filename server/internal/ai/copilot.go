package ai

// Thread is one saved copilot conversation. Messages are loaded on detail
// reads; list reads leave them empty.
type Thread struct {
	ID        string    `json:"id"`
	Title     string    `json:"title"`
	CreatedBy string    `json:"createdBy"`
	CreatedAt string    `json:"createdAt"`
	UpdatedAt string    `json:"updatedAt"`
	Messages  []Message `json:"messages,omitempty"`
}

// Message is one append-only line in a copilot thread. The body holds scrubbed
// question text or an answer card; it never holds raw personal data.
type Message struct {
	ID   string         `json:"id"`
	Role string         `json:"role"`
	Body map[string]any `json:"body"`
	At   string         `json:"at"`
}

// CopilotAnswer is the answer card for one local-rules semantic question.
type CopilotAnswer struct {
	Metric     string            `json:"metric"`
	Filters    map[string]string `json:"filters"`
	Limit      int               `json:"limit"`
	Sources    []string          `json:"sources"`
	Columns    []string          `json:"columns"`
	Rows       [][]any           `json:"rows"`
	RowCount   int               `json:"rowCount"`
	Confidence int               `json:"confidence"`
	Why        []string          `json:"why"`
	Fallback   string            `json:"fallback"`
}

// CopilotAskInput is one plain-language question in a branch or thread.
type CopilotAskInput struct {
	BranchID string `json:"branchId"`
	ThreadID string `json:"threadId,omitempty"`
	Question string `json:"question"`
}

// CopilotAskResult returns the saved thread and the new answer card.
type CopilotAskResult struct {
	Thread Thread        `json:"thread"`
	Answer CopilotAnswer `json:"answer"`
}
