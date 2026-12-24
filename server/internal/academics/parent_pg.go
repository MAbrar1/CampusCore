package academics

import (
	"context"
	"database/sql"
	"errors"
	"strings"
)

// ResolveParentSession resolves an opaque parent session token hash to the
// tenant, branch and guardian bound when the guardian activated the app.
func (s *PostgresStore) ResolveParentSession(ctx context.Context, tokenHash []byte) (ParentSessionIdentity, error) {
	if err := s.ready(); err != nil {
		return ParentSessionIdentity{}, err
	}
	if len(tokenHash) != 32 {
		return ParentSessionIdentity{}, ErrParentSession
	}
	var identity ParentSessionIdentity
	err := s.db.QueryRowContext(ctx, `
		SELECT tenant_id::text, branch_id::text, guardian_id::text
		FROM school.parent_sessions
		WHERE token_sha256 = $1 AND expires_at > now()`,
		tokenHash,
	).Scan(&identity.TenantID, &identity.BranchID, &identity.GuardianID)
	if errors.Is(err, sql.ErrNoRows) {
		return ParentSessionIdentity{}, ErrParentSession
	}
	if err != nil {
		return ParentSessionIdentity{}, err
	}
	return identity, nil
}

// ParentChild verifies the real guardian-child link from school.student_guardians
// and returns the child's class inside the branch.
func (s *PostgresStore) ParentChild(ctx context.Context, tenantID, branchID, guardianID, childID string) (ParentChild, error) {
	if err := s.ready(); err != nil {
		return ParentChild{}, err
	}
	if !isUUID(tenantID) || !isUUID(branchID) || !isUUID(guardianID) || !isUUID(childID) {
		return ParentChild{}, ErrParentScope
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return ParentChild{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return ParentChild{}, err
	}
	var child ParentChild
	var legalName, preferredName string
	err = tx.QueryRowContext(ctx, `
		SELECT s.id::text, s.legal_name, COALESCE(s.preferred_name, ''),
		       COALESCE(s.class_label, ''), COALESCE(s.section_label, '')
		FROM school.student_guardians sg
		JOIN school.students s
		  ON s.tenant_id = sg.tenant_id AND s.id = sg.student_id
		WHERE sg.tenant_id = $1::uuid AND sg.guardian_id = $2::uuid
		  AND s.tenant_id = $1::uuid AND s.id = $3::uuid
		  AND s.branch_id = $4::uuid AND s.status <> 'archived'`,
		tenantID, guardianID, childID, branchID,
	).Scan(&child.ID, &legalName, &preferredName, &child.ClassLabel, &child.SectionLabel)
	if errors.Is(err, sql.ErrNoRows) {
		return ParentChild{}, ErrParentScope
	}
	if err != nil {
		return ParentChild{}, err
	}
	child.DisplayName = strings.TrimSpace(preferredName)
	if child.DisplayName == "" {
		child.DisplayName = strings.TrimSpace(legalName)
	}
	if err := tx.Commit(); err != nil {
		return ParentChild{}, err
	}
	return child, nil
}
