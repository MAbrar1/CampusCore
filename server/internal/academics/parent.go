package academics

import (
	"context"
	"crypto/sha256"
	"fmt"
	"sort"
	"strings"
	"time"
)

// ParentSessionIdentity is the trusted scope resolved from an opaque parent
// session token. The guardian and child ids never come from the request body.
type ParentSessionIdentity struct {
	TenantID   string
	BranchID   string
	GuardianID string
}

// ParentChild is one linked child as the parent diary sees it.
type ParentChild struct {
	ID           string `json:"id"`
	DisplayName  string `json:"displayName"`
	ClassLabel   string `json:"classLabel"`
	SectionLabel string `json:"sectionLabel"`
}

// ParentDiaryEntry is one diary post with only this child's read state.
type ParentDiaryEntry struct {
	ID           string     `json:"id"`
	ClassLabel   string     `json:"classLabel"`
	Subject      string     `json:"subject"`
	Title        string     `json:"title"`
	Body         string     `json:"body"`
	DueDate      string     `json:"dueDate,omitempty"`
	Attachments  []string   `json:"attachments"`
	VoiceNoteRef string     `json:"voiceNoteRef,omitempty"`
	PostedBy     string     `json:"postedBy"`
	PostedAt     time.Time  `json:"postedAt"`
	OperationID  string     `json:"operationId"`
	Read         bool       `json:"read"`
	ReadAt       *time.Time `json:"readAt,omitempty"`
}

// ParentDiaryPage is the class diary for one linked child.
type ParentDiaryPage struct {
	Child        ParentChild           `json:"child"`
	Items        []ParentDiaryEntry    `json:"items"`
	LoadWarnings []HomeworkLoadWarning `json:"loadWarnings"`
}

// ParentStore is implemented by stores that can resolve parent sessions and
// verify the real guardian-child link.
type ParentStore interface {
	ResolveParentSession(ctx context.Context, tokenHash []byte) (ParentSessionIdentity, error)
	ParentChild(ctx context.Context, tenantID, branchID, guardianID, childID string) (ParentChild, error)
}

func (s *Service) resolveParent(ctx context.Context, token, guardianID, childID string) (ParentSessionIdentity, ParentChild, error) {
	if err := s.requireStore(); err != nil {
		return ParentSessionIdentity{}, ParentChild{}, err
	}
	store, ok := s.Store.(ParentStore)
	if !ok {
		return ParentSessionIdentity{}, ParentChild{}, ErrParentSession
	}
	token = strings.TrimSpace(token)
	guardian := strings.TrimSpace(guardianID)
	child := strings.TrimSpace(childID)
	if token == "" || guardian == "" || child == "" {
		return ParentSessionIdentity{}, ParentChild{}, ErrParentSession
	}
	if !isUUID(guardian) || !isUUID(child) {
		return ParentSessionIdentity{}, ParentChild{}, fmt.Errorf("%w: child id is invalid", ErrParentScope)
	}
	sum := sha256.Sum256([]byte(token))
	identity, err := store.ResolveParentSession(ctx, sum[:])
	if err != nil {
		return ParentSessionIdentity{}, ParentChild{}, ErrParentSession
	}
	if identity.GuardianID != guardian {
		return ParentSessionIdentity{}, ParentChild{}, ErrParentScope
	}
	info, err := store.ParentChild(ctx, identity.TenantID, identity.BranchID, identity.GuardianID, child)
	if err != nil {
		return ParentSessionIdentity{}, ParentChild{}, err
	}
	return identity, info, nil
}

func childClassMatches(info ParentChild, classLabel string) bool {
	want := strings.ToLower(strings.TrimSpace(classLabel))
	if want == "" {
		return false
	}
	class := strings.ToLower(strings.TrimSpace(info.ClassLabel))
	section := strings.ToLower(strings.TrimSpace(info.SectionLabel))
	if want == class {
		return true
	}
	if section != "" && (want == class+"-"+section || want == class+" "+section) {
		return true
	}
	return false
}

func parentDiaryView(entry DiaryEntry, childID string) ParentDiaryEntry {
	view := ParentDiaryEntry{
		ID: entry.ID, ClassLabel: entry.ClassLabel, Subject: entry.Subject,
		Title: entry.Title, Body: entry.Body, DueDate: entry.DueDate,
		Attachments: append([]string{}, entry.Attachments...), VoiceNoteRef: entry.VoiceNoteRef,
		PostedBy: entry.PostedBy, PostedAt: entry.PostedAt, OperationID: entry.OperationID,
	}
	for _, read := range entry.Reads {
		if read.StudentID == childID {
			view.Read = true
			at := read.ReadAt
			view.ReadAt = &at
			break
		}
	}
	return view
}

// ParentDiary lists diary posts for one linked child with that child's read
// state only. A different guardian or an unlinked child is refused.
func (s *Service) ParentDiary(ctx context.Context, token, guardianID, childID string) (ParentDiaryPage, error) {
	identity, child, err := s.resolveParent(ctx, token, guardianID, childID)
	if err != nil {
		return ParentDiaryPage{}, err
	}
	state, err := s.Store.Load(ctx, identity.TenantID, identity.BranchID)
	if err != nil {
		return ParentDiaryPage{}, err
	}
	items := make([]ParentDiaryEntry, 0)
	entries := make([]DiaryEntry, 0, len(state.Diary))
	for _, entry := range state.Diary {
		if !childClassMatches(child, entry.ClassLabel) {
			continue
		}
		entries = append(entries, entry)
		items = append(items, parentDiaryView(entry, child.ID))
	}
	sort.SliceStable(items, func(i, j int) bool {
		if !items[i].PostedAt.Equal(items[j].PostedAt) {
			return items[i].PostedAt.After(items[j].PostedAt)
		}
		return items[i].ID < items[j].ID
	})
	return ParentDiaryPage{
		Child: child, Items: items,
		LoadWarnings: diaryLoadWarnings(entries, DailyHomeworkLimit),
	}, nil
}

// MarkParentDiaryRead records the read receipt for the linked child only. The
// guardian cannot name another child or another guardian.
func (s *Service) MarkParentDiaryRead(ctx context.Context, token, guardianID, childID, entryID, operationID string) (ParentDiaryEntry, error) {
	identity, child, err := s.resolveParent(ctx, token, guardianID, childID)
	if err != nil {
		return ParentDiaryEntry{}, err
	}
	state, err := s.Store.Load(ctx, identity.TenantID, identity.BranchID)
	if err != nil {
		return ParentDiaryEntry{}, err
	}
	var target *DiaryEntry
	for i := range state.Diary {
		if state.Diary[i].ID == strings.TrimSpace(entryID) {
			target = &state.Diary[i]
			break
		}
	}
	if target == nil || !childClassMatches(child, target.ClassLabel) {
		return ParentDiaryEntry{}, fmt.Errorf("%w: diary entry not found", ErrNotFound)
	}
	updated, err := s.MarkDiaryRead(ctx, identity.TenantID, identity.BranchID,
		"parent:"+identity.GuardianID, target.ID, DiaryReadInput{
			BranchID: identity.BranchID, StudentID: child.ID, OperationID: operationID,
		})
	if err != nil {
		return ParentDiaryEntry{}, err
	}
	return parentDiaryView(updated, child.ID), nil
}
