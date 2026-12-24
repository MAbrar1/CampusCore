package credential

import (
	"context"
	"errors"
	"testing"
	"time"
)

func testService(t *testing.T) (*Service, *MemoryStore, time.Time) {
	t.Helper()
	fixed := time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
	ring := NewKeyring()
	key := make([]byte, 32)
	if _, err := randRead(key); err != nil {
		t.Fatal(err)
	}
	if err := ring.AddAEADKey("k1", key); err != nil {
		t.Fatal(err)
	}
	_, priv, err := ed25519Generate()
	if err != nil {
		t.Fatal(err)
	}
	if err := ring.AddSigner("k1", priv); err != nil {
		t.Fatal(err)
	}
	ring.Active = "k1"
	store := NewMemoryStore()
	svc := &Service{
		Store: store, Keys: ring, Audience: "gate",
		Now:    func() time.Time { return fixed },
		NewRef: func() string { return "cred-ref-" + newOpaqueID()[:8] },
	}
	return svc, store, fixed
}

func TestCredentialIssueReissueRevokeAndFreshness(t *testing.T) {
	svc, store, fixed := testService(t)
	ctx := context.Background()
	tenant := "tenant-1"
	result, err := svc.Issue(ctx, tenant, IssueInput{
		BranchID: "branch-1", SubjectKind: "student", SubjectID: "student-1",
		ValidFor: 24 * time.Hour, State: StateIssued, Actor: "registrar-1",
	})
	if err != nil {
		t.Fatalf("issue: %v", err)
	}
	if result.State != StateIssued || result.Version != 1 || result.Token == "" {
		t.Fatalf("issued = %+v", result)
	}
	claims, err := Open(result.Token, svc.Keys, tenant, "gate", fixed, nil)
	if err != nil || claims.CredRef != result.CredRef || claims.SubjectKind != "student" {
		t.Fatalf("open issued token: %v %+v", err, claims)
	}
	if _, err := Open(result.Token, svc.Keys, "other-tenant", "gate", fixed, nil); !errors.Is(err, ErrWrongTenant) {
		t.Fatalf("wrong tenant = %v", err)
	}
	if _, err := Open(result.Token, svc.Keys, tenant, "canteen", fixed, nil); !errors.Is(err, ErrWrongAudience) {
		t.Fatalf("wrong audience = %v", err)
	}

	reissued, err := svc.Reissue(ctx, tenant, result.CredRef, ReissueInput{
		BranchID: "branch-1", ValidFor: 48 * time.Hour, Actor: "registrar-1", Reason: "card damaged",
	})
	if err != nil {
		t.Fatalf("reissue: %v", err)
	}
	if reissued.Version != 2 || reissued.CredRef == result.CredRef || reissued.State != StateIssued {
		t.Fatalf("reissued = %+v", reissued)
	}
	oldView, err := svc.Get(ctx, tenant, "branch-1", result.CredRef)
	if err != nil {
		t.Fatalf("old view: %v", err)
	}
	if oldView.State != StateReplaced || oldView.ReplacedBy != reissued.CredRef {
		t.Fatalf("old credential = %+v", oldView)
	}
	if len(oldView.History) != 2 || oldView.History[0].ToState != StateIssued ||
		oldView.History[1].ToState != StateReplaced {
		t.Fatalf("old history = %+v", oldView.History)
	}

	list, err := svc.Revocations(ctx, tenant, "branch-1", 0)
	if err != nil {
		t.Fatalf("revocations: %v", err)
	}
	if list.Version == 0 || len(list.RevokedRefs) != 1 || list.RevokedRefs[0] != result.CredRef {
		t.Fatalf("revocation list after reissue = %+v", list)
	}
	// A refreshed offline cache now refuses the old token.
	cache := &RevocationCache{
		Revoked:   map[string]bool{list.RevokedRefs[0]: true},
		FetchedAt: fixed, MaxAge: time.Hour,
	}
	if _, err := Open(result.Token, svc.Keys, tenant, "gate", fixed, cache); !errors.Is(err, ErrRevoked) {
		t.Fatalf("old token after cache refresh = %v, want ErrRevoked", err)
	}

	revoked, err := svc.Revoke(ctx, tenant, reissued.CredRef, TransitionInput{
		BranchID: "branch-1", Actor: "registrar-1", Reason: "card lost",
	})
	if err != nil {
		t.Fatalf("revoke: %v", err)
	}
	if revoked.State != StateRevoked {
		t.Fatalf("revoked = %+v", revoked)
	}
	if _, err := svc.Revoke(ctx, tenant, reissued.CredRef, TransitionInput{
		BranchID: "branch-1", Reason: "again",
	}); !errors.Is(err, ErrConflict) {
		t.Fatalf("double revoke = %v, want ErrConflict", err)
	}
	afterRevoke, err := svc.Revocations(ctx, tenant, "branch-1", 0)
	if err != nil {
		t.Fatalf("revocations after revoke: %v", err)
	}
	if afterRevoke.Version <= list.Version || len(afterRevoke.RevokedRefs) != 2 {
		t.Fatalf("revocation list after revoke = %+v, before = %+v", afterRevoke, list)
	}
	if _, err := store.Get(ctx, tenant, result.CredRef); err != nil {
		t.Fatalf("history store lost old credential: %v", err)
	}
}

func TestCredentialStateMachineAndStaffSubject(t *testing.T) {
	svc, _, _ := testService(t)
	ctx := context.Background()
	issued, err := svc.Issue(ctx, "tenant-1", IssueInput{
		BranchID: "branch-1", SubjectKind: "staff", SubjectID: "staff-1", ValidFor: time.Hour,
	})
	if err != nil {
		t.Fatalf("issue staff: %v", err)
	}
	if issued.SubjectKind != "staff" {
		t.Fatalf("subject kind = %q", issued.SubjectKind)
	}
	claims, err := Open(issued.Token, svc.Keys, "tenant-1", "gate", svc.now(), nil)
	if err != nil || claims.StaffID != "staff-1" || claims.StudentID != "" {
		t.Fatalf("staff claims = %+v err %v", claims, err)
	}
	active, err := svc.Transition(ctx, "tenant-1", issued.CredRef, TransitionInput{
		BranchID: "branch-1", ToState: StateActive, Actor: "registrar-1",
	})
	if err != nil || active.State != StateActive {
		t.Fatalf("activate = %+v err %v", active, err)
	}
	suspended, err := svc.Transition(ctx, "tenant-1", issued.CredRef, TransitionInput{
		BranchID: "branch-1", ToState: StateSuspended, Actor: "registrar-1", Reason: "review",
	})
	if err != nil || suspended.State != StateSuspended {
		t.Fatalf("suspend = %+v err %v", suspended, err)
	}
	if _, err := svc.Transition(ctx, "tenant-1", issued.CredRef, TransitionInput{
		BranchID: "branch-1", ToState: StateDraft,
	}); !errors.Is(err, ErrConflict) {
		t.Fatalf("suspended -> draft = %v, want ErrConflict", err)
	}
	if _, err := svc.Transition(ctx, "tenant-1", issued.CredRef, TransitionInput{
		BranchID: "branch-2", ToState: StateActive,
	}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("wrong branch transition = %v, want ErrNotFound", err)
	}
}
