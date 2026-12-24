package library

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Store persists the branch library document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies library, fine and visitor rules over a Store.
type Service struct {
	Store Store
	Now   func() time.Time
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) requireStore() error {
	if s == nil || s.Store == nil {
		return ErrStore
	}
	return nil
}

func (s *Service) update(ctx context.Context, tenant, branch, actor string, apply func(*State, time.Time) (bool, error)) (State, error) {
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.Load(ctx, tenant, branch)
		if err != nil {
			return State{}, err
		}
		ensureState(&state)
		now := s.now()
		changed, err := apply(&state, now)
		if err != nil {
			return State{}, err
		}
		if !changed {
			return state, nil
		}
		saved, err := s.Store.Save(ctx, tenant, branch, actor, state.Version, state)
		if errors.Is(err, ErrConflict) {
			continue
		}
		if err != nil {
			return State{}, err
		}
		return saved, nil
	}
	return State{}, ErrConflict
}

func actorOf(value string) (string, error) {
	actor := strings.TrimSpace(value)
	if actor == "" || len(actor) > 200 {
		return "", fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	return actor, nil
}

func requireOp(value string) (string, error) {
	op := strings.TrimSpace(value)
	if op == "" || len(op) > 200 {
		return "", fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	return op, nil
}

func scopeOf(tenantID, branchID string) (string, string, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return "", "", err
	}
	return tenant, branch, nil
}

func remember(state *State, op, kind, hash, resultID string) {
	state.Operations[op] = OperationRecord{Kind: kind, Hash: hash, ResultID: resultID}
}

func replay(state *State, op, kind, hash string) (OperationRecord, bool, error) {
	record, ok := state.Operations[op]
	if !ok {
		return OperationRecord{}, false, nil
	}
	if record.Kind != kind || record.Hash != hash {
		return OperationRecord{}, false, ErrOpConflict
	}
	return record, true, nil
}

func addAudit(state *State, actor, action, detail string, at time.Time) {
	state.Audit = append(state.Audit, AuditEvent{ID: newID(), Actor: actor, Action: action, Detail: detail, At: at.UTC()})
}

func findBook(state State, bookID, qrCode string) (int, error) {
	id := strings.TrimSpace(bookID)
	code := strings.TrimSpace(qrCode)
	if id == "" && code == "" {
		return -1, fmt.Errorf("%w: bookId or qrCode is required", ErrInvalid)
	}
	if id != "" {
		for i := range state.Books {
			if state.Books[i].ID == id {
				return i, nil
			}
		}
		return -1, rule("unknown_book", "The library book does not exist.")
	}
	for i := range state.Books {
		if strings.EqualFold(strings.TrimSpace(state.Books[i].QRCode), code) {
			return i, nil
		}
	}
	return -1, rule("unknown_book", "No library book has that QR code.")
}

func openLoansFor(state State, bookID string) int {
	count := 0
	for _, loan := range state.Loans {
		if loan.BookID == bookID && loan.ReturnedAt == "" {
			count++
		}
	}
	return count
}

func decorateBooks(state State) []Book {
	books := make([]Book, len(state.Books))
	copy(books, state.Books)
	for i := range books {
		available := books[i].TotalCopies - openLoansFor(state, books[i].ID)
		if available < 0 {
			available = 0
		}
		books[i].AvailableQty = available
	}
	return books
}

func findLoan(state State, loanID string) (int, bool) {
	for i := range state.Loans {
		if state.Loans[i].ID == loanID {
			return i, true
		}
	}
	return -1, false
}

func findVisit(state State, visitID string) (int, bool) {
	for i := range state.Visits {
		if state.Visits[i].ID == visitID {
			return i, true
		}
	}
	return -1, false
}

func overdueDays(loan Loan, policy Policy, now time.Time) int {
	due, err := time.Parse(time.RFC3339, loan.DueAt)
	if err != nil {
		return 0
	}
	due = due.AddDate(0, 0, policy.GraceDays)
	if !now.After(due) {
		return 0
	}
	days := int(now.Sub(due).Hours() / 24)
	if days < 1 {
		days = 1
	}
	return days
}

func fineFor(days int, policy Policy) int64 {
	if days <= 0 || policy.FinePerDayPaisa <= 0 {
		return 0
	}
	if int64(days) > maxMoneyPaisa/policy.FinePerDayPaisa {
		return maxMoneyPaisa
	}
	amount := int64(days) * policy.FinePerDayPaisa
	if policy.MaxFinePaisa > 0 && amount > policy.MaxFinePaisa {
		amount = policy.MaxFinePaisa
	}
	return amount
}

func hasFine(state State, loanID string) bool {
	for _, fine := range state.Fines {
		if fine.LoanID == loanID {
			return true
		}
	}
	return false
}

// ensureOverdue appends one reminder and, when the policy sets a fine, one
// fine for an overdue loan. Repeated calls add nothing.
func ensureOverdue(state *State, loanIndex int, now time.Time) (bool, bool) {
	loan := &state.Loans[loanIndex]
	days := overdueDays(*loan, state.Policy, now)
	if days <= 0 || loan.ReturnedAt != "" {
		return false, false
	}
	reminded := false
	if loan.OverdueRemindedAt == "" {
		loan.OverdueRemindedAt = now.Format(time.RFC3339)
		state.Reminders = append(state.Reminders, Reminder{
			ID: newID(), LoanID: loan.ID, StudentID: loan.StudentID, GuardianID: loan.GuardianID,
			Message:   "A library book is overdue. Please return it to the school library.",
			CreatedAt: now.Format(time.RFC3339),
		})
		reminded = true
	}
	fined := false
	if !hasFine(*state, loan.ID) {
		if amount := fineFor(days, state.Policy); amount > 0 {
			state.Fines = append(state.Fines, Fine{
				ID: newID(), LoanID: loan.ID, BookID: loan.BookID, StudentID: loan.StudentID,
				AmountPaisa: amount, Reason: "overdue", CreatedAt: now.Format(time.RFC3339),
			})
			fined = true
		}
	}
	return reminded, fined
}

// Overview returns the branch library state with derived availability.
func (s *Service) Overview(ctx context.Context, tenantID, branchID string) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Overview{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Overview{}, err
	}
	ensureState(&state)
	return Overview{
		Books: decorateBooks(state), Loans: state.Loans, Fines: state.Fines, Reminders: state.Reminders,
		Policy: state.Policy, Visits: state.Visits, HostNotices: state.HostNotices, Blocklist: state.Blocklist,
		AuditCount: len(state.Audit),
	}, nil
}

// SetPolicy sets loan and fine rules for the branch.
func (s *Service) SetPolicy(ctx context.Context, tenant, branch, actor string, in PolicyInput) (Policy, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Policy{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Policy{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Policy{}, err
	}
	if in.LoanDays < 1 || in.LoanDays > 365 || in.GraceDays < 0 || in.GraceDays > 60 {
		return Policy{}, fmt.Errorf("%w: loanDays must be 1-365 and graceDays 0-60", ErrInvalid)
	}
	if !validMoney(in.FinePerDayPaisa) || !validMoney(in.MaxFinePaisa) {
		return Policy{}, fmt.Errorf("%w: fine values are out of range", ErrInvalid)
	}
	var result Policy
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "policy_set", hashOf(in)); err != nil || ok {
			if ok {
				result = state.Policy
			}
			return false, err
		}
		state.Policy = Policy{
			LoanDays: in.LoanDays, GraceDays: in.GraceDays, FinePerDayPaisa: in.FinePerDayPaisa,
			MaxFinePaisa: in.MaxFinePaisa, UpdatedAt: now.Format(time.RFC3339),
		}
		remember(state, op, "policy_set", hashOf(in), "policy")
		addAudit(state, actor, "policy.set", fmt.Sprintf("loanDays=%d finePerDay=%d", in.LoanDays, in.FinePerDayPaisa), now)
		result = state.Policy
		return true, nil
	})
	return result, err
}

// AddBook adds a catalogue title with a unique QR code and copy count.
func (s *Service) AddBook(ctx context.Context, tenant, branch, actor string, in BookInput) (Book, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Book{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Book{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Book{}, err
	}
	title := strings.TrimSpace(in.Title)
	qr := strings.TrimSpace(in.QRCode)
	if title == "" || len(title) > 200 {
		return Book{}, fmt.Errorf("%w: title is required", ErrInvalid)
	}
	if qr == "" || len(qr) > 80 {
		return Book{}, fmt.Errorf("%w: qrCode is required", ErrInvalid)
	}
	if len(strings.TrimSpace(in.Author)) > 160 {
		return Book{}, fmt.Errorf("%w: author is too long", ErrInvalid)
	}
	if !validCopies(in.TotalCopies) {
		return Book{}, fmt.Errorf("%w: totalCopies must be positive", ErrInvalid)
	}
	var result Book
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "book_add", hashOf(in)); err != nil || ok {
			if ok {
				for _, book := range state.Books {
					if book.ID == rec.ResultID {
						result = book
						result.AvailableQty = book.TotalCopies - openLoansFor(*state, book.ID)
					}
				}
			}
			return false, err
		}
		for _, book := range state.Books {
			if strings.EqualFold(strings.TrimSpace(book.QRCode), qr) {
				return false, rule("duplicate_qr_code", "Another book already uses this QR code.")
			}
		}
		book := Book{ID: newID(), Title: title, Author: strings.TrimSpace(in.Author), QRCode: qr, TotalCopies: in.TotalCopies}
		state.Books = append(state.Books, book)
		book.AvailableQty = book.TotalCopies
		remember(state, op, "book_add", hashOf(in), book.ID)
		addAudit(state, actor, "book.add", book.ID, now)
		result = book
		return true, nil
	})
	return result, err
}

// IssueBook opens a loan by book id or QR code. Availability counts open loans.
func (s *Service) IssueBook(ctx context.Context, tenant, branch, actor string, in IssueInput) (Loan, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Loan{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Loan{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Loan{}, err
	}
	student := strings.TrimSpace(in.StudentID)
	guardian := strings.TrimSpace(in.GuardianID)
	if student == "" || guardian == "" {
		return Loan{}, fmt.Errorf("%w: studentId and guardianId are required", ErrInvalid)
	}
	var result Loan
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "book_issue", hashOf(in)); err != nil || ok {
			if ok {
				if index, found := findLoan(*state, rec.ResultID); found {
					result = state.Loans[index]
				}
			}
			return false, err
		}
		index, err := findBook(*state, in.BookID, in.QRCode)
		if err != nil {
			return false, err
		}
		book := state.Books[index]
		if book.TotalCopies-openLoansFor(*state, book.ID) <= 0 {
			return false, rule("book_unavailable", "No copy of this book is available.")
		}
		due := now.AddDate(0, 0, state.Policy.LoanDays).Format(time.RFC3339)
		loan := Loan{
			ID: newID(), BookID: book.ID, StudentID: student, GuardianID: guardian,
			IssuedAt: now.Format(time.RFC3339), DueAt: due,
		}
		state.Loans = append(state.Loans, loan)
		remember(state, op, "book_issue", hashOf(in), loan.ID)
		addAudit(state, actor, "book.issue", loan.ID, now)
		result = loan
		return true, nil
	})
	return result, err
}

// ReturnLoan closes an open loan and posts any overdue fine once if the
// policy sets one.
func (s *Service) ReturnLoan(ctx context.Context, tenant, branch, actor, loanID string, in ActionInput) (Loan, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Loan{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Loan{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Loan{}, err
	}
	loanID = strings.TrimSpace(loanID)
	hash := hashOf(struct {
		ID   string
		Body ActionInput
	}{loanID, ActionInput{BranchID: branch, OperationID: op}})
	var result Loan
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "loan_return", hash); err != nil || ok {
			if ok {
				if index, found := findLoan(*state, rec.ResultID); found {
					result = state.Loans[index]
				}
			}
			return false, err
		}
		index, found := findLoan(*state, loanID)
		if !found {
			return false, ErrNotFound
		}
		if state.Loans[index].ReturnedAt != "" {
			return false, rule("loan_already_returned", "This loan is already returned.")
		}
		ensureOverdue(state, index, now)
		state.Loans[index].ReturnedAt = now.Format(time.RFC3339)
		remember(state, op, "loan_return", hash, loanID)
		addAudit(state, actor, "loan.return", loanID, now)
		result = state.Loans[index]
		return true, nil
	})
	return result, err
}

// RunOverdue sends one reminder per overdue loan and posts a fine only when
// the policy sets one.
func (s *Service) RunOverdue(ctx context.Context, tenant, branch, actor string, in ActionInput) (OverdueResult, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return OverdueResult{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return OverdueResult{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return OverdueResult{}, err
	}
	hash := hashOf(struct {
		Kind string
		Body ActionInput
	}{"overdue_run", ActionInput{BranchID: branch, OperationID: op}})
	var result OverdueResult
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "overdue_run", hash); err != nil || ok {
			return false, err
		}
		reminders, fines := 0, 0
		for i := range state.Loans {
			r, f := ensureOverdue(state, i, now)
			if r {
				reminders++
			}
			if f {
				fines++
			}
		}
		result = OverdueResult{Reminders: reminders, Fines: fines}
		if reminders == 0 && fines == 0 {
			return false, nil
		}
		remember(state, op, "overdue_run", hash, fmt.Sprintf("%d-%d", reminders, fines))
		addAudit(state, actor, "overdue.run", resultIDText(reminders, fines), now)
		result = OverdueResult{Reminders: reminders, Fines: fines}
		return true, nil
	})
	return result, err
}

func resultIDText(reminders, fines int) string {
	return fmt.Sprintf("reminders=%d fines=%d", reminders, fines)
}

// PreRegisterVisitor records a visitor pass with a one-time QR pass code.
func (s *Service) PreRegisterVisitor(ctx context.Context, tenant, branch, actor string, in VisitorInput) (Visit, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Visit{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Visit{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Visit{}, err
	}
	name := strings.TrimSpace(in.VisitorName)
	host := strings.TrimSpace(in.HostName)
	purpose := strings.TrimSpace(in.Purpose)
	contact := strings.TrimSpace(in.VisitorContact)
	student := strings.TrimSpace(in.StudentID)
	guardian := strings.TrimSpace(in.GuardianID)
	if name == "" || len(name) > 120 || host == "" || len(host) > 120 || purpose == "" || len(purpose) > 160 {
		return Visit{}, fmt.Errorf("%w: visitorName, hostName and purpose are required", ErrInvalid)
	}
	if len(contact) > 80 {
		return Visit{}, fmt.Errorf("%w: visitorContact is too long", ErrInvalid)
	}
	if student != "" {
		if guardian == "" {
			return Visit{}, fmt.Errorf("%w: guardianId is required for a student visit", ErrInvalid)
		}
		if !in.GuardianAuthorized {
			return Visit{}, rule("guardian_authorization_required", "The guardian must authorize this student visit before pre-registration.")
		}
	}
	var result Visit
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "visitor_preregister", hashOf(in)); err != nil || ok {
			if ok {
				if index, found := findVisit(*state, rec.ResultID); found {
					result = state.Visits[index]
				}
			}
			return false, err
		}
		pass := newPassCode()
		for {
			unique := true
			for _, visit := range state.Visits {
				if visit.PassCode == pass {
					unique = false
					break
				}
			}
			if unique {
				break
			}
			pass = newPassCode()
		}
		visit := Visit{
			ID: newID(), PassCode: pass, VisitorName: name, VisitorContact: contact, HostName: host,
			Purpose: purpose, StudentID: student, GuardianID: guardian,
			GuardianAuthorized: in.GuardianAuthorized, Status: VisitPreRegistered, CreatedAt: now.Format(time.RFC3339),
		}
		state.Visits = append(state.Visits, visit)
		remember(state, op, "visitor_preregister", hashOf(in), visit.ID)
		addAudit(state, actor, "visitor.preregister", visit.ID, now)
		result = visit
		return true, nil
	})
	return result, err
}

func visitorBlocked(state State, visit Visit) bool {
	name := normalizeText(visit.VisitorName)
	contact := normalizeText(visit.VisitorContact)
	for _, entry := range state.Blocklist {
		if normalizeText(entry.Name) == name && name != "" {
			return true
		}
		if contact != "" && normalizeText(entry.Contact) == contact && contact != "" {
			return true
		}
	}
	return false
}

// CheckInVisitor verifies the QR pass, ID check, guardian authorization and
// blocklist, then notifies the host.
func (s *Service) CheckInVisitor(ctx context.Context, tenant, branch, actor, visitID string, in CheckInInput) (Visit, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Visit{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Visit{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Visit{}, err
	}
	visitID = strings.TrimSpace(visitID)
	pass := strings.ToUpper(strings.TrimSpace(in.PassCode))
	hash := hashOf(struct {
		ID   string
		Body CheckInInput
	}{visitID, CheckInInput{BranchID: branch, OperationID: op, PassCode: pass, IDChecked: in.IDChecked}})
	var result Visit
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "visitor_checkin", hash); err != nil || ok {
			if ok {
				if index, found := findVisit(*state, rec.ResultID); found {
					result = state.Visits[index]
				}
			}
			return false, err
		}
		index, found := findVisit(*state, visitID)
		if !found {
			return false, ErrNotFound
		}
		visit := &state.Visits[index]
		if visit.Status != VisitPreRegistered {
			return false, rule("visit_already_checked_in", "This visitor pass is already used or closed.")
		}
		if !strings.EqualFold(visit.PassCode, pass) || pass == "" {
			return false, rule("invalid_pass_code", "The visitor QR pass does not match.")
		}
		if !in.IDChecked {
			return false, rule("id_check_required", "Check the visitor ID before check-in.")
		}
		if visit.StudentID != "" && !visit.GuardianAuthorized {
			return false, rule("guardian_authorization_required", "The guardian must authorize this student visit.")
		}
		if visitorBlocked(*state, *visit) {
			return false, rule("visitor_blocked", "This visitor is on the blocklist.")
		}
		visit.IDChecked = true
		visit.Status = VisitCheckedIn
		visit.CheckedInAt = now.Format(time.RFC3339)
		state.HostNotices = append(state.HostNotices, HostNotice{
			ID: newID(), VisitID: visit.ID, HostName: visit.HostName,
			Message: "A pre-registered visitor has checked in at reception.", CreatedAt: visit.CheckedInAt,
		})
		remember(state, op, "visitor_checkin", hash, visitID)
		addAudit(state, actor, "visitor.checkin", visit.ID, now)
		result = *visit
		return true, nil
	})
	return result, err
}

// CheckOutVisitor closes an open visit and notifies the host.
func (s *Service) CheckOutVisitor(ctx context.Context, tenant, branch, actor, visitID string, in ActionInput) (Visit, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Visit{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Visit{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Visit{}, err
	}
	visitID = strings.TrimSpace(visitID)
	hash := hashOf(struct {
		ID   string
		Body ActionInput
	}{visitID, ActionInput{BranchID: branch, OperationID: op}})
	var result Visit
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "visitor_checkout", hash); err != nil || ok {
			if ok {
				if index, found := findVisit(*state, rec.ResultID); found {
					result = state.Visits[index]
				}
			}
			return false, err
		}
		index, found := findVisit(*state, visitID)
		if !found {
			return false, ErrNotFound
		}
		visit := &state.Visits[index]
		if visit.Status != VisitCheckedIn {
			return false, rule("visit_not_checked_in", "Only a checked-in visitor can check out.")
		}
		visit.Status = VisitCheckedOut
		visit.CheckedOutAt = now.Format(time.RFC3339)
		state.HostNotices = append(state.HostNotices, HostNotice{
			ID: newID(), VisitID: visit.ID, HostName: visit.HostName,
			Message: "A checked-in visitor has checked out from reception.", CreatedAt: visit.CheckedOutAt,
		})
		remember(state, op, "visitor_checkout", hash, visitID)
		addAudit(state, actor, "visitor.checkout", visit.ID, now)
		result = *visit
		return true, nil
	})
	return result, err
}

// AddBlocklistEntry appends a blocked visitor name or contact.
func (s *Service) AddBlocklistEntry(ctx context.Context, tenant, branch, actor string, in BlocklistInput) (BlocklistEntry, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return BlocklistEntry{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return BlocklistEntry{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return BlocklistEntry{}, err
	}
	name := strings.TrimSpace(in.Name)
	reason := strings.TrimSpace(in.Reason)
	if name == "" || len(name) > 120 || reason == "" || len(reason) > 200 {
		return BlocklistEntry{}, fmt.Errorf("%w: name and reason are required", ErrInvalid)
	}
	var result BlocklistEntry
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "blocklist_add", hashOf(in)); err != nil || ok {
			if ok {
				for _, entry := range state.Blocklist {
					if entry.ID == rec.ResultID {
						result = entry
					}
				}
			}
			return false, err
		}
		for _, entry := range state.Blocklist {
			if normalizeText(entry.Name) == normalizeText(name) && normalizeText(entry.Contact) == normalizeText(in.Contact) {
				result = entry
				remember(state, op, "blocklist_add", hashOf(in), entry.ID)
				return true, nil
			}
		}
		entry := BlocklistEntry{
			ID: newID(), Name: name, Contact: strings.TrimSpace(in.Contact), Reason: reason, CreatedAt: now.Format(time.RFC3339),
		}
		state.Blocklist = append(state.Blocklist, entry)
		remember(state, op, "blocklist_add", hashOf(in), entry.ID)
		addAudit(state, actor, "blocklist.add", entry.ID, now)
		result = entry
		return true, nil
	})
	return result, err
}
