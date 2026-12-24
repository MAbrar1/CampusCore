package trial

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore persists trials in platform.trials and their audit trail in
// platform.trial_events. The platform control plane is its only writer.
type PostgresStore struct {
	db *sql.DB
}

func NewPostgresStore(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("trial: empty connection string")
	}
	db, err := sql.Open("pgx", connStr)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(8)
	db.SetMaxIdleConns(4)
	db.SetConnMaxLifetime(5 * time.Minute)

	pingCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(pingCtx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("trial: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

const trialColumns = `id::text, state, starts_at, ends_at, granted_days, paused_at,
	grace_days, policy_json, cost_ceiling_minor, purge_scheduled_at, version`

func (s *PostgresStore) Load(ctx context.Context, tenantID string) (Record, error) {
	if s == nil || s.db == nil {
		return Record{}, fmt.Errorf("trial: store is closed")
	}
	row := s.db.QueryRowContext(ctx, `
		SELECT `+trialColumns+`
		FROM platform.trials WHERE tenant_id = $1::uuid`, tenantID)

	var (
		id        string
		state     string
		startsAt  sql.NullTime
		endsAt    sql.NullTime
		granted   sql.NullInt64
		pausedAt  sql.NullTime
		graceDays int
		policyRaw []byte
		ceiling   sql.NullInt64
		purgeAt   sql.NullTime
		version   int64
	)
	if err := row.Scan(&id, &state, &startsAt, &endsAt, &granted, &pausedAt, &graceDays,
		&policyRaw, &ceiling, &purgeAt, &version); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return Record{}, ErrTrialNotFound
		}
		return Record{}, err
	}

	policy := DefaultPolicy()
	if len(policyRaw) > 0 {
		var stored Policy
		if err := json.Unmarshal(policyRaw, &stored); err != nil {
			return Record{}, fmt.Errorf("trial: policy_json for %s: %w", tenantID, err)
		}
		if stored.MinDays > 0 && stored.MaxDays >= stored.MinDays {
			policy = stored
		}
	}
	policy.GraceDays = graceDays
	if ceiling.Valid {
		policy.CostCeilingPK = int(ceiling.Int64)
	}

	tr := New(id, tenantID, policy)
	tr.Forced = forcedState(State(state))
	if startsAt.Valid {
		tr.StartedAt = startsAt.Time.UTC()
	}
	if endsAt.Valid {
		tr.EndsAt = endsAt.Time.UTC()
	}
	if pausedAt.Valid {
		v := pausedAt.Time.UTC()
		tr.PausedAt = &v
	}
	if purgeAt.Valid {
		v := purgeAt.Time.UTC()
		tr.PurgeScheduledAt = &v
	}

	events, err := s.loadEvents(ctx, id)
	if err != nil {
		return Record{}, err
	}
	return Record{Trial: tr, Version: version, Events: events}, nil
}

// forcedState maps persisted states that time cannot derive back onto the state machine's
// override field. Locked is forced so an explicit "end" is never undone by the calendar.
func forcedState(s State) State {
	switch s {
	case Locked, Revoked, Converted, PurgeScheduled, Purged:
		return s
	default:
		return ""
	}
}

func (s *PostgresStore) loadEvents(ctx context.Context, trialID string) ([]EventRecord, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT e.created_at, coalesce(u.subject_id, ''), e.action, e.reason,
		       e.idempotency_key, coalesce(e.before_json->>'state', ''),
		       coalesce(e.after_json->>'state', '')
		FROM platform.trial_events e
		LEFT JOIN platform.platform_users u ON u.id = e.actor_platform_user_id
		WHERE e.trial_id = $1::uuid
		ORDER BY e.created_at, e.id`, trialID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := []EventRecord{}
	for rows.Next() {
		var (
			at         time.Time
			actor      string
			action     string
			reason     string
			key        string
			beforeSt   string
			afterState string
		)
		if err := rows.Scan(&at, &actor, &action, &reason, &key, &beforeSt, &afterState); err != nil {
			return nil, err
		}
		out = append(out, EventRecord{
			At: at.UTC(), Actor: actor, Action: action, Reason: reason,
			IdempotencyKey: key, From: State(beforeSt), To: State(afterState),
		})
	}
	return out, rows.Err()
}

// Replay reads the outcome stored with a successful key, if that key was ever used.
func (s *PostgresStore) Replay(ctx context.Context, tenantID, key string, now time.Time) (Summary, bool, error) {
	if s == nil || s.db == nil {
		return Summary{}, false, fmt.Errorf("trial: store is closed")
	}
	var raw []byte
	err := s.db.QueryRowContext(ctx, `
		SELECT e.after_json
		FROM platform.trial_events e
		JOIN platform.trials t ON t.id = e.trial_id
		WHERE t.tenant_id = $1::uuid AND e.idempotency_key = $2`,
		tenantID, key).Scan(&raw)
	if errors.Is(err, sql.ErrNoRows) {
		return Summary{}, false, nil
	}
	if err != nil {
		return Summary{}, false, err
	}
	snap, err := decodeSnapshot(raw)
	if err != nil {
		return Summary{}, false, err
	}
	rec, err := s.Load(ctx, tenantID)
	if err != nil {
		return Summary{}, false, err
	}
	return summarizeFromSnapshot(rec.Trial, snap, rec.Events, now), true, nil
}

// Commit writes the trial and exactly one event in a single transaction. A per-tenant
// advisory lock serialises decisions, so two operators cannot both act on the same stale
// version and a repeated key is always observed after the first one committed.
func (s *PostgresStore) Commit(ctx context.Context, t *Trial, before, after Snapshot, ev EventRecord, now time.Time) (Summary, bool, error) {
	if s == nil || s.db == nil {
		return Summary{}, false, fmt.Errorf("trial: store is closed")
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Summary{}, false, err
	}
	defer func() { _ = tx.Rollback() }()

	if _, err := tx.ExecContext(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1::text, 0::bigint))`, t.TenantID); err != nil {
		return Summary{}, false, err
	}

	var actorID string
	err = tx.QueryRowContext(ctx, `
		SELECT id::text FROM platform.platform_users
		WHERE subject_id = $1 AND status = 'active'`, ev.Actor).Scan(&actorID)
	if errors.Is(err, sql.ErrNoRows) {
		return Summary{}, false, ErrActorUnknown
	}
	if err != nil {
		return Summary{}, false, err
	}

	var storedRaw []byte
	err = tx.QueryRowContext(ctx, `
		SELECT after_json FROM platform.trial_events
		WHERE trial_id = $1::uuid AND idempotency_key = $2`,
		t.ID, ev.IdempotencyKey).Scan(&storedRaw)
	if err == nil {
		snap, derr := decodeSnapshot(storedRaw)
		if derr != nil {
			return Summary{}, false, derr
		}
		events, lerr := s.loadEventsTx(ctx, tx, t.ID)
		if lerr != nil {
			return Summary{}, false, lerr
		}
		if cerr := tx.Commit(); cerr != nil {
			return Summary{}, false, cerr
		}
		return summarizeFromSnapshot(t, snap, events, now), true, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return Summary{}, false, err
	}

	policyJSON, err := json.Marshal(t.Policy)
	if err != nil {
		return Summary{}, false, err
	}
	var granted any
	if (ev.Action == "start" || ev.Action == "restore") && ev.Days > 0 {
		granted = ev.Days
	}
	var paused, purgeAt any
	if t.PausedAt != nil {
		paused = t.PausedAt.UTC()
	}
	if t.PurgeScheduledAt != nil {
		purgeAt = t.PurgeScheduledAt.UTC()
	}
	var startsAt, endsAt any
	if !t.StartedAt.IsZero() {
		startsAt = t.StartedAt.UTC()
	}
	if !t.EndsAt.IsZero() {
		endsAt = t.EndsAt.UTC()
	}

	res, err := tx.ExecContext(ctx, `
		UPDATE platform.trials SET
			state = $2, starts_at = $3, ends_at = $4,
			granted_days = COALESCE($5::smallint, granted_days),
			paused_at = $6, grace_days = $7, policy_json = $8::jsonb,
			cost_ceiling_minor = $9, purge_scheduled_at = $10,
			version = version + 1
		WHERE tenant_id = $1::uuid AND version = $11`,
		t.TenantID, string(after.State), startsAt, endsAt, granted, paused,
		t.Policy.GraceDays, string(policyJSON), nullableInt(t.Policy.CostCeilingPK), purgeAt,
		before.Version)
	if err != nil {
		return Summary{}, false, err
	}
	updated, err := res.RowsAffected()
	if err != nil {
		return Summary{}, false, err
	}
	if updated == 0 {
		inserted, ierr := s.insertTrial(ctx, tx, t, after, actorID, startsAt, endsAt, granted, paused, policyJSON, purgeAt)
		if ierr != nil {
			return Summary{}, false, ierr
		}
		if !inserted {
			return Summary{}, false, ErrConcurrentChange
		}
	}

	beforeJSON, err := json.Marshal(before)
	if err != nil {
		return Summary{}, false, err
	}
	afterJSON, err := json.Marshal(after)
	if err != nil {
		return Summary{}, false, err
	}

	var daysDelta any
	if ev.Days != 0 {
		daysDelta = ev.Days
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO platform.trial_events
			(trial_id, actor_platform_user_id, action, days_delta, reason,
			 before_json, after_json, idempotency_key, created_at)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6::jsonb, $7::jsonb, $8, $9)`,
		t.ID, actorID, ev.Action, daysDelta, ev.Reason, string(beforeJSON), string(afterJSON),
		ev.IdempotencyKey, ev.At.UTC()); err != nil {
		return Summary{}, false, err
	}

	events, err := s.loadEventsTx(ctx, tx, t.ID)
	if err != nil {
		return Summary{}, false, err
	}
	if err := tx.Commit(); err != nil {
		return Summary{}, false, err
	}
	return summarizeFromSnapshot(t, after, events, now), false, nil
}

func (s *PostgresStore) insertTrial(ctx context.Context, tx *sql.Tx, t *Trial, after Snapshot, actorID string,
	startsAt, endsAt, granted, paused any, policyJSON []byte, purgeAt any) (bool, error) {
	res, err := tx.ExecContext(ctx, `
		INSERT INTO platform.trials
			(id, tenant_id, state, starts_at, ends_at, granted_days, paused_at,
			 grace_days, policy_json, cost_ceiling_minor, purge_scheduled_at,
			 version, created_by_platform_user_id)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6, $7, $8, $9::jsonb, $10, $11, 1, $12::uuid)
		ON CONFLICT (tenant_id) DO NOTHING`,
		afterTrialID(after, t), t.TenantID, string(after.State), startsAt, endsAt, granted,
		paused, t.Policy.GraceDays, string(policyJSON), nullableInt(t.Policy.CostCeilingPK), purgeAt,
		actorID)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return false, err
	}
	return n > 0, nil
}

func afterTrialID(_ Snapshot, t *Trial) string { return t.ID }

func nullableInt(v int) any {
	if v == 0 {
		return nil
	}
	return v
}

func (s *PostgresStore) loadEventsTx(ctx context.Context, tx *sql.Tx, trialID string) ([]EventRecord, error) {
	rows, err := tx.QueryContext(ctx, `
		SELECT e.created_at, coalesce(u.subject_id, ''), e.action, e.reason,
		       e.idempotency_key, coalesce(e.before_json->>'state', ''),
		       coalesce(e.after_json->>'state', '')
		FROM platform.trial_events e
		LEFT JOIN platform.platform_users u ON u.id = e.actor_platform_user_id
		WHERE e.trial_id = $1::uuid
		ORDER BY e.created_at, e.id`, trialID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := []EventRecord{}
	for rows.Next() {
		var (
			at         time.Time
			actor      string
			action     string
			reason     string
			key        string
			beforeSt   string
			afterState string
		)
		if err := rows.Scan(&at, &actor, &action, &reason, &key, &beforeSt, &afterState); err != nil {
			return nil, err
		}
		out = append(out, EventRecord{
			At: at.UTC(), Actor: actor, Action: action, Reason: reason,
			IdempotencyKey: key, From: State(beforeSt), To: State(afterState),
		})
	}
	return out, rows.Err()
}
func decodeSnapshot(raw []byte) (Snapshot, error) {
	var snap Snapshot
	if err := json.Unmarshal(raw, &snap); err != nil {
		return Snapshot{}, fmt.Errorf("trial: stored snapshot: %w", err)
	}
	return snap, nil
}
