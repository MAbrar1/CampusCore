// Package syncproc is the server-side core of POST /v1/sync/push. It enforces
// idempotency, per-device sequence order and the per-class conflict policy.
// Sensitive classes never use last-write-wins.
package syncproc

import (
	"strings"
	"sync"
)

type Disposition string

const (
	Accepted      Disposition = "accepted"
	Duplicate     Disposition = "duplicate"
	Conflict      Disposition = "conflict"
	Rejected      Disposition = "rejected"
	NeedsApproval Disposition = "needs_approval"
	Retryable     Disposition = "retryable"
)

// Class decides how concurrent edits to an entity type are resolved.
type Class int

const (
	AppendOnly  Class = iota // ledger, attendance events, consent, stock movements, blobs
	VersionGate              // identity, roles, marks drafts: stale base_version => conflict
	SettingGate              // settings: stale base_version => conflict, publish needs approval
)

// Policy maps entity types to conflict classes. Unknown types are rejected.
var Policy = map[string]Class{
	"finance_ledger":     AppendOnly,
	"attendance_event":   AppendOnly,
	"consent":            AppendOnly,
	"inventory_movement": AppendOnly,
	"attachment":         AppendOnly,
	"identity":           VersionGate,
	"role":               VersionGate,
	"marks":              VersionGate,
	"setting":            SettingGate,
}

type Operation struct {
	ID             string
	IdempotencyKey string
	Tenant, Branch string
	Device, Actor  string
	EntityType     string
	EntityID       string
	Action         string
	BaseVersion    int64
	DeviceSeq      int64
	PayloadHash    string
}

type Result struct {
	OpID        string
	Disposition Disposition
	Version     int64
	CommitIndex int64
	ErrCode     string
}

// State is the durable part of a processor, so a restarted server resumes at the
// same device sequence, entity revision and commit index instead of starting at zero.
type State struct {
	LastSequence map[string]int64
	Versions     map[string]int64
	CommitIndex  int64
}

// Key joins map key parts the same way the processor does. Callers that persist state
// must use it to build the keys of State.
func Key(parts ...string) string {
	return joinKey(parts...)
}

// NewFromState rebuilds a processor from durable state.
func NewFromState(s State) *Processor {
	p := New()
	for k, v := range s.LastSequence {
		p.lastSeq[k] = v
	}
	for k, v := range s.Versions {
		p.versions[k] = v
	}
	if s.CommitIndex > 0 {
		p.commit = s.CommitIndex
	}
	return p
}

// Processor holds in-memory state; production uses the PostgreSQL inbox table.
type Processor struct {
	mu       sync.Mutex
	byOp     map[string]Result
	hashByOp map[string]string
	byKey    map[string]string
	versions map[string]int64
	lastSeq  map[string]int64
	commit   int64
	Effects  int // number of applied business effects (observable in tests)
}

func New() *Processor {
	return &Processor{
		byOp:     make(map[string]Result),
		hashByOp: make(map[string]string),
		byKey:    make(map[string]string),
		versions: make(map[string]int64),
		lastSeq:  make(map[string]int64),
	}
}

func joinKey(parts ...string) string {
	return strings.Join(parts, "\x00")
}

func (p *Processor) one(o Operation) Result {
	r := Result{OpID: o.ID}

	if strings.TrimSpace(o.ID) == "" ||
		strings.TrimSpace(o.Tenant) == "" ||
		strings.TrimSpace(o.Device) == "" ||
		strings.TrimSpace(o.PayloadHash) == "" ||
		strings.TrimSpace(o.Action) == "" ||
		o.DeviceSeq < 0 ||
		o.BaseVersion < 0 {
		r.Disposition, r.ErrCode = Rejected, "invalid_operation"
		return r
	}

	if prev, ok := p.byOp[o.ID]; ok {
		if p.hashByOp[o.ID] != o.PayloadHash {
			r.Disposition, r.ErrCode = Rejected, "payload_mismatch"
			return r
		}
		dup := prev
		dup.Disposition = Duplicate
		return dup
	}

	if o.IdempotencyKey != "" {
		ik := joinKey(o.Tenant, o.IdempotencyKey)
		if first, ok := p.byKey[ik]; ok && first != o.ID {
			if p.hashByOp[first] != o.PayloadHash {
				r.Disposition, r.ErrCode = Rejected, "payload_mismatch"
				return r
			}
			dup := p.byOp[first]
			dup.OpID = o.ID
			dup.Disposition = Duplicate
			return dup
		}
	}

	class, known := Policy[o.EntityType]
	if !known {
		r.Disposition, r.ErrCode = Rejected, "unknown_entity_type"
		return r
	}

	if (class == VersionGate || class == SettingGate) && strings.TrimSpace(o.EntityID) == "" {
		r.Disposition, r.ErrCode = Rejected, "invalid_operation"
		return r
	}

	dk := joinKey(o.Tenant, o.Device)
	if o.DeviceSeq != 0 && o.DeviceSeq != p.lastSeq[dk]+1 {
		r.Disposition, r.ErrCode = Retryable, "sequence_gap"
		return r
	}

	ek := joinKey(o.Tenant, o.EntityType, o.EntityID)
	cur := p.versions[ek]

	switch class {
	case VersionGate, SettingGate:
		if o.Action == "create" {
			if cur != 0 || o.BaseVersion != 0 {
				r.Disposition, r.ErrCode = Conflict, "stale_base_version"
				r.Version = cur
				return r
			}
		} else if o.BaseVersion != cur {
			r.Disposition, r.ErrCode = Conflict, "stale_base_version"
			r.Version = cur
			return r
		}
		if class == SettingGate && o.Action == "publish" {
			r.Disposition, r.ErrCode = NeedsApproval, "publish_requires_approval"
			return r
		}
	}

	p.commit++
	nextVer := cur + 1
	p.versions[ek] = nextVer
	p.Effects++
	if o.DeviceSeq != 0 {
		p.lastSeq[dk] = o.DeviceSeq
	}

	r.Disposition = Accepted
	r.Version = nextVer
	r.CommitIndex = p.commit

	p.byOp[o.ID] = r
	p.hashByOp[o.ID] = o.PayloadHash
	if o.IdempotencyKey != "" {
		p.byKey[joinKey(o.Tenant, o.IdempotencyKey)] = o.ID
	}
	return r
}

// Process handles a batch in order and returns one result per operation.
func (p *Processor) Process(batch []Operation) []Result {
	p.mu.Lock()
	defer p.mu.Unlock()
	out := make([]Result, 0, len(batch))
	for _, o := range batch {
		out = append(out, p.one(o))
	}
	return out
}
