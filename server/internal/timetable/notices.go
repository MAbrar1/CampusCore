package timetable

import (
	"context"
	"errors"
	"fmt"
	"strings"

	"campuscore/server/internal/notify"
)

// ErrNoticeDispatch marks a failure to send a parent notice after the
// timetable change itself was stored. A retry with the same operation id
// reuses the stored change and retries only the unsent notices.
var ErrNoticeDispatch = errors.New("timetable: parent notice dispatch failed")

// NoticeDispatcher is the subset of notify.Service used by this package.
type NoticeDispatcher interface {
	Dispatch(ctx context.Context, notice notify.Notice) (notify.DispatchResult, error)
}

// ParentDirectory resolves the guardians who should receive a class or branch
// notice. It returns internal inbox ids and contact details only to notify.
type ParentDirectory interface {
	ParentRecipients(ctx context.Context, tenantID, branchID, classLabel string) ([]notify.Recipient, error)
}

// NoticeDispatchSummary is the per-draft dispatch outcome returned to the UI.
type NoticeDispatchSummary struct {
	NoticeID   string `json:"noticeId"`
	Kind       string `json:"kind"`
	Recipients int    `json:"recipients"`
	Sent       int    `json:"sent"`
	Blocked    int    `json:"blocked"`
	Failed     int    `json:"failed"`
}

// UseNotices attaches the notify service to the timetable routes.
func (s *Server) UseNotices(dispatcher NoticeDispatcher) {
	if s == nil || s.Service == nil {
		return
	}
	s.Service.Dispatcher = dispatcher
}

func noticeOperationID(tenantID, branchID, draftID, recipientID string) string {
	return "timetable:" + hashOf(struct {
		Tenant    string `json:"tenant"`
		Branch    string `json:"branch"`
		Draft     string `json:"draft"`
		Recipient string `json:"recipient"`
	}{tenantID, branchID, draftID, recipientID})
}

func (s *Service) dispatchDrafts(ctx context.Context, tenantID, branchID string, drafts []NoticeDraft) ([]NoticeDispatchSummary, error) {
	if s.Dispatcher == nil {
		return nil, nil
	}
	if s.Parents == nil {
		return nil, fmt.Errorf("%w: parent directory is not configured", ErrNoticeDispatch)
	}
	summaries := make([]NoticeDispatchSummary, 0, len(drafts))
	var firstErr error
	for _, draft := range drafts {
		recipients, err := s.Parents.ParentRecipients(ctx, tenantID, branchID, strings.TrimSpace(draft.ClassLabel))
		if err != nil {
			return nil, fmt.Errorf("%w: parent directory lookup failed", ErrNoticeDispatch)
		}
		summary := NoticeDispatchSummary{
			NoticeID: draft.ID, Kind: draft.Kind, Recipients: len(recipients),
		}
		for _, recipient := range recipients {
			result, dispatchErr := s.Dispatcher.Dispatch(ctx, notify.Notice{
				TenantID: tenantID, BranchID: branchID,
				OperationID: noticeOperationID(tenantID, branchID, draft.ID, recipient.ID),
				Recipient:   recipient,
				Category:    draft.Kind,
				Title:       draft.Title,
				Body:        strings.TrimSpace(draft.BodyEn) + "\n\n" + strings.TrimSpace(draft.BodyUr),
				ShortText:   draft.BodyEn,
			})
			if dispatchErr != nil {
				summary.Failed++
				if firstErr == nil {
					firstErr = dispatchErr
				}
				continue
			}
			switch result.Status {
			case notify.DispatchSent:
				summary.Sent++
			case notify.DispatchBlocked:
				summary.Blocked++
			default:
				summary.Failed++
				if firstErr == nil {
					firstErr = errors.New("notice provider did not send")
				}
			}
		}
		summaries = append(summaries, summary)
	}
	if firstErr != nil {
		return summaries, ErrNoticeDispatch
	}
	return summaries, nil
}

// ParentRecipients returns one recipient per guardian linked to active
// students in the branch. A non-empty classLabel limits the notice to that
// class. Withdrawn consent is excluded. Tenant and branch context is set on
// the transaction so RLS applies.
func (s *PostgresStore) ParentRecipients(ctx context.Context, tenantID, branchID, classLabel string) ([]notify.Recipient, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	class := strings.TrimSpace(classLabel)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT DISTINCT g.id::text, COALESCE(g.phone_e164, '')
		FROM school.student_guardians sg
		JOIN school.students s
		  ON s.tenant_id = sg.tenant_id AND s.id = sg.student_id
		JOIN school.guardians g
		  ON g.tenant_id = sg.tenant_id AND g.id = sg.guardian_id
		WHERE sg.tenant_id = $1::uuid AND s.branch_id = $2::uuid
		  AND s.status <> 'archived'
		  AND g.contact_consent_state <> 'withdrawn'
		  AND ($3 = ''
		    OR lower(COALESCE(s.class_label, '')) = lower($3)
		    OR lower(btrim(COALESCE(s.class_label, '') || ' ' || COALESCE(s.section_label, ''))) = lower($3))
		ORDER BY 1`, tenant, branch, class)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	recipients := []notify.Recipient{}
	for rows.Next() {
		var recipient notify.Recipient
		if err := rows.Scan(&recipient.ID, &recipient.Phone); err != nil {
			return nil, err
		}
		recipients = append(recipients, recipient)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return recipients, nil
}
