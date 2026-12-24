package admissions

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
)

// MemoryStore rules persistence (FAM-02).

func cloneRulesState(in RulesState) RulesState {
	out := in
	out.Documents = append([]DocumentRecord(nil), in.Documents...)
	for i := range out.Documents {
		out.Documents[i].OcrFields = append([]OcrField(nil), out.Documents[i].OcrFields...)
	}
	out.PublishedMerit = append([]PublishedMerit(nil), in.PublishedMerit...)
	out.Waitlist = append([]WaitlistEntry(nil), in.Waitlist...)
	out.SchoolNotes = append([]SchoolNote(nil), in.SchoolNotes...)
	out.Screenings = append([]ScreeningResult(nil), in.Screenings...)
	out.Audit = append([]RuleAudit(nil), in.Audit...)
	out.Capacities = map[string]int{}
	for k, v := range in.Capacities {
		out.Capacities[k] = v
	}
	out.ApplicantDobs = map[string]string{}
	for k, v := range in.ApplicantDobs {
		out.ApplicantDobs[k] = v
	}
	return out
}

func (m *MemoryStore) LoadRules(_ context.Context, tenantID, branchID string) (RulesState, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	state, ok := m.rules[classKey(tenantID, branchID, "state")]
	if !ok {
		return RulesState{}, nil
	}
	return cloneRulesState(state), nil
}

func (m *MemoryStore) SaveRules(_ context.Context, tenantID, branchID, _ string, expectedVersion int64, state RulesState) (RulesState, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	k := classKey(tenantID, branchID, "state")
	existing, ok := m.rules[k]
	current := int64(0)
	if ok {
		current = existing.Version
	}
	if current != expectedVersion {
		return RulesState{}, ErrConflict
	}
	state.Version = expectedVersion + 1
	m.rules[k] = cloneRulesState(state)
	return cloneRulesState(state), nil
}

// PostgresStore rules persistence in school.admission_rules_state (migration
// 025). The whole branch document is one RLS-scoped row with optimistic
// versioning, so two devices cannot silently overwrite each other.

func (s *PostgresStore) LoadRules(ctx context.Context, tenantID, branchID string) (RulesState, error) {
	if err := s.ready(); err != nil {
		return RulesState{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return RulesState{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return RulesState{}, err
	}
	var raw []byte
	var version int64
	err = tx.QueryRowContext(ctx, `
		SELECT state, version FROM school.admission_rules_state
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenantID, branchID).Scan(&raw, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return RulesState{}, nil
	}
	if err != nil {
		return RulesState{}, err
	}
	var state RulesState
	if len(raw) > 0 {
		if err := json.Unmarshal(raw, &state); err != nil {
			return RulesState{}, err
		}
	}
	state.Version = version
	return state, nil
}

func (s *PostgresStore) SaveRules(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state RulesState) (RulesState, error) {
	if err := s.ready(); err != nil {
		return RulesState{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return RulesState{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return RulesState{}, err
	}
	if err := advisoryLock(ctx, tx, "admissions-rules|"+strings.TrimSpace(tenantID)+"|"+strings.TrimSpace(branchID)); err != nil {
		return RulesState{}, err
	}
	next := expectedVersion + 1
	state.Version = next
	raw := jsonBytes(state)
	if expectedVersion == 0 {
		res, err := tx.ExecContext(ctx, `
			INSERT INTO school.admission_rules_state
			  (tenant_id, branch_id, state, version, updated_by, updated_at)
			VALUES ($1::uuid, $2::uuid, $3::jsonb, $4, $5, now())
			ON CONFLICT (tenant_id, branch_id) DO NOTHING`,
			tenantID, branchID, raw, next, strings.TrimSpace(actorID))
		if err != nil {
			return RulesState{}, err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return RulesState{}, ErrConflict
		}
	} else {
		res, err := tx.ExecContext(ctx, `
			UPDATE school.admission_rules_state
			SET state = $3::jsonb, version = $4, updated_by = $5, updated_at = now()
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND version = $6`,
			tenantID, branchID, raw, next, strings.TrimSpace(actorID), expectedVersion)
		if err != nil {
			return RulesState{}, err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return RulesState{}, ErrConflict
		}
	}
	if err := tx.Commit(); err != nil {
		return RulesState{}, fmt.Errorf("admissions rules save: %w", err)
	}
	return state, nil
}
