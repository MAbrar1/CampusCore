//go:build integration

package semantic

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strconv"
	"testing"

	"campuscore/server/internal/aiplan"
	"campuscore/server/internal/testsupport"
)

func withSemanticBranchTx(t *testing.T, db *sql.DB, tenant, branch string, fn func(ctx context.Context, tx *sql.Tx)) {
	t.Helper()
	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', 'false', true)`, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	fn(ctx, tx)
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
}

func seedSemanticBranch(t *testing.T, db *sql.DB, tenant string, active, archived int) (branch, classGroup string, students []string) {
	t.Helper()
	branch = testsupport.UUID()
	classGroup = testsupport.UUID()
	withSemanticBranchTx(t, db, tenant, branch, func(ctx context.Context, tx *sql.Tx) {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.branches
			  (id, tenant_id, branch_code, branch_name, timezone_id, status)
			VALUES ($1::uuid, $2::uuid, $3, 'Semantic Test Campus', 'Asia/Karachi', 'active')`,
			branch, tenant, "sem-"+branch[:8]); err != nil {
			t.Fatalf("seed branch: %v", err)
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.class_groups
			  (id, tenant_id, branch_id, academic_year, grade_label, section_label, status)
			VALUES ($1::uuid, $2::uuid, $3::uuid, '2026-2027', 'Grade 5', 'A', 'active')`,
			classGroup, tenant, branch); err != nil {
			t.Fatalf("seed class group: %v", err)
		}
		for i := 0; i < active+archived; i++ {
			id := testsupport.UUID()
			status := "active"
			if i >= active {
				status = "archived"
			}
			if _, err := tx.ExecContext(ctx, `
				INSERT INTO school.students
				  (id, tenant_id, branch_id, admission_number, legal_name, status,
				   academic_year, class_label, section_label, roll_number)
				VALUES ($1::uuid, $2::uuid, $3::uuid, $4, 'Semantic Learner', $5,
				        '2026-2027', 'Grade 5', 'A', $6)`,
				id, tenant, branch, fmt.Sprintf("sem-%s-%d", branch[:8], i), status, strconv.Itoa(i+1)); err != nil {
				t.Fatalf("seed student: %v", err)
			}
			students = append(students, id)
		}
	})
	return branch, classGroup, students
}

func seedSemanticAttendance(t *testing.T, db *sql.DB, tenant, branch, classGroup string, studentOne, studentTwo string) {
	t.Helper()
	withSemanticBranchTx(t, db, tenant, branch, func(ctx context.Context, tx *sql.Tx) {
		actor := testsupport.UUID()
		sessionOne, sessionTwo := testsupport.UUID(), testsupport.UUID()
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.attendance_sessions
			  (id, tenant_id, branch_id, class_group_id, session_date, session_code, state, created_by)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, '2026-12-10', 'morning', 'approved', $5::uuid),
			       ($6::uuid, $2::uuid, $3::uuid, $4::uuid, '2026-12-11', 'morning', 'approved', $5::uuid)`,
			sessionOne, tenant, branch, classGroup, actor, sessionTwo); err != nil {
			t.Fatalf("seed sessions: %v", err)
		}
		events := []struct {
			session, student, status, at string
		}{
			{sessionOne, studentOne, "present", "2026-12-10T08:00:00Z"},
			{sessionOne, studentOne, "absent", "2026-12-10T09:00:00Z"},
			{sessionOne, studentTwo, "present", "2026-12-10T08:05:00Z"},
			{sessionTwo, studentTwo, "late", "2026-12-11T08:00:00Z"},
		}
		for _, event := range events {
			if _, err := tx.ExecContext(ctx, `
				INSERT INTO school.attendance_events
				  (tenant_id, branch_id, session_id, student_id, status, actor_user_id, source, event_at, operation_id)
				VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6::uuid, 'manual', $7::timestamptz, $8::uuid)`,
				tenant, branch, event.session, event.student, event.status, actor, event.at, testsupport.UUID()); err != nil {
				t.Fatalf("seed event: %v", err)
			}
		}
	})
}

func seedSemanticFees(t *testing.T, db *sql.DB, tenant, branch, student string, entries [][]any) {
	t.Helper()
	withSemanticBranchTx(t, db, tenant, branch, func(ctx context.Context, tx *sql.Tx) {
		actor := testsupport.UUID()
		for _, entry := range entries {
			if _, err := tx.ExecContext(ctx, `
				INSERT INTO school.fee_ledger_entries
				  (tenant_id, branch_id, student_id, entry_type, amount_minor, currency, reference,
				   idempotency_key, actor_user_id, payment_method, posted_at)
				VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, 'PKR', 'Semantic fee',
				        $6, $7::uuid, $8, $9::timestamptz)`,
				tenant, branch, student, entry[0], entry[1], "sem-"+testsupport.UUID(), actor, entry[2], entry[3]); err != nil {
				t.Fatalf("seed fee: %v", err)
			}
		}
	})
}

func integerValue(t *testing.T, value any) int64 {
	t.Helper()
	switch n := value.(type) {
	case int64:
		return n
	case int32:
		return int64(n)
	case int:
		return int64(n)
	case string:
		parsed, err := strconv.ParseInt(n, 10, 64)
		if err == nil {
			return parsed
		}
	case []byte:
		parsed, err := strconv.ParseInt(string(n), 10, 64)
		if err == nil {
			return parsed
		}
	}
	t.Fatalf("value %T (%v) is not an integer", value, value)
	return 0
}

func TestPostgresSemanticMetricsScopeAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()

	branchOne, classOne, studentsOne := seedSemanticBranch(t, owner, tenant, 2, 1)
	branchTwo, classTwo, studentsTwo := seedSemanticBranch(t, owner, tenant, 1, 0)
	seedSemanticAttendance(t, owner, tenant, branchOne, classOne, studentsOne[0], studentsOne[1])
	seedSemanticAttendance(t, owner, tenant, branchTwo, classTwo, studentsTwo[0], studentsTwo[0])
	seedSemanticFees(t, owner, tenant, branchOne, studentsOne[0], [][]any{
		{"charge", int64(100000), nil, "2026-12-05T10:00:00Z"},
		{"payment", int64(60000), "cash", "2026-12-06T10:00:00Z"},
		{"payment", int64(15000), "bank_transfer", "2026-12-07T10:00:00Z"},
		{"charge", int64(9999), nil, "2027-01-05T10:00:00Z"},
	})
	seedSemanticFees(t, owner, tenant, branchTwo, studentsTwo[0], [][]any{
		{"payment", int64(5000), "cash", "2026-12-06T10:00:00Z"},
	})

	pg, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("postgres: %v", err)
	}
	defer pg.Close()
	planner := &Planner{Executor: pg}
	ctx := context.Background()
	admin := aiplan.Principal{
		TenantID: tenant, UserID: "owner-1", TenantAdmin: true,
		Permissions: allPermissions(),
	}

	// Student count per class and section, archived excluded, one branch selected.
	classFilter := map[string]string{"branch": branchOne, "class": "Grade 5-A"}
	students, err := planner.Run(ctx, aiplan.Plan{Metric: MetricStudentCount, Filters: classFilter}, admin)
	if err != nil {
		t.Fatalf("student_count: %v", err)
	}
	if students.RowCount != 1 || students.Columns[0] != "class_label" || students.Rows[0][0] != "Grade 5" ||
		students.Rows[0][1] != "A" || integerValue(t, students.Rows[0][2]) != 2 {
		t.Fatalf("student_count = %+v", students)
	}
	otherStudents, err := planner.Run(ctx, aiplan.Plan{
		Metric: MetricStudentCount, Filters: map[string]string{"branch": branchTwo, "class": "Grade 5-A"},
	}, admin)
	if err != nil || otherStudents.RowCount != 1 || integerValue(t, otherStudents.Rows[0][2]) != 1 {
		t.Fatalf("student_count branch two = %+v %v", otherStudents, err)
	}
	// A tenant admin with no branch filter spans both branches.
	allStudents, err := planner.Run(ctx, aiplan.Plan{
		Metric: MetricStudentCount, Filters: map[string]string{"class": "Grade 5-A"},
	}, admin)
	if err != nil || allStudents.RowCount != 1 || integerValue(t, allStudents.Rows[0][2]) != 3 {
		t.Fatalf("student_count all branches = %+v %v", allStudents, err)
	}

	// Attendance uses the latest mark per student and session inside the date range.
	attendance, err := planner.Run(ctx, aiplan.Plan{
		Metric: MetricAttendanceSummary,
		Filters: map[string]string{
			"branch": branchOne, "class": "Grade 5-A", "from": "2026-12-10", "to": "2026-12-10",
		},
	}, admin)
	if err != nil {
		t.Fatalf("attendance_summary: %v", err)
	}
	if attendance.RowCount != 2 || attendance.Rows[0][0] != "absent" || integerValue(t, attendance.Rows[0][1]) != 1 ||
		attendance.Rows[1][0] != "present" || integerValue(t, attendance.Rows[1][1]) != 1 {
		t.Fatalf("attendance_summary = %+v", attendance)
	}

	// Fee totals stay in integer minor units and respect the half-open date range.
	fees, err := planner.Run(ctx, aiplan.Plan{
		Metric: MetricFeeCollectionTotals,
		Filters: map[string]string{
			"branch": branchOne, "from": "2026-12-01", "to": "2026-12-31",
		},
	}, admin)
	if err != nil {
		t.Fatalf("fee_collection_totals: %v", err)
	}
	if fees.RowCount != 2 || fees.Rows[0][0] != "charge" || integerValue(t, fees.Rows[0][1]) != 100000 ||
		integerValue(t, fees.Rows[0][2]) != 1 || fees.Rows[1][0] != "payment" ||
		integerValue(t, fees.Rows[1][1]) != 75000 || integerValue(t, fees.Rows[1][2]) != 2 {
		t.Fatalf("fee_collection_totals = %+v", fees)
	}

	// A branch-scoped teacher sees only their branch through SQL and RLS.
	teacher := aiplan.Principal{
		TenantID: tenant, UserID: "teacher-1",
		BranchIDs:   map[string]bool{branchOne: true},
		Permissions: map[string]bool{"students.read": true, "attendance.read": true},
	}
	scoped, err := planner.Run(ctx, aiplan.Plan{
		Metric: MetricStudentCount, Filters: map[string]string{"class": "Grade 5-A"},
	}, teacher)
	if err != nil || scoped.RowCount != 1 || integerValue(t, scoped.Rows[0][2]) != 2 {
		t.Fatalf("teacher student_count = %+v %v", scoped, err)
	}
	if _, err := planner.Run(ctx, aiplan.Plan{Metric: MetricFeeCollectionTotals}, teacher); !errors.Is(err, aiplan.ErrPermission) {
		t.Fatalf("teacher fee metric = %v, want ErrPermission", err)
	}

	// Another tenant cannot read this tenant's rows.
	otherAdmin := aiplan.Principal{
		TenantID: otherTenant, UserID: "other-1", TenantAdmin: true, Permissions: allPermissions(),
	}
	crossTenant, err := planner.Run(ctx, aiplan.Plan{
		Metric: MetricStudentCount, Filters: map[string]string{"branch": branchOne},
	}, otherAdmin)
	if err != nil || crossTenant.RowCount != 0 {
		t.Fatalf("cross-tenant student_count = %+v %v", crossTenant, err)
	}
}
