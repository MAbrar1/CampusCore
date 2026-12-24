package quran

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"errors"
	"strings"
)

// ParentScope is the trusted tenant, branch and guardian bound to a parent
// session token.
type ParentScope struct {
	TenantID   string
	BranchID   string
	GuardianID string
}

// ParentAccess resolves parent sessions and checks the real guardian-child
// link from school.student_guardians.
type ParentAccess interface {
	ResolveParentSession(ctx context.Context, tokenHash []byte) (ParentScope, error)
	GuardianChild(ctx context.Context, tenantID, branchID, guardianID, studentID string) error
}

// SeedParent registers a parent session and guardian-child link for tests.
func (m *MemoryStore) SeedParent(token, tenant, branch, guardian, student string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	sum := sha256.Sum256([]byte(strings.TrimSpace(token)))
	m.parentSessions[string(sum[:])] = ParentScope{
		TenantID: strings.TrimSpace(tenant), BranchID: strings.TrimSpace(branch),
		GuardianID: strings.TrimSpace(guardian),
	}
	key := strings.Join([]string{strings.TrimSpace(tenant), strings.TrimSpace(branch), strings.TrimSpace(guardian), strings.TrimSpace(student)}, "|")
	m.guardianChildren[key] = true
}

func (m *MemoryStore) ResolveParentSession(_ context.Context, tokenHash []byte) (ParentScope, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	scope, ok := m.parentSessions[string(tokenHash)]
	if !ok {
		return ParentScope{}, ErrParentSession
	}
	return scope, nil
}

func (m *MemoryStore) GuardianChild(_ context.Context, tenantID, branchID, guardianID, studentID string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := strings.Join([]string{strings.TrimSpace(tenantID), strings.TrimSpace(branchID), strings.TrimSpace(guardianID), strings.TrimSpace(studentID)}, "|")
	if !m.guardianChildren[key] {
		return ErrParentScope
	}
	return nil
}

// ResolveParentSession resolves an opaque parent session token hash to the
// tenant, branch and guardian bound when the guardian activated the app.
func (s *PostgresStore) ResolveParentSession(ctx context.Context, tokenHash []byte) (ParentScope, error) {
	if err := s.ready(); err != nil {
		return ParentScope{}, err
	}
	if len(tokenHash) != 32 {
		return ParentScope{}, ErrParentSession
	}
	var scope ParentScope
	err := s.db.QueryRowContext(ctx, `
		SELECT tenant_id::text, branch_id::text, guardian_id::text
		FROM school.parent_sessions
		WHERE token_sha256 = $1 AND expires_at > now()`,
		tokenHash,
	).Scan(&scope.TenantID, &scope.BranchID, &scope.GuardianID)
	if errors.Is(err, sql.ErrNoRows) {
		return ParentScope{}, ErrParentSession
	}
	if err != nil {
		return ParentScope{}, err
	}
	return scope, nil
}

// GuardianChild verifies the real guardian-child link from
// school.student_guardians inside the branch.
func (s *PostgresStore) GuardianChild(ctx context.Context, tenantID, branchID, guardianID, studentID string) error {
	if err := s.ready(); err != nil {
		return err
	}
	if !isUUID(tenantID) || !isUUID(branchID) || !isUUID(guardianID) || !isUUID(studentID) {
		return ErrParentScope
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return err
	}
	var one int
	err = tx.QueryRowContext(ctx, `
		SELECT 1
		FROM school.student_guardians sg
		JOIN school.students s
		  ON s.tenant_id = sg.tenant_id AND s.id = sg.student_id
		WHERE sg.tenant_id = $1::uuid AND sg.guardian_id = $2::uuid
		  AND s.tenant_id = $1::uuid AND s.id = $3::uuid
		  AND s.branch_id = $4::uuid AND s.status <> 'archived'`,
		tenantID, guardianID, studentID, branchID,
	).Scan(&one)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrParentScope
	}
	if err != nil {
		return err
	}
	return tx.Commit()
}

// ParentViewForGuardian returns one child's parent summary after checking the
// parent session token and the real guardian-child link.
func (s *Service) ParentViewForGuardian(ctx context.Context, token, guardianID, studentID string) (ParentView, error) {
	if err := s.requireStore(); err != nil {
		return ParentView{}, err
	}
	access, ok := s.Store.(ParentAccess)
	if !ok {
		return ParentView{}, ErrParentSession
	}
	token = strings.TrimSpace(token)
	guardian := strings.TrimSpace(guardianID)
	student := strings.TrimSpace(studentID)
	if token == "" || guardian == "" || student == "" {
		return ParentView{}, ErrParentSession
	}
	if !isUUID(guardian) || !isUUID(student) {
		return ParentView{}, ErrParentScope
	}
	sum := sha256.Sum256([]byte(token))
	scope, err := access.ResolveParentSession(ctx, sum[:])
	if err != nil {
		return ParentView{}, ErrParentSession
	}
	if !strings.EqualFold(scope.GuardianID, guardian) {
		return ParentView{}, ErrParentScope
	}
	if err := access.GuardianChild(ctx, scope.TenantID, scope.BranchID, scope.GuardianID, student); err != nil {
		return ParentView{}, err
	}
	return s.ParentView(ctx, scope.TenantID, scope.BranchID, student)
}
