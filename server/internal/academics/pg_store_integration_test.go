//go:build integration

package academics

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedAcademicsBranch(t *testing.T, db *sql.DB, tenant string) string {
	t.Helper()
	ctx := context.Background()
	branch := testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Academics Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "b-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresAcademicsPersistenceReplayAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedAcademicsBranch(t, owner, tenant)
	otherBranch := seedAcademicsBranch(t, owner, tenant)

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2026, 12, 18, 9, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { now = now.Add(time.Second); return now }}
	ctx := context.Background()

	custom, err := svc.SaveGrading(ctx, tenant, branch, "teacher-1", GradingInput{
		Preset: "custom", Scale: "gpa", OperationID: "pg-grading-1",
		Bands: []GradeBand{
			{Grade: "A", MinPercentX100: 8000, GpaX100: 400},
			{Grade: "F", MinPercentX100: 0, GpaX100: 0},
		},
	})
	if err != nil || custom.Config.Preset != "custom" {
		t.Fatalf("save grading = %+v err=%v", custom, err)
	}
	if _, err := svc.SaveGrading(ctx, tenant, branch, "teacher-1", GradingInput{
		Preset: "federal", OperationID: "pg-grading-1",
	}); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("grading operation conflict = %v", err)
	}

	entry, err := svc.PostDiary(ctx, tenant, branch, "teacher-1", DiaryInput{
		ClassLabel: "Grade 5-A", Subject: "Science", Title: "Homework 1",
		Body: "Read chapter 2", DueDate: "2026-12-20",
		Attachments: []string{"asset://photo-1"}, VoiceNoteRef: "asset://voice-1",
		OperationID: "pg-diary-1",
	})
	if err != nil {
		t.Fatalf("post diary: %v", err)
	}
	replay, err := svc.PostDiary(ctx, tenant, branch, "teacher-1", DiaryInput{
		ClassLabel: "Grade 5-A", Subject: "Science", Title: "Homework 1",
		Body: "Read chapter 2", DueDate: "2026-12-20",
		Attachments: []string{"asset://photo-1"}, VoiceNoteRef: "asset://voice-1",
		OperationID: "pg-diary-1",
	})
	if err != nil || replay.ID != entry.ID {
		t.Fatalf("diary replay = %+v err=%v", replay, err)
	}
	read, err := svc.MarkDiaryRead(ctx, tenant, branch, "teacher-1", entry.ID, DiaryReadInput{StudentID: "s-1", OperationID: "pg-read-1"})
	if err != nil || len(read.Reads) != 1 {
		t.Fatalf("mark read = %+v err=%v", read, err)
	}
	readReplay, err := svc.MarkDiaryRead(ctx, tenant, branch, "teacher-1", entry.ID, DiaryReadInput{StudentID: "s-1", OperationID: "pg-read-1"})
	if err != nil || len(readReplay.Reads) != 1 {
		t.Fatalf("read replay = %+v err=%v", readReplay, err)
	}
	if _, err := svc.MarkDiaryRead(ctx, tenant, branch, "teacher-1", entry.ID, DiaryReadInput{StudentID: "s-2", OperationID: "pg-read-1"}); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("read operation conflict = %v", err)
	}
	for i := 2; i <= 4; i++ {
		if _, err := svc.PostDiary(ctx, tenant, branch, "teacher-1", DiaryInput{
			ClassLabel: "Grade 5-A", Subject: "Science", Title: "Homework",
			DueDate: "2026-12-20", OperationID: "pg-diary-op-" + string(rune('0'+i)),
		}); err != nil {
			t.Fatalf("post diary %d: %v", i, err)
		}
	}
	page, err := svc.ListDiaryPage(ctx, tenant, branch, "")
	if err != nil || len(page.Items) != 4 || len(page.LoadWarnings) != 1 || page.LoadWarnings[0].Count != 4 {
		t.Fatalf("diary page items=%d warnings=%+v err=%v", len(page.Items), page.LoadWarnings, err)
	}
	reminders, err := svc.DiaryReminders(ctx, tenant, branch, "2026-12-18")
	if err != nil || len(reminders) != 4 {
		t.Fatalf("reminders = %+v err=%v", reminders, err)
	}
	readReminder := 0
	for _, reminder := range reminders {
		if reminder.ID == entry.ID {
			readReminder = reminder.ReadCount
		}
	}
	if readReminder != 1 {
		t.Fatalf("entry read count = %d, reminders = %+v", readReminder, reminders)
	}

	batch := GenerateInput{
		Term: "Term 1", ClassLabel: "Grade 9-A", Template: "ur", OperationID: "pg-report-1",
		Students: []StudentInput{
			{StudentID: "s-1", StudentName: "Sample One", RollNumber: "1", AttendancePresent: 18, AttendanceTotal: 20,
				Subjects: []SubjectInput{
					{Name: "Maths", MaxMarksX100: 10000, MarksX100: 8500},
					{Name: "Science", Components: []ComponentInput{
						{Name: "Theory", WeightPercent: 60, MaxMarksX100: 7000, MarksX100: 5600},
						{Name: "Practical", WeightPercent: 40, MaxMarksX100: 4000, MarksX100: 3600},
					}},
				}},
			{StudentID: "s-2", StudentName: "Sample Two", RollNumber: "2",
				Subjects: []SubjectInput{
					{Name: "Maths", MaxMarksX100: 10000, MarksX100: 7000},
					{Name: "Science", Status: "exempt", Reason: "Approved medical leave"},
				}},
		},
	}
	cards, err := svc.GenerateReportCards(ctx, tenant, branch, "teacher-1", batch)
	if err != nil || len(cards) != 2 {
		t.Fatalf("generate report cards = %+v err=%v", cards, err)
	}
	if cards[0].PercentageX100 != 8450 || cards[0].Grade != "A" || cards[0].Rank != 1 ||
		cards[1].TotalMarksX100 != 7000 || cards[1].MaxMarksX100 != 10000 || cards[1].Rank != 2 ||
		cards[0].Status != statusDraft || cards[0].VerificationToken != "" {
		t.Fatalf("generated cards = %+v", cards)
	}
	replayedCards, err := svc.GenerateReportCards(ctx, tenant, branch, "teacher-1", batch)
	if err != nil || len(replayedCards) != 2 || replayedCards[0].ID != cards[0].ID {
		t.Fatalf("report replay = %+v err=%v", replayedCards, err)
	}
	for _, step := range []struct {
		action, actor, op string
	}{
		{"submit", "teacher-1", "pg-wf-submit"}, {"moderate", "moderator-1", "pg-wf-moderate"},
		{"approve", "principal-1", "pg-wf-approve"}, {"publish", "principal-1", "pg-wf-publish"},
	} {
		if _, err := svc.ReportCardAction(ctx, tenant, branch, step.actor, cards[0].ID, step.action,
			ReportCardActionInput{OperationID: step.op}); err != nil {
			t.Fatalf("workflow %s: %v", step.action, err)
		}
	}
	publishReplay, err := svc.ReportCardAction(ctx, tenant, branch, "principal-1", cards[0].ID, "publish",
		ReportCardActionInput{OperationID: "pg-wf-publish"})
	if err != nil || len(publishReplay) != 2 || publishReplay[0].VerificationToken == "" || publishReplay[0].Status != statusPublished {
		t.Fatalf("publish replay = %+v err=%v", publishReplay, err)
	}
	oldToken := publishReplay[0].VerificationToken
	verified, err := svc.VerifyReportCard(ctx, tenant, branch, oldToken)
	if err != nil || !verified.Valid || verified.PercentageX100 != 8450 || verified.ExpiresAt == nil {
		t.Fatalf("verify = %+v err=%v", verified, err)
	}
	if _, err := svc.VerifyReportCard(ctx, tenant, otherBranch, oldToken); !errors.Is(err, ErrNotFound) {
		t.Fatalf("other branch verify = %v", err)
	}

	// A mandatory-reason revision starts as draft v2; the old QR stays live until
	// the new revision is moderated, approved and published again.
	if _, err := svc.ReviseReportCard(ctx, tenant, branch, "teacher-1", cards[0].ID, ReviseInput{
		OperationID: "pg-revise-no-reason", AttendancePresent: 18, AttendanceTotal: 20, Remarks: "Recheck",
		Subjects: []SubjectInput{{Name: "Maths", MaxMarksX100: 10000, MarksX100: 9500}},
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("revision without reason = %v", err)
	}
	revised, err := svc.ReviseReportCard(ctx, tenant, branch, "teacher-1", cards[0].ID, ReviseInput{
		OperationID: "pg-revise-1", Reason: "Marks recheck", AttendancePresent: 18, AttendanceTotal: 20, Remarks: "Recheck",
		Subjects: []SubjectInput{
			{Name: "Maths", MaxMarksX100: 10000, MarksX100: 9500},
			{Name: "Science", Components: []ComponentInput{
				{Name: "Theory", WeightPercent: 60, MaxMarksX100: 7000, MarksX100: 5600},
				{Name: "Practical", WeightPercent: 40, MaxMarksX100: 4000, MarksX100: 3600},
			}},
		},
	})
	if err != nil || revised.Status != statusDraft || revised.Version != 2 || revised.Reason != "Marks recheck" || revised.RevisionOf != cards[0].ID {
		t.Fatalf("revision = %+v err=%v", revised, err)
	}
	reviseReplay, err := svc.ReviseReportCard(ctx, tenant, branch, "teacher-1", cards[0].ID, ReviseInput{
		OperationID: "pg-revise-1", Reason: "Marks recheck", AttendancePresent: 18, AttendanceTotal: 20, Remarks: "Recheck",
		Subjects: []SubjectInput{
			{Name: "Maths", MaxMarksX100: 10000, MarksX100: 9500},
			{Name: "Science", Components: []ComponentInput{
				{Name: "Theory", WeightPercent: 60, MaxMarksX100: 7000, MarksX100: 5600},
				{Name: "Practical", WeightPercent: 40, MaxMarksX100: 4000, MarksX100: 3600},
			}},
		},
	})
	if err != nil || reviseReplay.ID != revised.ID {
		t.Fatalf("revision replay = %+v err=%v", reviseReplay, err)
	}
	if _, err := svc.VerifyReportCard(ctx, tenant, branch, oldToken); err != nil {
		t.Fatalf("old card before re-approval: %v", err)
	}
	for _, step := range []struct {
		action, actor, op string
	}{
		{"submit", "teacher-1", "pg-rev-submit"}, {"moderate", "moderator-1", "pg-rev-moderate"},
		{"approve", "principal-1", "pg-rev-approve"}, {"publish", "principal-1", "pg-rev-publish"},
	} {
		if _, err := svc.ReportCardAction(ctx, tenant, branch, step.actor, revised.ID, step.action,
			ReportCardActionInput{OperationID: step.op}); err != nil {
			t.Fatalf("revision workflow %s: %v", step.action, err)
		}
	}
	if _, err := svc.VerifyReportCard(ctx, tenant, branch, oldToken); !errors.Is(err, ErrNotFound) {
		t.Fatalf("superseded card verify = %v", err)
	}
	active, err := svc.ListReportCards(ctx, tenant, branch, "Grade 9-A", "Term 1")
	if err != nil || len(active) != 2 {
		t.Fatalf("active cards = %+v err=%v", active, err)
	}
	var newToken string
	for _, card := range active {
		if card.ID == revised.ID {
			newToken = card.VerificationToken
		}
	}
	verifiedNew, err := svc.VerifyReportCard(ctx, tenant, branch, newToken)
	if err != nil || !verifiedNew.Valid || verifiedNew.PercentageX100 != 8950 {
		t.Fatalf("new card verify = %+v err=%v", verifiedNew, err)
	}

	// A fresh connection reads the persisted JSONB document, signing key and audit.
	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart store: %v", err)
	}
	defer restarted.Close()
	state, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load state: %v", err)
	}
	if state.Grading.Preset != "custom" || len(state.Diary) != 4 || len(state.ReportCards) != 3 || state.VerificationKey == "" {
		t.Fatalf("persisted state = %+v", state)
	}
	restartedSvc := &Service{Store: restarted}
	if ok, err := restartedSvc.VerifyReportCard(ctx, tenant, branch, newToken); err != nil || !ok.Valid {
		t.Fatalf("verify after restart = %+v err=%v", ok, err)
	}
	for action, want := range map[string]int{
		"grading.saved": 1, "diary.posted": 4, "diary.read": 1, "report_cards.generated": 1,
		"report_cards.submit": 2, "report_cards.moderate": 2, "report_cards.approve": 2,
		"report_cards.publish": 2, "report_cards.revised": 1, "report_cards.superseded": 1,
	} {
		count := 0
		for _, event := range state.Audit {
			if event.Action == action {
				count++
			}
		}
		if count != want {
			t.Fatalf("audit action %s count = %d, want %d", action, count, want)
		}
	}
	// Replay did not append duplicate audit rows or duplicate cards/entries.
	if len(state.Audit) != 17 {
		t.Fatalf("audit = %+v", state.Audit)
	}
	if _, err := restarted.Save(ctx, tenant, branch, "teacher-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	otherState, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(otherState.Diary) != 0 || len(otherState.ReportCards) != 0 {
		t.Fatalf("other branch state = %+v err=%v", otherState, err)
	}

	// RLS: no tenant context and another tenant see no row.
	runtime := testsupport.RuntimeOpen(t, rawURL)
	defer runtime.Close()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("rls tx: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	var visible int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.academics_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.academics_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
}
