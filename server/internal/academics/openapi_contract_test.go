package academics

import (
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"strconv"
	"strings"
	"testing"

	"gopkg.in/yaml.v3"

	"campuscore/server/internal/exam"
	"campuscore/server/internal/library"
	"campuscore/server/internal/payroll"
	"campuscore/server/internal/quran"
	"campuscore/server/internal/safety"
	"campuscore/server/internal/staff"
	"campuscore/server/internal/stores"
	"campuscore/server/internal/timetable"
	"campuscore/server/internal/transport"
	"campuscore/server/internal/workload"
)

// TestOpenAPIRefsAndAcademicsContract guards contracts/openapi.yaml in CI.
// Every internal $ref must resolve, and the new academics workflow, revision,
// parent diary and verification schemas must match the server JSON structs.
func TestOpenAPIRefsAndAcademicsContract(t *testing.T) {
	contractPath := filepath.Join("..", "..", "..", "contracts", "openapi.yaml")
	if root := strings.TrimSpace(os.Getenv("CAMPUSCORE_REPO_ROOT")); root != "" {
		contractPath = filepath.Join(root, "contracts", "openapi.yaml")
	}
	raw, err := os.ReadFile(contractPath)
	if err != nil {
		t.Fatalf("read contracts/openapi.yaml: %v", err)
	}
	var doc map[string]any
	if err := yaml.Unmarshal(raw, &doc); err != nil {
		t.Fatalf("decode contracts/openapi.yaml: %v", err)
	}

	var refs []string
	var walk func(any, string)
	walk = func(node any, path string) {
		switch value := node.(type) {
		case map[string]any:
			for key, child := range value {
				if key == "$ref" {
					ref, ok := child.(string)
					if !ok {
						t.Errorf("%s: $ref is not a string", path)
						continue
					}
					refs = append(refs, ref)
				}
				walk(child, path+"/"+key)
			}
		case []any:
			for i, child := range value {
				walk(child, path+"/"+strconv.Itoa(i))
			}
		}
	}
	walk(doc, "")
	if len(refs) == 0 {
		t.Fatal("contracts/openapi.yaml has no $ref entries")
	}
	for _, ref := range refs {
		if _, ok := resolveOpenAPIRef(doc, ref); !ok {
			t.Errorf("unresolved internal $ref %q", ref)
		}
	}

	// Request handlers decode into zero values and reject missing required
	// fields in validation, so their required keys are listed explicitly.
	requestRequired := map[string]map[string]bool{
		"AcademicsReportCardActionInput": {"branchId": true, "operationId": true},
		"AcademicsReportCardReviseInput": {
			"branchId": true, "operationId": true, "reason": true, "subjects": true,
		},
		"AcademicsParentDiaryReadInput": {
			"guardianId": true, "childId": true, "operationId": true,
		},
	}
	cases := []struct {
		goType reflect.Type
		schema string
	}{
		{reflect.TypeOf(ReportCard{}), "AcademicsReportCard"},
		{reflect.TypeOf(Verification{}), "AcademicsVerification"},
		{reflect.TypeOf(ParentDiaryEntry{}), "AcademicsParentDiaryEntry"},
		{reflect.TypeOf(ParentDiaryPage{}), "AcademicsParentDiaryPage"},
		{reflect.TypeOf(ParentChild{}), "AcademicsParentChild"},
		{reflect.TypeOf(reportActionBody{}), "AcademicsReportCardActionInput"},
		{reflect.TypeOf(reviseBody{}), "AcademicsReportCardReviseInput"},
		{reflect.TypeOf(parentReadBody{}), "AcademicsParentDiaryReadInput"},
		{reflect.TypeOf(timetable.Conflict{}), "TimetableConflict"},
		{reflect.TypeOf(timetable.Period{}), "TimetablePeriod"},
		{reflect.TypeOf(timetable.Slot{}), "TimetableSlot"},
		{reflect.TypeOf(timetable.TeacherConstraint{}), "TimetableTeacherConstraint"},
		{reflect.TypeOf(timetable.TimetableEntry{}), "TimetableEntry"},
		{reflect.TypeOf(timetable.TimetableDayLoad{}), "TimetableDayLoad"},
		{reflect.TypeOf(timetable.TeacherLoad{}), "TimetableTeacherLoad"},
		{reflect.TypeOf(timetable.TimetableView{}), "TimetableView"},
		{reflect.TypeOf(timetable.Timings{}), "TimetableTimings"},
		{reflect.TypeOf(timetable.RamadanWindow{}), "TimetableRamadanWindow"},
		{reflect.TypeOf(timetable.Term{}), "TimetableTerm"},
		{reflect.TypeOf(timetable.CalendarEvent{}), "TimetableCalendarEvent"},
		{reflect.TypeOf(timetable.Calendar{}), "TimetableCalendar"},
		{reflect.TypeOf(timetable.NoticeDraft{}), "TimetableNoticeDraft"},
		{reflect.TypeOf(timetable.CalendarView{}), "TimetableCalendarView"},
		{reflect.TypeOf(timetable.TeachingDays{}), "TimetableTeachingDays"},
		{reflect.TypeOf(timetable.TimingWindow{}), "TimetableTimingWindow"},
		{reflect.TypeOf(timetable.SyllabusRange{}), "TimetableSyllabusRange"},
		{reflect.TypeOf(timetable.ExamPaper{}), "TimetableExamPaper"},
		{reflect.TypeOf(timetable.AssessmentCycle{}), "TimetableAssessmentCycle"},
		{reflect.TypeOf(timetable.TermWeight{}), "TimetableTermWeight"},
		{reflect.TypeOf(timetable.AssessmentTeacherLoad{}), "TimetableAssessmentTeacherLoad"},
		{reflect.TypeOf(timetable.AssessmentView{}), "TimetableAssessmentView"},
		{reflect.TypeOf(timetable.ClosureResult{}), "TimetableClosureResult"},
		{reflect.TypeOf(timetable.NoticeDispatchSummary{}), "TimetableNoticeDispatchSummary"},
		{reflect.TypeOf(exam.PaperView{}), "ExamPaperView"},
		{reflect.TypeOf(exam.PaperInput{}), "ExamPaperInput"},
		{reflect.TypeOf(exam.PaperActionInput{}), "ExamPaperActionInput"},
		{reflect.TypeOf(exam.SeatAccommodations{}), "ExamSeatAccommodations"},
		{reflect.TypeOf(exam.Seat{}), "ExamSeat"},
		{reflect.TypeOf(exam.Duty{}), "ExamDuty"},
		{reflect.TypeOf(exam.InvigilatorLoad{}), "ExamInvigilatorLoad"},
		{reflect.TypeOf(exam.SeatingPlan{}), "ExamSeatingPlan"},
		{reflect.TypeOf(exam.SeatingInput{}), "ExamSeatingInput"},
		{reflect.TypeOf(exam.AttendanceMarkInput{}), "ExamAttendanceMarkInput"},
		{reflect.TypeOf(exam.AttendanceInput{}), "ExamAttendanceInput"},
		{reflect.TypeOf(exam.AttendanceRecord{}), "ExamAttendanceRecord"},
		{reflect.TypeOf(exam.Accommodation{}), "ExamAccommodation"},
		{reflect.TypeOf(exam.AccommodationInput{}), "ExamAccommodationInput"},
		{reflect.TypeOf(exam.GracePolicy{}), "ExamGracePolicy"},
		{reflect.TypeOf(exam.PolicyInput{}), "ExamPolicyInput"},
		{reflect.TypeOf(exam.MarkEntry{}), "ExamMarkEntry"},
		{reflect.TypeOf(exam.PolicyPreviewInput{}), "ExamPolicyPreviewInput"},
		{reflect.TypeOf(exam.MarkAdjustment{}), "ExamMarkAdjustment"},
		{reflect.TypeOf(exam.PolicyPreview{}), "ExamPolicyPreview"},
		{reflect.TypeOf(exam.PolicyApplication{}), "ExamPolicyApplication"},
		{reflect.TypeOf(exam.PolicyApplyInput{}), "ExamPolicyApplyInput"},
		{reflect.TypeOf(exam.ModerationCase{}), "ExamModerationCase"},
		{reflect.TypeOf(exam.ModerationMarkInput{}), "ExamModerationMarkInput"},
		{reflect.TypeOf(exam.ResolveCaseInput{}), "ExamResolveCaseInput"},
		{reflect.TypeOf(exam.Recheck{}), "ExamRecheck"},
		{reflect.TypeOf(exam.RecheckInput{}), "ExamRecheckInput"},
		{reflect.TypeOf(exam.RecheckDecisionInput{}), "ExamRecheckDecisionInput"},
		{reflect.TypeOf(exam.MarkChange{}), "ExamMarkChange"},
		{reflect.TypeOf(exam.Session{}), "ExamSession"},
		{reflect.TypeOf(exam.SessionInput{}), "ExamSessionInput"},
		{reflect.TypeOf(exam.SessionActionInput{}), "ExamSessionActionInput"},
		{reflect.TypeOf(exam.SessionOpenResult{}), "ExamSessionOpenResult"},
		{reflect.TypeOf(exam.VaultOpenInput{}), "ExamVaultOpenInput"},
		{reflect.TypeOf(exam.VaultOpenResult{}), "ExamVaultOpenResult"},
		{reflect.TypeOf(exam.CustodyBundle{}), "ExamCustodyBundle"},
		{reflect.TypeOf(exam.CustodyHold{}), "ExamCustodyHold"},
		{reflect.TypeOf(exam.CustodyBundleInput{}), "ExamCustodyBundleInput"},
		{reflect.TypeOf(exam.CustodyTransitionInput{}), "ExamCustodyTransitionInput"},
		{reflect.TypeOf(exam.AccessLog{}), "ExamAccessLog"},
		{reflect.TypeOf(exam.Evidence{}), "ExamEvidence"},
		{reflect.TypeOf(exam.EvidenceLog{}), "ExamEvidenceLog"},
		{reflect.TypeOf(exam.ExamOverview{}), "ExamOverview"},
		{reflect.TypeOf(quran.LogEntry{}), "QuranLogEntry"},
		{reflect.TypeOf(quran.Assignment{}), "QuranAssignment"},
		{reflect.TypeOf(quran.QariLoad{}), "QuranQariLoad"},
		{reflect.TypeOf(quran.RevisionItem{}), "QuranRevisionItem"},
		{reflect.TypeOf(quran.ParentPolicy{}), "QuranParentPolicy"},
		{reflect.TypeOf(quran.PortionProgress{}), "QuranPortionProgress"},
		{reflect.TypeOf(quran.Progress{}), "QuranProgress"},
		{reflect.TypeOf(quran.ParentView{}), "QuranParentView"},
		{reflect.TypeOf(quran.Overview{}), "QuranOverview"},
		{reflect.TypeOf(quran.LogInput{}), "QuranLogInput"},
		{reflect.TypeOf(quran.AssignInput{}), "QuranAssignInput"},
		{reflect.TypeOf(quran.AssignmentResult{}), "QuranAssignmentResult"},
		{reflect.TypeOf(quran.RevisionInput{}), "QuranRevisionInput"},
		{reflect.TypeOf(quran.ReviewInput{}), "QuranReviewInput"},
		{reflect.TypeOf(quran.ParentPolicyInput{}), "QuranParentPolicyInput"},
		{reflect.TypeOf(staff.Profile{}), "StaffProfile"},
		{reflect.TypeOf(staff.Document{}), "StaffDocument"},
		{reflect.TypeOf(staff.AttendanceRecord{}), "StaffAttendanceRecord"},
		{reflect.TypeOf(staff.LeaveRequest{}), "StaffLeaveRequest"},
		{reflect.TypeOf(staff.LeaveBalance{}), "StaffLeaveBalance"},
		{reflect.TypeOf(staff.Substitution{}), "StaffSubstitution"},
		{reflect.TypeOf(staff.SelfServiceRequest{}), "StaffSelfServiceRequest"},
		{reflect.TypeOf(staff.ContractAlert{}), "StaffContractAlert"},
		{reflect.TypeOf(staff.Overview{}), "StaffOverview"},
		{reflect.TypeOf(staff.ProfileInput{}), "StaffProfileInput"},
		{reflect.TypeOf(staff.DocumentInput{}), "StaffDocumentInput"},
		{reflect.TypeOf(staff.AttendanceInput{}), "StaffAttendanceInput"},
		{reflect.TypeOf(staff.LeaveInput{}), "StaffLeaveInput"},
		{reflect.TypeOf(staff.DecisionInput{}), "StaffDecisionInput"},
		{reflect.TypeOf(staff.SelfServiceInput{}), "StaffSelfServiceInput"},
		{reflect.TypeOf(staff.AlertRunInput{}), "StaffAlertRunInput"},
		{reflect.TypeOf(workload.Slot{}), "WorkloadSlot"},
		{reflect.TypeOf(workload.Load{}), "WorkloadLoad"},
		{reflect.TypeOf(workload.Substitution{}), "WorkloadSubstitution"},
		{reflect.TypeOf(workload.Duty{}), "WorkloadDuty"},
		{reflect.TypeOf(workload.Swap{}), "WorkloadSwap"},
		{reflect.TypeOf(workload.Alert{}), "WorkloadAlert"},
		{reflect.TypeOf(workload.StaffCount{}), "WorkloadStaffCount"},
		{reflect.TypeOf(workload.Fairness{}), "WorkloadFairness"},
		{reflect.TypeOf(workload.Overview{}), "WorkloadOverview"},
		{reflect.TypeOf(workload.SlotInput{}), "WorkloadSlotInput"},
		{reflect.TypeOf(workload.SubstitutionInput{}), "WorkloadSubstitutionInput"},
		{reflect.TypeOf(workload.DecisionInput{}), "WorkloadDecisionInput"},
		{reflect.TypeOf(workload.DutyInput{}), "WorkloadDutyInput"},
		{reflect.TypeOf(workload.SwapInput{}), "WorkloadSwapInput"},
		{reflect.TypeOf(payroll.SalaryProfile{}), "PayrollSalaryProfile"},
		{reflect.TypeOf(payroll.PayComponent{}), "PayrollPayComponent"},
		{reflect.TypeOf(payroll.TaxSlab{}), "PayrollTaxSlab"},
		{reflect.TypeOf(payroll.StatutoryRules{}), "PayrollStatutoryRules"},
		{reflect.TypeOf(payroll.TaxLine{}), "PayrollTaxLine"},
		{reflect.TypeOf(payroll.Payslip{}), "PayrollPayslip"},
		{reflect.TypeOf(payroll.PayrollRun{}), "PayrollRun"},
		{reflect.TypeOf(payroll.PayslipAccess{}), "PayrollPayslipAccess"},
		{reflect.TypeOf(payroll.PayslipEvent{}), "PayrollPayslipEvent"},
		{reflect.TypeOf(payroll.PayslipLine{}), "PayrollPayslipLine"},
		{reflect.TypeOf(payroll.PayslipDocument{}), "PayrollPayslipDocument"},
		{reflect.TypeOf(payroll.Overview{}), "PayrollOverview"},
		{reflect.TypeOf(payroll.Advisory{}), "PayrollAdvisory"},
		{reflect.TypeOf(payroll.SalaryInput{}), "PayrollSalaryInput"},
		{reflect.TypeOf(payroll.RulesInput{}), "PayrollRulesInput"},
		{reflect.TypeOf(payroll.RunInput{}), "PayrollRunInput"},
		{reflect.TypeOf(payroll.WhatIfInput{}), "PayrollWhatIfInput"},
		{reflect.TypeOf(payroll.IncrementInput{}), "PayrollIncrementInput"},
		{reflect.TypeOf(payroll.HireInput{}), "PayrollHireInput"},
		{reflect.TypeOf(payroll.ApprovalInput{}), "PayrollApprovalInput"},
		{reflect.TypeOf(payroll.ReleaseInput{}), "PayrollReleaseInput"},
		{reflect.TypeOf(payroll.PayslipStatusInput{}), "PayrollPayslipStatusInput"},
		{reflect.TypeOf(payroll.PayslipConfirmInput{}), "PayrollPayslipConfirmInput"},
		{reflect.TypeOf(payroll.PayslipOpenInput{}), "PayrollPayslipOpenInput"},
		{reflect.TypeOf(transport.StopStudent{}), "TransportStopStudent"},
		{reflect.TypeOf(transport.Stop{}), "TransportStop"},
		{reflect.TypeOf(transport.Route{}), "TransportRoute"},
		{reflect.TypeOf(transport.Vehicle{}), "TransportVehicle"},
		{reflect.TypeOf(transport.Driver{}), "TransportDriver"},
		{reflect.TypeOf(transport.Trip{}), "TransportTrip"},
		{reflect.TypeOf(transport.BoardingScan{}), "TransportBoardingScan"},
		{reflect.TypeOf(transport.Notification{}), "TransportNotification"},
		{reflect.TypeOf(transport.Alert{}), "TransportAlert"},
		{reflect.TypeOf(transport.FeeChange{}), "TransportFeeChange"},
		{reflect.TypeOf(transport.LiveLocation{}), "TransportLiveLocation"},
		{reflect.TypeOf(transport.Overview{}), "TransportOverview"},
		{reflect.TypeOf(transport.LocationInput{}), "TransportLocationInput"},
		{reflect.TypeOf(transport.ScanInput{}), "TransportScanInput"},
		{reflect.TypeOf(transport.ScopeInput{}), "TransportScopeInput"},
		{reflect.TypeOf(stores.Supplier{}), "StoresSupplier"},
		{reflect.TypeOf(stores.Item{}), "StoresItem"},
		{reflect.TypeOf(stores.StockMovement{}), "StoresStockMovement"},
		{reflect.TypeOf(stores.Sale{}), "StoresSale"},
		{reflect.TypeOf(stores.Order{}), "StoresOrder"},
		{reflect.TypeOf(stores.MenuEntry{}), "StoresMenuEntry"},
		{reflect.TypeOf(stores.Allergy{}), "StoresAllergy"},
		{reflect.TypeOf(stores.WalletEntry{}), "StoresWalletEntry"},
		{reflect.TypeOf(stores.WalletLimit{}), "StoresWalletLimit"},
		{reflect.TypeOf(stores.WalletAccount{}), "StoresWalletAccount"},
		{reflect.TypeOf(stores.ReorderSuggestion{}), "StoresReorderSuggestion"},
		{reflect.TypeOf(stores.Overview{}), "StoresOverview"},
		{reflect.TypeOf(stores.SupplierInput{}), "StoresSupplierInput"},
		{reflect.TypeOf(stores.ItemInput{}), "StoresItemInput"},
		{reflect.TypeOf(stores.MovementInput{}), "StoresMovementInput"},
		{reflect.TypeOf(stores.SaleInput{}), "StoresSaleInput"},
		{reflect.TypeOf(stores.OrderInput{}), "StoresOrderInput"},
		{reflect.TypeOf(stores.MenuInput{}), "StoresMenuInput"},
		{reflect.TypeOf(stores.AllergyInput{}), "StoresAllergyInput"},
		{reflect.TypeOf(stores.WalletTopUpInput{}), "StoresWalletTopUpInput"},
		{reflect.TypeOf(stores.WalletSpendInput{}), "StoresWalletSpendInput"},
		{reflect.TypeOf(stores.WalletRefundInput{}), "StoresWalletRefundInput"},
		{reflect.TypeOf(stores.WalletLimitInput{}), "StoresWalletLimitInput"},
		{reflect.TypeOf(stores.ReorderActionInput{}), "StoresReorderActionInput"},
		{reflect.TypeOf(stores.ScopeInput{}), "StoresScopeInput"},
		{reflect.TypeOf(library.Book{}), "LibraryBook"},
		{reflect.TypeOf(library.Loan{}), "LibraryLoan"},
		{reflect.TypeOf(library.Fine{}), "LibraryFine"},
		{reflect.TypeOf(library.Reminder{}), "LibraryReminder"},
		{reflect.TypeOf(library.Policy{}), "LibraryPolicy"},
		{reflect.TypeOf(library.Visit{}), "LibraryVisit"},
		{reflect.TypeOf(library.HostNotice{}), "LibraryHostNotice"},
		{reflect.TypeOf(library.BlocklistEntry{}), "LibraryBlocklistEntry"},
		{reflect.TypeOf(library.Overview{}), "LibraryOverview"},
		{reflect.TypeOf(library.BookInput{}), "LibraryBookInput"},
		{reflect.TypeOf(library.PolicyInput{}), "LibraryPolicyInput"},
		{reflect.TypeOf(library.IssueInput{}), "LibraryIssueInput"},
		{reflect.TypeOf(library.ActionInput{}), "LibraryActionInput"},
		{reflect.TypeOf(library.OverdueResult{}), "LibraryOverdueResult"},
		{reflect.TypeOf(library.VisitorInput{}), "LibraryVisitorInput"},
		{reflect.TypeOf(library.CheckInInput{}), "LibraryCheckInInput"},
		{reflect.TypeOf(library.BlocklistInput{}), "LibraryBlocklistInput"},
		{reflect.TypeOf(safety.IncidentFollowUp{}), "SafetyIncidentFollowUp"},
		{reflect.TypeOf(safety.Incident{}), "SafetyIncident"},
		{reflect.TypeOf(safety.EvidenceEntry{}), "SafetyEvidenceEntry"},
		{reflect.TypeOf(safety.ProtectionStep{}), "SafetyProtectionStep"},
		{reflect.TypeOf(safety.ProtectionCase{}), "SafetyProtectionCase"},
		{reflect.TypeOf(safety.CounsellingSession{}), "SafetyCounsellingSession"},
		{reflect.TypeOf(safety.ConsentEvent{}), "SafetyConsentEvent"},
		{reflect.TypeOf(safety.HealthVisit{}), "SafetyHealthVisit"},
		{reflect.TypeOf(safety.MedicationLog{}), "SafetyMedicationLog"},
		{reflect.TypeOf(safety.HealthReminder{}), "SafetyHealthReminder"},
		{reflect.TypeOf(safety.EmergencyCard{}), "SafetyEmergencyCard"},
		{reflect.TypeOf(safety.OutbreakFlag{}), "SafetyOutbreakFlag"},
		{reflect.TypeOf(safety.Overview{}), "SafetyOverview"},
		{reflect.TypeOf(safety.IncidentInput{}), "SafetyIncidentInput"},
		{reflect.TypeOf(safety.FollowUpInput{}), "SafetyFollowUpInput"},
		{reflect.TypeOf(safety.ProtectionInput{}), "SafetyProtectionInput"},
		{reflect.TypeOf(safety.ProtectionStepInput{}), "SafetyProtectionStepInput"},
		{reflect.TypeOf(safety.CounsellingInput{}), "SafetyCounsellingInput"},
		{reflect.TypeOf(safety.ConsentInput{}), "SafetyConsentInput"},
		{reflect.TypeOf(safety.HealthVisitInput{}), "SafetyHealthVisitInput"},
		{reflect.TypeOf(safety.MedicationInput{}), "SafetyMedicationInput"},
		{reflect.TypeOf(safety.ReminderInput{}), "SafetyReminderInput"},
		{reflect.TypeOf(safety.EmergencyCardInput{}), "SafetyEmergencyCardInput"},
		{reflect.TypeOf(safety.OutbreakInput{}), "SafetyOutbreakInput"},
	}
	for _, tc := range cases {
		schema, ok := openAPIComponentSchema(doc, tc.schema)
		if !ok {
			t.Errorf("missing component schema %s", tc.schema)
			continue
		}
		props, required := goJSONContract(tc.goType)
		if override, ok := requestRequired[tc.schema]; ok {
			required = override
		}
		schemaProps := stringSet(t, schema["properties"], tc.schema+".properties")
		schemaRequired := stringSet(t, schema["required"], tc.schema+".required")
		compareStringSets(t, tc.schema+" properties", schemaProps, props)
		compareStringSets(t, tc.schema+" required", schemaRequired, required)
		if allowed, ok := schema["additionalProperties"].(bool); !ok || allowed {
			t.Errorf("%s: additionalProperties must be false", tc.schema)
		}
	}

	parentPage, _ := openAPIComponentSchema(doc, "AcademicsParentDiaryPage")
	assertOpenAPIRefAt(t, parentPage, "#/components/schemas/AcademicsParentChild", "properties", "child")
	assertOpenAPIRefAt(t, parentPage, "#/components/schemas/AcademicsParentDiaryEntry", "properties", "items", "items")
	assertOpenAPIRefAt(t, parentPage, "#/components/schemas/AcademicsHomeworkLoadWarning", "properties", "loadWarnings", "items")
	reportCard, _ := openAPIComponentSchema(doc, "AcademicsReportCard")
	assertOpenAPIRefAt(t, reportCard, "#/components/schemas/AcademicsSubjectResult", "properties", "subjects", "items")

	for _, action := range []string{"submit", "moderate", "approve", "publish"} {
		response := openAPIResponseSchema(t, doc, "/v1/academics/report-cards/{cardId}/"+action, "post", "200")
		assertOpenAPIRefAt(t, response, "#/components/schemas/AcademicsReportCard", "properties", "items", "items")
	}
	revise := openAPIResponseSchema(t, doc, "/v1/academics/report-cards/{cardId}/revise", "post", "201")
	if got := nestedString(revise, "$ref"); got != "#/components/schemas/AcademicsReportCard" {
		t.Errorf("revise 201 schema $ref = %q", got)
	}
	parentDiary := openAPIResponseSchema(t, doc, "/v1/academics/parent/diary", "get", "200")
	if got := nestedString(parentDiary, "$ref"); got != "#/components/schemas/AcademicsParentDiaryPage" {
		t.Errorf("parent diary 200 schema $ref = %q", got)
	}
	parentRead := openAPIResponseSchema(t, doc, "/v1/academics/parent/diary/{entryId}/read", "post", "200")
	if got := nestedString(parentRead, "$ref"); got != "#/components/schemas/AcademicsParentDiaryEntry" {
		t.Errorf("parent diary read 200 schema $ref = %q", got)
	}
	verify := openAPIResponseSchema(t, doc, "/v1/academics/report-cards/verify/{token}", "get", "200")
	if got := nestedString(verify, "$ref"); got != "#/components/schemas/AcademicsVerification" {
		t.Errorf("verify 200 schema $ref = %q", got)
	}
	parentReadRequest := openAPIRequestBodySchema(t, doc, "/v1/academics/parent/diary/{entryId}/read", "post")
	if got := nestedString(parentReadRequest, "$ref"); got != "#/components/schemas/AcademicsParentDiaryReadInput" {
		t.Errorf("parent diary read request $ref = %q", got)
	}

	timetableResponses := []struct {
		path, method, status, schema string
	}{
		{"/v1/timetable", "get", "200", "TimetableView"},
		{"/v1/timetable/publish", "post", "200", "TimetableView"},
		{"/v1/timetable/calendar", "get", "200", "TimetableCalendarView"},
		{"/v1/timetable/calendar", "put", "200", "TimetableCalendarView"},
		{"/v1/timetable/calendar/closures", "post", "201", "TimetableClosureResult"},
		{"/v1/timetable/calendar/teaching-days", "get", "200", "TimetableTeachingDays"},
		{"/v1/timetable/calendar/timings", "get", "200", "TimetableTimingWindow"},
		{"/v1/timetable/assessments", "get", "200", "TimetableAssessmentView"},
		{"/v1/timetable/assessments", "put", "200", "TimetableAssessmentView"},
	}
	for _, item := range timetableResponses {
		response := openAPIResponseSchema(t, doc, item.path, item.method, item.status)
		if got := nestedString(response, "$ref"); got != "#/components/schemas/"+item.schema {
			t.Errorf("%s %s %s schema $ref = %q, want %s", item.method, item.path, item.status, got, item.schema)
		}
	}
	timetableRefs := []struct {
		schema string
		path   []string
		want   string
	}{
		{"TimetableView", []string{"properties", "entries", "items"}, "#/components/schemas/TimetableEntry"},
		{"TimetableView", []string{"properties", "loads", "items"}, "#/components/schemas/TimetableTeacherLoad"},
		{"TimetableCalendarView", []string{"properties", "calendar"}, "#/components/schemas/TimetableCalendar"},
		{"TimetableCalendar", []string{"properties", "events", "items"}, "#/components/schemas/TimetableCalendarEvent"},
		{"TimetableAssessmentView", []string{"properties", "items", "items"}, "#/components/schemas/TimetableAssessmentCycle"},
		{"TimetableAssessmentView", []string{"properties", "noticeDrafts", "items"}, "#/components/schemas/TimetableNoticeDraft"},
		{"TimetableClosureResult", []string{"properties", "event"}, "#/components/schemas/TimetableCalendarEvent"},
		{"TimetableClosureResult", []string{"properties", "noticeDraft"}, "#/components/schemas/TimetableNoticeDraft"},
	}
	for _, item := range timetableRefs {
		schema, _ := openAPIComponentSchema(doc, item.schema)
		assertOpenAPIRefAt(t, schema, item.want, item.path...)
	}

	examResponses := []struct{ path, method, status, schema string }{
		{"/v1/exam", "get", "200", "ExamOverview"},
		{"/v1/exam/papers", "post", "200", "ExamPaperView"},
		{"/v1/exam/papers/{paperId}/approve", "post", "200", "ExamPaperView"},
		{"/v1/exam/papers/{paperId}/seating", "post", "200", "ExamSeatingPlan"},
		{"/v1/exam/papers/{paperId}/attendance", "post", "200", "ExamAttendanceRecord"},
		{"/v1/exam/papers/{paperId}/open", "post", "200", "ExamVaultOpenResult"},
		{"/v1/exam/accommodations", "get", "200", "ExamAccommodation"},
		{"/v1/exam/accommodations", "post", "201", "ExamAccommodation"},
		{"/v1/exam/policy", "put", "200", "ExamGracePolicy"},
		{"/v1/exam/policy/preview", "post", "200", "ExamPolicyPreview"},
		{"/v1/exam/policy/apply", "post", "201", "ExamPolicyApplication"},
		{"/v1/exam/moderation/marks", "post", "200", "ExamModerationCase"},
		{"/v1/exam/moderation/{caseId}/resolve", "post", "200", "ExamModerationCase"},
		{"/v1/exam/rechecks", "post", "201", "ExamRecheck"},
		{"/v1/exam/rechecks/{recheckId}/decide", "post", "200", "ExamRecheck"},
		{"/v1/exam/sessions", "post", "200", "ExamSession"},
		{"/v1/exam/sessions/{sessionId}/release", "post", "200", "ExamSession"},
		{"/v1/exam/sessions/{sessionId}/open", "post", "200", "ExamSessionOpenResult"},
		{"/v1/exam/custody/bundles", "post", "201", "ExamCustodyBundle"},
		{"/v1/exam/custody/bundles/{bundleId}/transition", "post", "200", "ExamCustodyBundle"},
		{"/v1/exam/access-logs", "get", "200", "ExamAccessLogList"},
		{"/v1/exam/evidence", "get", "200", "ExamEvidenceLog"},
	}
	for _, item := range examResponses {
		response := openAPIResponseSchema(t, doc, item.path, item.method, item.status)
		if (item.schema == "ExamAttendanceRecord" && item.method == "post") || (item.schema == "ExamAccommodation" && item.method == "get") {
			items, _ := response["items"].(map[string]any)
			if items["$ref"] != "#/components/schemas/"+item.schema {
				t.Errorf("%s %s %s array schema = %v, want %s", item.method, item.path, item.status, response["items"], item.schema)
			}
			continue
		}
		if got := nestedString(response, "$ref"); got != "#/components/schemas/"+item.schema {
			t.Errorf("%s %s %s schema $ref = %q, want %s", item.method, item.path, item.status, got, item.schema)
		}
	}
	examRequests := []struct{ path, method, schema string }{
		{"/v1/exam/papers", "post", "ExamPaperInput"},
		{"/v1/exam/papers/{paperId}/open", "post", "ExamVaultOpenInput"},
		{"/v1/exam/policy/apply", "post", "ExamPolicyApplyInput"},
		{"/v1/exam/moderation/marks", "post", "ExamModerationMarkInput"},
		{"/v1/exam/rechecks/{recheckId}/decide", "post", "ExamRecheckDecisionInput"},
		{"/v1/exam/sessions/{sessionId}/open", "post", "ExamSessionActionInput"},
		{"/v1/exam/custody/bundles/{bundleId}/transition", "post", "ExamCustodyTransitionInput"},
	}
	for _, item := range examRequests {
		body := openAPIRequestBodySchema(t, doc, item.path, item.method)
		if got := nestedString(body, "$ref"); got != "#/components/schemas/"+item.schema {
			t.Errorf("%s %s request $ref = %q, want %s", item.method, item.path, got, item.schema)
		}
	}
	examRefs := []struct {
		schema string
		path   []string
		want   string
	}{
		{"ExamOverview", []string{"properties", "papers", "items"}, "#/components/schemas/ExamPaperView"},
		{"ExamOverview", []string{"properties", "seating", "items"}, "#/components/schemas/ExamSeatingPlan"},
		{"ExamOverview", []string{"properties", "policy"}, "#/components/schemas/ExamGracePolicy"},
		{"ExamOverview", []string{"properties", "moderationCases", "items"}, "#/components/schemas/ExamModerationCase"},
		{"ExamOverview", []string{"properties", "evidenceValid"}, ""},
		{"ExamSeatingPlan", []string{"properties", "seats", "items"}, "#/components/schemas/ExamSeat"},
		{"ExamSeatingPlan", []string{"properties", "roster", "items"}, "#/components/schemas/ExamDuty"},
		{"ExamSessionOpenResult", []string{"properties", "session"}, "#/components/schemas/ExamSession"},
		{"ExamSessionOpenResult", []string{"properties", "papers", "items"}, "#/components/schemas/ExamPaperView"},
		{"ExamEvidenceLog", []string{"properties", "items", "items"}, "#/components/schemas/ExamEvidence"},
	}
	for _, item := range examRefs {
		schema, _ := openAPIComponentSchema(doc, item.schema)
		if item.want == "" {
			continue
		}
		assertOpenAPIRefAt(t, schema, item.want, item.path...)
	}

	quranResponses := []struct{ path, method, status, schema string }{
		{"/v1/quran", "get", "200", "QuranOverview"},
		{"/v1/quran/logs", "post", "200", "QuranLogEntry"},
		{"/v1/quran/students/{studentId}/progress", "get", "200", "QuranProgress"},
		{"/v1/quran/assignments", "post", "200", "QuranAssignmentResult"},
		{"/v1/quran/revisions", "post", "201", "QuranRevisionItem"},
		{"/v1/quran/revisions/{revisionId}/review", "post", "200", "QuranRevisionItem"},
		{"/v1/quran/parent-policy", "put", "200", "QuranParentPolicy"},
		{"/v1/quran/parent/{studentId}", "get", "200", "QuranParentView"},
	}
	for _, item := range quranResponses {
		response := openAPIResponseSchema(t, doc, item.path, item.method, item.status)
		if got := nestedString(response, "$ref"); got != "#/components/schemas/"+item.schema {
			t.Errorf("%s %s %s schema $ref = %q, want %s", item.method, item.path, item.status, got, item.schema)
		}
	}
	quranRequests := []struct{ path, method, schema string }{
		{"/v1/quran/logs", "post", "QuranLogInput"},
		{"/v1/quran/assignments", "post", "QuranAssignInput"},
		{"/v1/quran/revisions", "post", "QuranRevisionInput"},
		{"/v1/quran/revisions/{revisionId}/review", "post", "QuranReviewInput"},
		{"/v1/quran/parent-policy", "put", "QuranParentPolicyInput"},
	}
	for _, item := range quranRequests {
		body := openAPIRequestBodySchema(t, doc, item.path, item.method)
		if got := nestedString(body, "$ref"); got != "#/components/schemas/"+item.schema {
			t.Errorf("%s %s request $ref = %q, want %s", item.method, item.path, got, item.schema)
		}
	}
	quranRefs := []struct {
		schema string
		path   []string
		want   string
	}{
		{"QuranOverview", []string{"properties", "logs", "items"}, "#/components/schemas/QuranLogEntry"},
		{"QuranOverview", []string{"properties", "assignments", "items"}, "#/components/schemas/QuranAssignment"},
		{"QuranOverview", []string{"properties", "workloads", "items"}, "#/components/schemas/QuranQariLoad"},
		{"QuranOverview", []string{"properties", "revisions", "items"}, "#/components/schemas/QuranRevisionItem"},
		{"QuranOverview", []string{"properties", "parentPolicy"}, "#/components/schemas/QuranParentPolicy"},
		{"QuranAssignmentResult", []string{"properties", "assignment"}, "#/components/schemas/QuranAssignment"},
		{"QuranAssignmentResult", []string{"properties", "workloads", "items"}, "#/components/schemas/QuranQariLoad"},
		{"QuranProgress", []string{"properties", "portions", "items"}, "#/components/schemas/QuranPortionProgress"},
		{"QuranParentView", []string{"properties", "logs", "items"}, "#/components/schemas/QuranLogEntry"},
		{"QuranParentView", []string{"properties", "revisions", "items"}, "#/components/schemas/QuranRevisionItem"},
	}
	for _, item := range quranRefs {
		schema, _ := openAPIComponentSchema(doc, item.schema)
		assertOpenAPIRefAt(t, schema, item.want, item.path...)
	}

	staffResponses := []struct{ path, method, status, schema string }{
		{"/v1/staff", "get", "200", "StaffOverview"},
		{"/v1/staff/profiles", "post", "200", "StaffProfile"},
		{"/v1/staff/profiles/{staffId}/documents", "post", "201", "StaffDocument"},
		{"/v1/staff/profiles/{staffId}/documents", "get", "200", "StaffDocument"},
		{"/v1/staff/attendance", "post", "201", "StaffAttendanceRecord"},
		{"/v1/staff/leaves", "post", "201", "StaffLeaveRequest"},
		{"/v1/staff/leaves/{leaveId}/decide", "post", "200", "StaffLeaveRequest"},
		{"/v1/staff/requests", "post", "201", "StaffSelfServiceRequest"},
		{"/v1/staff/requests/{requestId}/decide", "post", "200", "StaffSelfServiceRequest"},
		{"/v1/staff/alerts/contracts", "post", "200", "StaffContractAlert"},
	}
	for _, item := range staffResponses {
		response := openAPIResponseSchema(t, doc, item.path, item.method, item.status)
		if (item.path == "/v1/staff/profiles/{staffId}/documents" && item.method == "get") || item.path == "/v1/staff/alerts/contracts" {
			items, _ := response["items"].(map[string]any)
			if items["$ref"] != "#/components/schemas/"+item.schema {
				t.Errorf("%s %s %s array schema = %v, want %s", item.method, item.path, item.status, response["items"], item.schema)
			}
			continue
		}
		if got := nestedString(response, "$ref"); got != "#/components/schemas/"+item.schema {
			t.Errorf("%s %s %s schema $ref = %q, want %s", item.method, item.path, item.status, got, item.schema)
		}
	}
	staffRequests := []struct{ path, method, schema string }{
		{"/v1/staff/profiles", "post", "StaffProfileInput"},
		{"/v1/staff/profiles/{staffId}/documents", "post", "StaffDocumentInput"},
		{"/v1/staff/attendance", "post", "StaffAttendanceInput"},
		{"/v1/staff/leaves", "post", "StaffLeaveInput"},
		{"/v1/staff/leaves/{leaveId}/decide", "post", "StaffDecisionInput"},
		{"/v1/staff/requests", "post", "StaffSelfServiceInput"},
		{"/v1/staff/requests/{requestId}/decide", "post", "StaffDecisionInput"},
		{"/v1/staff/alerts/contracts", "post", "StaffAlertRunInput"},
	}
	for _, item := range staffRequests {
		body := openAPIRequestBodySchema(t, doc, item.path, item.method)
		if got := nestedString(body, "$ref"); got != "#/components/schemas/"+item.schema {
			t.Errorf("%s %s request $ref = %q, want %s", item.method, item.path, got, item.schema)
		}
	}
	staffRefs := []struct {
		schema string
		path   []string
		want   string
	}{
		{"StaffOverview", []string{"properties", "profiles", "items"}, "#/components/schemas/StaffProfile"},
		{"StaffOverview", []string{"properties", "documents", "items"}, "#/components/schemas/StaffDocument"},
		{"StaffOverview", []string{"properties", "attendance", "items"}, "#/components/schemas/StaffAttendanceRecord"},
		{"StaffOverview", []string{"properties", "leaves", "items"}, "#/components/schemas/StaffLeaveRequest"},
		{"StaffOverview", []string{"properties", "balances", "items"}, "#/components/schemas/StaffLeaveBalance"},
		{"StaffOverview", []string{"properties", "requests", "items"}, "#/components/schemas/StaffSelfServiceRequest"},
		{"StaffOverview", []string{"properties", "substitutions", "items"}, "#/components/schemas/StaffSubstitution"},
		{"StaffOverview", []string{"properties", "contractAlerts", "items"}, "#/components/schemas/StaffContractAlert"},
	}
	for _, item := range staffRefs {
		schema, _ := openAPIComponentSchema(doc, item.schema)
		assertOpenAPIRefAt(t, schema, item.want, item.path...)
	}
	workloadResponses := []struct{ path, method, status, schema string }{
		{"/v1/workload", "get", "200", "WorkloadOverview"},
		{"/v1/workload/slots", "post", "201", "WorkloadSlot"},
		{"/v1/workload/substitutions", "post", "201", "WorkloadSubstitution"},
		{"/v1/workload/substitutions/{substitutionId}/decide", "post", "200", "WorkloadSubstitution"},
		{"/v1/workload/duties", "post", "201", "WorkloadDuty"},
		{"/v1/workload/swaps", "post", "201", "WorkloadSwap"},
		{"/v1/workload/swaps/{swapId}/decide", "post", "200", "WorkloadSwap"},
	}
	for _, item := range workloadResponses {
		response := openAPIResponseSchema(t, doc, item.path, item.method, item.status)
		if got := nestedString(response, "$ref"); got != "#/components/schemas/"+item.schema {
			t.Errorf("%s %s %s schema $ref = %q, want %s", item.method, item.path, item.status, got, item.schema)
		}
	}
	workloadRequests := []struct{ path, method, schema string }{
		{"/v1/workload/slots", "post", "WorkloadSlotInput"},
		{"/v1/workload/substitutions", "post", "WorkloadSubstitutionInput"},
		{"/v1/workload/substitutions/{substitutionId}/decide", "post", "WorkloadDecisionInput"},
		{"/v1/workload/duties", "post", "WorkloadDutyInput"},
		{"/v1/workload/swaps", "post", "WorkloadSwapInput"},
		{"/v1/workload/swaps/{swapId}/decide", "post", "WorkloadDecisionInput"},
	}
	for _, item := range workloadRequests {
		body := openAPIRequestBodySchema(t, doc, item.path, item.method)
		if got := nestedString(body, "$ref"); got != "#/components/schemas/"+item.schema {
			t.Errorf("%s %s request $ref = %q, want %s", item.method, item.path, got, item.schema)
		}
	}
	workloadRefs := []struct {
		schema string
		path   []string
		want   string
	}{
		{"WorkloadOverview", []string{"properties", "slots", "items"}, "#/components/schemas/WorkloadSlot"},
		{"WorkloadOverview", []string{"properties", "loads", "items"}, "#/components/schemas/WorkloadLoad"},
		{"WorkloadOverview", []string{"properties", "substitutions", "items"}, "#/components/schemas/WorkloadSubstitution"},
		{"WorkloadOverview", []string{"properties", "duties", "items"}, "#/components/schemas/WorkloadDuty"},
		{"WorkloadOverview", []string{"properties", "swaps", "items"}, "#/components/schemas/WorkloadSwap"},
		{"WorkloadOverview", []string{"properties", "alerts", "items"}, "#/components/schemas/WorkloadAlert"},
		{"WorkloadOverview", []string{"properties", "fairness"}, "#/components/schemas/WorkloadFairness"},
		{"WorkloadFairness", []string{"properties", "dutyCounts", "items"}, "#/components/schemas/WorkloadStaffCount"},
	}
	for _, item := range workloadRefs {
		schema, _ := openAPIComponentSchema(doc, item.schema)
		assertOpenAPIRefAt(t, schema, item.want, item.path...)
	}
	payrollResponses := []struct{ path, method, status, schema string }{
		{"/v1/payroll", "get", "200", "PayrollOverview"},
		{"/v1/payroll/advisory", "get", "200", "PayrollAdvisory"},
		{"/v1/payroll/salaries", "post", "201", "PayrollSalaryProfile"},
		{"/v1/payroll/rules", "post", "201", "PayrollStatutoryRules"},
		{"/v1/payroll/runs", "post", "200", "PayrollRun"},
		{"/v1/payroll/runs", "post", "201", "PayrollRun"},
		{"/v1/payroll/runs/{runId}/approve", "post", "200", "PayrollRun"},
		{"/v1/payroll/runs/{runId}/release", "post", "200", "PayrollRun"},
		{"/v1/payroll/runs/{runId}/payslips/{staffId}/status", "post", "200", "PayrollPayslip"},
		{"/v1/payroll/runs/{runId}/payslips/{staffId}/confirm", "post", "200", "PayrollPayslip"},
		{"/v1/payroll/runs/{runId}/payslips/{staffId}/open", "post", "200", "PayrollPayslipDocument"},
	}
	for _, item := range payrollResponses {
		response := openAPIResponseSchema(t, doc, item.path, item.method, item.status)
		if got := nestedString(response, "$ref"); got != "#/components/schemas/"+item.schema {
			t.Errorf("%s %s %s schema $ref = %q, want %s", item.method, item.path, item.status, got, item.schema)
		}
	}
	payrollRequests := []struct{ path, method, schema string }{
		{"/v1/payroll/salaries", "post", "PayrollSalaryInput"},
		{"/v1/payroll/rules", "post", "PayrollRulesInput"},
		{"/v1/payroll/runs", "post", "PayrollRunInput"},
		{"/v1/payroll/runs/{runId}/approve", "post", "PayrollApprovalInput"},
		{"/v1/payroll/runs/{runId}/release", "post", "PayrollReleaseInput"},
		{"/v1/payroll/runs/{runId}/payslips/{staffId}/status", "post", "PayrollPayslipStatusInput"},
		{"/v1/payroll/runs/{runId}/payslips/{staffId}/confirm", "post", "PayrollPayslipConfirmInput"},
		{"/v1/payroll/runs/{runId}/payslips/{staffId}/open", "post", "PayrollPayslipOpenInput"},
	}
	for _, item := range payrollRequests {
		body := openAPIRequestBodySchema(t, doc, item.path, item.method)
		if got := nestedString(body, "$ref"); got != "#/components/schemas/"+item.schema {
			t.Errorf("%s %s request $ref = %q, want %s", item.method, item.path, got, item.schema)
		}
	}
	payrollRefs := []struct {
		schema string
		path   []string
		want   string
	}{
		{"PayrollOverview", []string{"properties", "profiles", "items"}, "#/components/schemas/PayrollSalaryProfile"},
		{"PayrollOverview", []string{"properties", "rules", "items"}, "#/components/schemas/PayrollStatutoryRules"},
		{"PayrollOverview", []string{"properties", "runs", "items"}, "#/components/schemas/PayrollRun"},
		{"PayrollOverview", []string{"properties", "accesses", "items"}, "#/components/schemas/PayrollPayslipAccess"},
		{"PayrollOverview", []string{"properties", "events", "items"}, "#/components/schemas/PayrollPayslipEvent"},
		{"PayrollRun", []string{"properties", "lines", "items"}, "#/components/schemas/PayrollPayslip"},
		{"PayrollPayslip", []string{"properties", "allowances", "items"}, "#/components/schemas/PayrollPayComponent"},
		{"PayrollPayslip", []string{"properties", "taxLines", "items"}, "#/components/schemas/PayrollTaxLine"},
		{"PayrollPayslipDocument", []string{"properties", "payslip"}, "#/components/schemas/PayrollPayslip"},
		{"PayrollPayslipDocument", []string{"properties", "lines", "items"}, "#/components/schemas/PayrollPayslipLine"},
		{"PayrollStatutoryRules", []string{"properties", "taxSlabs", "items"}, "#/components/schemas/PayrollTaxSlab"},
		{"PayrollSalaryProfile", []string{"properties", "allowances", "items"}, "#/components/schemas/PayrollPayComponent"},
		{"PayrollAdvisory", []string{"properties", "taxLines", "items"}, "#/components/schemas/PayrollTaxLine"},
		{"PayrollRunInput", []string{"properties", "whatIf"}, "#/components/schemas/PayrollWhatIfInput"},
		{"PayrollWhatIfInput", []string{"properties", "increments", "items"}, "#/components/schemas/PayrollIncrementInput"},
		{"PayrollWhatIfInput", []string{"properties", "hires", "items"}, "#/components/schemas/PayrollHireInput"},
		{"PayrollWhatIfInput", []string{"properties", "taxSlabs", "items"}, "#/components/schemas/PayrollTaxSlab"},
	}
	for _, item := range payrollRefs {
		schema, _ := openAPIComponentSchema(doc, item.schema)
		assertOpenAPIRefAt(t, schema, item.want, item.path...)
	}
}

func resolveOpenAPIRef(doc map[string]any, ref string) (any, bool) {
	if !strings.HasPrefix(ref, "#/") {
		return nil, false
	}
	var current any = doc
	for _, rawPart := range strings.Split(ref[2:], "/") {
		part := strings.ReplaceAll(strings.ReplaceAll(rawPart, "~1", "/"), "~0", "~")
		switch node := current.(type) {
		case map[string]any:
			next, ok := node[part]
			if !ok {
				return nil, false
			}
			current = next
		case []any:
			index, err := strconv.Atoi(part)
			if err != nil || index < 0 || index >= len(node) {
				return nil, false
			}
			current = node[index]
		default:
			return nil, false
		}
	}
	return current, true
}

func openAPIComponentSchema(doc map[string]any, name string) (map[string]any, bool) {
	components, ok := doc["components"].(map[string]any)
	if !ok {
		return nil, false
	}
	schemas, ok := components["schemas"].(map[string]any)
	if !ok {
		return nil, false
	}
	schema, ok := schemas[name].(map[string]any)
	return schema, ok
}

func openAPIResponseSchema(t *testing.T, doc map[string]any, path, method, status string) map[string]any {
	t.Helper()
	node := openAPIPath(t, doc, path, method)
	responses, ok := node["responses"].(map[string]any)
	if !ok {
		t.Fatalf("%s %s has no responses", method, path)
	}
	response, ok := responses[status].(map[string]any)
	if !ok {
		t.Fatalf("%s %s has no %s response", method, path, status)
	}
	content, _ := response["content"].(map[string]any)
	media, _ := content["application/json"].(map[string]any)
	schema, ok := media["schema"].(map[string]any)
	if !ok {
		t.Fatalf("%s %s %s response has no JSON schema", method, path, status)
	}
	return schema
}

func openAPIRequestBodySchema(t *testing.T, doc map[string]any, path, method string) map[string]any {
	t.Helper()
	node := openAPIPath(t, doc, path, method)
	body, ok := node["requestBody"].(map[string]any)
	if !ok {
		t.Fatalf("%s %s has no request body", method, path)
	}
	content, _ := body["content"].(map[string]any)
	media, _ := content["application/json"].(map[string]any)
	schema, ok := media["schema"].(map[string]any)
	if !ok {
		t.Fatalf("%s %s request body has no JSON schema", method, path)
	}
	return schema
}

func openAPIPath(t *testing.T, doc map[string]any, path, method string) map[string]any {
	t.Helper()
	paths, ok := doc["paths"].(map[string]any)
	if !ok {
		t.Fatal("openapi.yaml has no paths")
	}
	item, ok := paths[path].(map[string]any)
	if !ok {
		t.Fatalf("openapi.yaml has no path %s", path)
	}
	node, ok := item[method].(map[string]any)
	if !ok {
		t.Fatalf("openapi.yaml has no %s %s", method, path)
	}
	return node
}

func assertOpenAPIRefAt(t *testing.T, node map[string]any, want string, path ...string) {
	t.Helper()
	var current any = node
	for _, part := range path {
		next, ok := current.(map[string]any)[part]
		if !ok {
			t.Errorf("missing schema path %s while looking for %s", strings.Join(path, "."), want)
			return
		}
		current = next
	}
	got, _ := current.(map[string]any)["$ref"].(string)
	if got != want {
		t.Errorf("schema ref at %s = %q, want %q", strings.Join(path, "."), got, want)
	}
}

func nestedString(node map[string]any, key string) string {
	value, _ := node[key].(string)
	return value
}

func goJSONContract(t reflect.Type) (map[string]bool, map[string]bool) {
	fields := make(map[string]bool, t.NumField())
	required := make(map[string]bool, t.NumField())
	for i := 0; i < t.NumField(); i++ {
		field := t.Field(i)
		tag := field.Tag.Get("json")
		if tag == "" || tag == "-" {
			continue
		}
		parts := strings.Split(tag, ",")
		name := parts[0]
		if name == "" || name == "-" {
			continue
		}
		fields[name] = true
		omit := false
		for _, part := range parts[1:] {
			if part == "omitempty" {
				omit = true
			}
		}
		if !omit {
			required[name] = true
		}
	}
	return fields, required
}

func stringSet(t *testing.T, raw any, label string) map[string]bool {
	t.Helper()
	out := map[string]bool{}
	if raw == nil {
		return out
	}
	switch value := raw.(type) {
	case map[string]any:
		for key := range value {
			out[key] = true
		}
	case []any:
		for _, item := range value {
			text, ok := item.(string)
			if !ok {
				t.Errorf("%s: non-string entry %v", label, item)
				continue
			}
			out[text] = true
		}
	default:
		t.Errorf("%s: unexpected type %T", label, raw)
	}
	return out
}

func compareStringSets(t *testing.T, label string, got, want map[string]bool) {
	t.Helper()
	var missing, extra []string
	for key := range want {
		if !got[key] {
			missing = append(missing, key)
		}
	}
	for key := range got {
		if !want[key] {
			extra = append(extra, key)
		}
	}
	sort.Strings(missing)
	sort.Strings(extra)
	if len(missing) > 0 || len(extra) > 0 {
		t.Errorf("%s mismatch: missing=%v extra=%v", label, missing, extra)
	}
}
