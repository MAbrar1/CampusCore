// Reversal store: the append-only write behind MON-05.
//
// A reversal is never an edit. It is a new row of type 'reversal' whose amount
// mirrors the original and whose reverses_entry_id points at it. The ledger
// table already refuses UPDATE and DELETE, and its check constraint refuses a
// reversal without a reference, so the database and this store agree.
package fees

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

var (
	// ErrOriginalNotFound means no entry with that idempotency key exists in the
	// tenant and branch.
	ErrOriginalNotFound = errors.New("fees: original entry not found")
	// ErrReversalConflict means the reversal key is already used by a reversal of
	// a different entry, so the stored row cannot be reused.
	ErrReversalConflict = errors.New("fees: the reversal key belongs to another entry")
	// ErrReversalStore means the store cannot write.
	ErrReversalStore = errors.New("fees: reversal store is not configured")
)

// StoredReversal is a reversal row as the database holds it.
type StoredReversal struct {
	ID          string
	Key         string
	OriginalID  string
	OriginalKey string
	StudentID   string
	AmountMinor int64
	Currency    string
	Reason      string
	ActorID     string
	PostedAt    time.Time
	// Created is false when an earlier request already stored this reversal.
	Created bool
}

// ReversalStore is the part of the database a reversal needs.
type ReversalStore interface {
	// FindEntry returns one stored entry by its idempotency key.
	FindEntry(ctx context.Context, tenantID, branchID, key string) (ReversibleEntry, error)
	// InsertReversal appends the compensating row. A key already used for the
	// same original returns the stored row with Created false instead of an error,
	// so a retried approval is safe.
	InsertReversal(ctx context.Context, tenantID, branchID, actorID string, r Reversal) (StoredReversal, error)
}

// ReversalService plans and stores a reversal. The approval limit is server
// policy, never client input, so a caller cannot lower it to skip the second
// approver.
type ReversalService struct {
	Store              ReversalStore
	ApprovalLimitMinor int64
	Now                func() time.Time
}

// ReverseInput is one cashier request.
type ReverseInput struct {
	// Key is the idempotency key of the entry to reverse.
	Key        string
	Reason     string
	ApprovedBy string
}

// Reverse loads the original, applies PlanReversal and appends the mirror row.
func (s *ReversalService) Reverse(
	ctx context.Context, tenantID, branchID, actorID string, in ReverseInput,
) (StoredReversal, error) {
	if s == nil || s.Store == nil {
		return StoredReversal{}, ErrReversalStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	key := strings.TrimSpace(in.Key)
	if tenant == "" || branch == "" || actor == "" || key == "" {
		return StoredReversal{}, fmt.Errorf("%w: tenant, branch, actor and key are required", ErrReversal)
	}

	original, err := s.Store.FindEntry(ctx, tenant, branch, key)
	if err != nil {
		return StoredReversal{}, err
	}
	now := time.Now
	if s.Now != nil {
		now = s.Now
	}
	planned, err := PlanReversal(ReversalRequest{
		Original:           original,
		Reason:             in.Reason,
		RequestedBy:        actor,
		ApprovedBy:         in.ApprovedBy,
		ApprovalLimitMinor: s.ApprovalLimitMinor,
		PostedAt:           now(),
	})
	if err != nil {
		return StoredReversal{}, err
	}
	return s.Store.InsertReversal(ctx, tenant, branch, actor, planned)
}

// FindEntry reads one fee ledger entry by key inside one tenant and branch.
func (s *PostgresStore) FindEntry(
	ctx context.Context, tenantID, branchID, key string,
) (ReversibleEntry, error) {
	if s == nil || s.db == nil {
		return ReversibleEntry{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	entryKey := strings.TrimSpace(key)
	if tenant == "" || branch == "" || entryKey == "" {
		return ReversibleEntry{}, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return ReversibleEntry{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return ReversibleEntry{}, err
	}

	var e ReversibleEntry
	var reverses sql.NullString
	var currency string
	err = tx.QueryRowContext(ctx, `
		SELECT id::text, tenant_id::text, branch_id::text, student_id::text, entry_type,
		       amount_minor, currency, idempotency_key, reverses_entry_id::text, posted_at
		FROM school.fee_ledger_entries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND idempotency_key = $3`,
		tenant, branch, entryKey).Scan(
		&e.ID, &e.TenantID, &e.BranchID, &e.StudentID, &e.EntryType,
		&e.AmountMinor, &currency, &e.IdempotencyKey, &reverses, &e.PostedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return ReversibleEntry{}, fmt.Errorf("%w: %s", ErrOriginalNotFound, entryKey)
	}
	if err != nil {
		return ReversibleEntry{}, mapFeeSQLError(err)
	}
	e.Currency = strings.TrimSpace(currency)
	e.ReversesEntryID = reverses.String
	e.PostedAt = e.PostedAt.UTC()
	return e, tx.Commit()
}

// InsertReversal appends one compensating entry under the reversal key.
//
// The insert and the duplicate read share one transaction under the unique
// (tenant_id, idempotency_key) index, so two concurrent approvals cannot both
// write a reversal for one original.
func (s *PostgresStore) InsertReversal(
	ctx context.Context, tenantID, branchID, actorID string, r Reversal,
) (StoredReversal, error) {
	if s == nil || s.db == nil {
		return StoredReversal{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	if tenant == "" || branch == "" || actor == "" {
		return StoredReversal{}, ErrScope
	}
	if strings.TrimSpace(r.Key) == "" || strings.TrimSpace(r.ReversesEntryID) == "" ||
		r.EntryType != EntryTypeReversal || r.AmountMinor == 0 {
		return StoredReversal{}, fmt.Errorf("%w: key, original and a non-zero amount are required", ErrReversal)
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return StoredReversal{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return StoredReversal{}, err
	}

	reference := "reversal of " + strings.TrimPrefix(strings.TrimSpace(r.Key), "reversal/")
	out, err := scanReversal(tx.QueryRowContext(ctx, `
		INSERT INTO school.fee_ledger_entries
		  (tenant_id, branch_id, student_id, entry_type, amount_minor, currency, reference,
		   idempotency_key, actor_user_id, reason, reverses_entry_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'reversal', $4, $5, $6, $7, $8::uuid, $9, $10::uuid)
		ON CONFLICT (tenant_id, idempotency_key) DO NOTHING
		RETURNING id::text, idempotency_key, reverses_entry_id::text, student_id::text,
		          amount_minor, currency, reason, actor_user_id::text, posted_at`,
		tenant, branch, r.StudentID, r.AmountMinor, r.Currency, reference,
		r.Key, actor, r.Reason, r.ReversesEntryID), true)
	if errors.Is(err, sql.ErrNoRows) {
		existing, readErr := scanReversal(tx.QueryRowContext(ctx, `
			SELECT id::text, idempotency_key, reverses_entry_id::text, student_id::text,
			       amount_minor, currency, reason, actor_user_id::text, posted_at
			FROM school.fee_ledger_entries
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND idempotency_key = $3`,
			tenant, branch, r.Key), false)
		if readErr != nil {
			return StoredReversal{}, mapFeeSQLError(readErr)
		}
		if existing.OriginalID != r.ReversesEntryID {
			return StoredReversal{}, fmt.Errorf("%w: %s", ErrReversalConflict, r.Key)
		}
		existing.Created = false
		return existing, tx.Commit()
	}
	if err != nil {
		return StoredReversal{}, mapFeeSQLError(err)
	}
	return out, tx.Commit()
}

func scanReversal(row *sql.Row, created bool) (StoredReversal, error) {
	var out StoredReversal
	var currency string
	var reason, actor sql.NullString
	if err := row.Scan(&out.ID, &out.Key, &out.OriginalID, &out.StudentID,
		&out.AmountMinor, &currency, &reason, &actor, &out.PostedAt); err != nil {
		return StoredReversal{}, err
	}
	out.Currency = strings.TrimSpace(currency)
	out.Reason = reason.String
	out.ActorID = actor.String
	out.PostedAt = out.PostedAt.UTC()
	out.Created = created
	out.OriginalKey = strings.TrimPrefix(out.Key, "reversal/")
	return out, nil
}
