// Package audit implements a tamper-evident, append-only hash chain.
// Every event commits to its predecessor, so edits, deletions, reordering
// and insertions are all detectable by Verify.
package audit

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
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
	ErrEmptyField  = errors.New("audit: actor, action and request id are required")
	ErrSeq         = errors.New("audit: sequence must be previous+1")
	ErrInvalidHash = errors.New("audit: invalid hex hash encoding")
)

// GenesisHash is the PrevHash of the first event in a chain.
const GenesisHash = "0000000000000000000000000000000000000000000000000000000000000000"

func writeUint64(w io.Writer, v uint64) error {
	var buf [8]byte
	binary.BigEndian.PutUint64(buf[:], v)
	_, err := w.Write(buf[:])
	return err
}

func writeField(w io.Writer, s string) error {
	if err := writeUint64(w, uint64(len(s))); err != nil {
		return err
	}
	_, err := w.Write([]byte(s))
	return err
}

func validateEventInput(ev Event) error {
	if ev.Actor == "" || ev.Action == "" || ev.RequestID == "" {
		return ErrEmptyField
	}
	if ev.BeforeHash != "" {
		if _, err := hex.DecodeString(ev.BeforeHash); err != nil {
			return fmt.Errorf("%w: before_hash: %v", ErrInvalidHash, err)
		}
	}
	if ev.AfterHash != "" {
		if _, err := hex.DecodeString(ev.AfterHash); err != nil {
			return fmt.Errorf("%w: after_hash: %v", ErrInvalidHash, err)
		}
	}
	return nil
}

// Compute returns the canonical, length-prefixed SHA-256 of an event.
func Compute(e Event) string {
	h := sha256.New()
	_ = writeUint64(h, e.Seq)
	fields := []string{
		e.PrevHash,
		e.Actor,
		e.Tenant,
		e.Action,
		e.TargetType,
		e.TargetID,
		e.Reason,
		e.RequestID,
		e.BeforeHash,
		e.AfterHash,
		e.At.UTC().Format(time.RFC3339Nano),
	}
	for _, s := range fields {
		_ = writeField(h, s)
	}
	return hex.EncodeToString(h.Sum(nil))
}

// Append links ev to prev (nil for the first event) and returns the sealed event.
func Append(prev *Event, ev Event) (Event, error) {
	if err := validateEventInput(ev); err != nil {
		return Event{}, err
	}

	if prev == nil {
		if ev.Seq != 0 && ev.Seq != 1 {
			return Event{}, fmt.Errorf("%w: got %d, want 1", ErrSeq, ev.Seq)
		}
		ev.Seq = 1
		ev.PrevHash = GenesisHash
	} else {
		expectedSeq := prev.Seq + 1
		if ev.Seq != 0 && ev.Seq != expectedSeq {
			return Event{}, fmt.Errorf("%w: got %d, want %d", ErrSeq, ev.Seq, expectedSeq)
		}
		ev.Seq = expectedSeq
		ev.PrevHash = prev.Hash
	}

	if ev.At.IsZero() {
		ev.At = time.Now().UTC()
	} else {
		ev.At = ev.At.UTC()
	}

	ev.Hash = Compute(ev)
	return ev, nil
}

// Verify returns -1 when the chain is intact, otherwise the index of the first bad event.
func Verify(chain []Event) int {
	prevHash := GenesisHash
	for i, e := range chain {
		expectedSeq := uint64(i) + 1
		if e.Seq != expectedSeq || e.PrevHash != prevHash || e.Hash != Compute(e) {
			return i
		}
		prevHash = e.Hash
	}
	return -1
}
