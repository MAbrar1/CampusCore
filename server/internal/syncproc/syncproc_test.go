package syncproc

import "testing"

func op(id string, seq int64, typ, ent string, base int64, action string) Operation {
	return Operation{ID: id, IdempotencyKey: "k-" + id, Tenant: "t", Branch: "b", Device: "d1", Actor: "u",
		EntityType: typ, EntityID: ent, Action: action, BaseVersion: base, DeviceSeq: seq, PayloadHash: "h-" + id}
}

func TestNewFromStateResumesSequenceVersionAndCommit(t *testing.T) {
	p := New()
	p.Process([]Operation{
		op("1", 1, "identity", "s1", 0, "create"),
		op("2", 2, "identity", "s1", 1, "update"),
	})
	state := State{
		LastSequence: map[string]int64{Key("t", "d1"): 2},
		Versions:     map[string]int64{Key("t", "identity", "s1"): 2},
		CommitIndex:  2,
	}
	resumed := NewFromState(state)

	seqGap := resumed.Process([]Operation{op("3", 5, "identity", "s2", 0, "create")})[0]
	if seqGap.Disposition != Retryable || seqGap.ErrCode != "sequence_gap" {
		t.Fatalf("sequence did not resume: %+v", seqGap)
	}
	stale := resumed.Process([]Operation{op("4", 3, "identity", "s1", 1, "update")})[0]
	if stale.Disposition != Conflict || stale.Version != 2 {
		t.Fatalf("version did not resume: %+v", stale)
	}
	next := resumed.Process([]Operation{op("5", 3, "identity", "s1", 2, "update")})[0]
	if next.Disposition != Accepted || next.Version != 3 || next.CommitIndex != 3 {
		t.Fatalf("next: %+v", next)
	}
}

func TestReplayTenTimesOneEffect(t *testing.T) {
	p := New()
	o := op("1", 1, "finance_ledger", "r1", 0, "create")
	first := p.Process([]Operation{o})[0]
	for i := 0; i < 10; i++ {
		r := p.Process([]Operation{o})[0]
		if r.Disposition != Duplicate || r.Version != first.Version || r.CommitIndex != first.CommitIndex {
			t.Fatalf("replay %d: %+v", i, r)
		}
	}
	if p.Effects != 1 {
		t.Fatalf("effects=%d", p.Effects)
	}
}

func TestIdempotencyKeyAcrossOpIDs(t *testing.T) {
	p := New()
	a := op("1", 1, "finance_ledger", "r1", 0, "create")
	b := op("2", 2, "finance_ledger", "r1", 0, "create")
	b.IdempotencyKey = a.IdempotencyKey
	// Same key and same payload under a new operation id is a duplicate, not a mismatch.
	b.PayloadHash = a.PayloadHash
	p.Process([]Operation{a})
	if r := p.Process([]Operation{b})[0]; r.Disposition != Duplicate || p.Effects != 1 {
		t.Fatalf("%+v effects=%d", r, p.Effects)
	}
}

func TestPayloadMismatchRejected(t *testing.T) {
	p := New()
	o := op("1", 1, "finance_ledger", "r1", 0, "create")
	p.Process([]Operation{o})
	o.PayloadHash = "tampered"
	if r := p.Process([]Operation{o})[0]; r.Disposition != Rejected || r.ErrCode != "payload_mismatch" {
		t.Fatalf("%+v", r)
	}
}

func TestSequenceGapRetryable(t *testing.T) {
	p := New()
	r := p.Process([]Operation{op("1", 1, "attendance_event", "a1", 0, "create"), op("3", 3, "attendance_event", "a3", 0, "create")})
	if r[0].Disposition != Accepted || r[1].Disposition != Retryable || r[1].ErrCode != "sequence_gap" || p.Effects != 1 {
		t.Fatalf("%+v effects=%d", r, p.Effects)
	}
}

func TestStaleIdentityEditConflicts(t *testing.T) {
	p := New()
	p.Process([]Operation{op("1", 1, "identity", "s1", 0, "create")})
	a := p.Process([]Operation{op("2", 2, "identity", "s1", 1, "update")})[0]
	b := op("3", 1, "identity", "s1", 1, "update")
	b.Device = "d2"
	c := p.Process([]Operation{b})[0]
	if a.Disposition != Accepted || c.Disposition != Conflict {
		t.Fatalf("a=%+v c=%+v", a, c)
	}
}

func TestAppendOnlyNeverConflicts(t *testing.T) {
	p := New()
	r := p.Process([]Operation{op("1", 1, "attendance_event", "x", 0, "create"), op("2", 2, "attendance_event", "x", 0, "create")})
	if r[0].Disposition != Accepted || r[1].Disposition != Accepted {
		t.Fatalf("%+v", r)
	}
}

func TestUnknownTypeRejected(t *testing.T) {
	p := New()
	if r := p.Process([]Operation{op("1", 1, "mystery", "x", 0, "create")})[0]; r.Disposition != Rejected {
		t.Fatalf("%+v", r)
	}
}

func TestSettingPublishNeedsApproval(t *testing.T) {
	p := New()
	p.Process([]Operation{op("1", 1, "setting", "brand", 0, "create")})
	if r := p.Process([]Operation{op("2", 2, "setting", "brand", 1, "publish")})[0]; r.Disposition != NeedsApproval {
		t.Fatalf("%+v", r)
	}
}
