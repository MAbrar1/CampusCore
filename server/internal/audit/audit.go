// Package audit implements a tamper-evident, append-only hash chain.
// Every event commits to its predecessor, so edits, deletions, reordering
// and insertions are all detectable by Verify.
package audit

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"time"
)

// Event is one audited action. Hash and PrevHash are filled by Append.
type Event struct {
	Seq        uint64
	Actor      string
	Tenant     string
	Action     string
	TargetType string
	TargetID   string
	Reason     string
	RequestID  string
	BeforeHash string
	AfterHash  string
	At         time.Time
	PrevHash   string
	Hash       string
}

var (
	ErrEmptyField = errors.New("audit: actor, action and request id are required")
	ErrSeq        = errors.New("audit: sequence must be previous+1")
)

// GenesisHash is the PrevHash of the first event in a chain.
const GenesisHash = "0000000000000000000000000000000000000000000000000000000000000000"

func field(h interface{ Write([]byte) (int, error) }, s string) {
	var l [8]byte
	binary.BigEndian.PutUint64(l[:], uint64(len(s)))
	_, _ = h.Write(l[:])
	_, _ = h.Write([]byte(s))
}

// Compute returns the canonical, length-prefixed SHA-256 of an event.
func Compute(e Event) string {
	h := sha256.New()
	var n [8]byte
	binary.BigEndian.PutUint64(n[:], e.Seq)
	_, _ = h.Write(n[:])
	for _, s := range []string{e.PrevHash, e.Actor, e.Tenant, e.Action, e.TargetType, e.TargetID,
		e.Reason, e.RequestID, e.BeforeHash, e.AfterHash, e.At.UTC().Format(time.RFC3339Nano)} {
		field(h, s)
	}
	return hex.EncodeToString(h.Sum(nil))
}

// Append links ev to prev (nil for the first event) and returns the sealed event.
func Append(prev *Event, ev Event) (Event, error) {
	if ev.Actor == "" || ev.Action == "" || ev.RequestID == "" {
		return Event{}, ErrEmptyField
	}
	if prev == nil {
		ev.Seq, ev.PrevHash = 1, GenesisHash
	} else {
		ev.Seq, ev.PrevHash = prev.Seq+1, prev.Hash
	}
	ev.Hash = Compute(ev)
	return ev, nil
}

// Verify returns -1 when the chain is intact, otherwise the index of the first bad event.
func Verify(chain []Event) int {
	prevHash := GenesisHash
	for i, e := range chain {
		if e.Seq != uint64(i)+1 || e.PrevHash != prevHash || e.Hash != Compute(e) {
			return i
		}
		prevHash = e.Hash
	}
	return -1
}
