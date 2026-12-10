// Package syncproc is the server-side core of POST /v1/sync/push. It enforces
// idempotency, per-device sequence order and the per-class conflict policy.
// Sensitive classes never use last-write-wins.
package syncproc

import (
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
	"finance_ledger": AppendOnly, "attendance_event": AppendOnly, "consent": AppendOnly,
	"inventory_movement": AppendOnly, "attachment": AppendOnly,
	"identity": VersionGate, "role": VersionGate, "marks": VersionGate,
	"setting": SettingGate,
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
	return &Processor{byOp: map[string]Result{}, hashByOp: map[string]string{}, byKey: map[string]string{},
		versions: map[string]int64{}, lastSeq: map[string]int64{}}
}

func (p *Processor) one(o Operation) Result {
	r := Result{OpID: o.ID}
	if o.ID == "" || o.Tenant == "" || o.Device == "" || o.PayloadHash == "" {
		r.Disposition, r.ErrCode = Rejected, "invalid_operation"
		return r
	}
	if prev, ok := p.byOp[o.ID]; ok {
		if p.hashByOp[o.ID] != o.PayloadHash {
			r.Disposition, r.ErrCode = Rejected, "payload_mismatch"
			return r
		}
		prev.Disposition = Duplicate
		return prev
	}
	if o.IdempotencyKey != "" {
		if first, ok := p.byKey[o.Tenant+"|"+o.IdempotencyKey]; ok && first != o.ID {
			prev := p.byOp[first]
			prev.OpID, prev.Disposition = o.ID, Duplicate
			return prev
		}
	}
	class, known := Policy[o.EntityType]
	if !known {
		r.Disposition, r.ErrCode = Rejected, "unknown_entity_type"
		return r
	}
	dk := o.Tenant + "|" + o.Device
	if o.DeviceSeq != 0 && o.DeviceSeq != p.lastSeq[dk]+1 {
		r.Disposition, r.ErrCode = Retryable, "sequence_gap"
		return r
	}
	ek := o.Tenant + "|" + o.EntityType + "|" + o.EntityID
	cur := p.versions[ek]
	switch class {
	case VersionGate, SettingGate:
		if o.Action != "create" && o.BaseVersion != cur {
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
	p.versions[ek] = cur + 1
	p.Effects++
	if o.DeviceSeq != 0 {
		p.lastSeq[dk] = o.DeviceSeq
	}
	r.Disposition, r.Version, r.CommitIndex = Accepted, cur+1, p.commit
	p.byOp[o.ID], p.hashByOp[o.ID] = r, o.PayloadHash
	if o.IdempotencyKey != "" {
		p.byKey[o.Tenant+"|"+o.IdempotencyKey] = o.ID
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
