package admissions

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Store persists admissions records. The service owns every rule; the store
// runs the writes inside tenant and branch scope.
type Store interface {
	CaptureEnquiry(ctx context.Context, tenantID, branchID string, e Enquiry, newFamily *Family) (Enquiry, bool, error)
	GetEnquiry(ctx context.Context, tenantID, branchID, enquiryID string) (Enquiry, error)
	FindEnquiryByOperation(ctx context.Context, tenantID, branchID, operationID string) (Enquiry, bool, error)
	DuplicatePhoneEnquiries(ctx context.Context, tenantID, branchID, phone, exceptID string) ([]Enquiry, error)
	ListEnquiries(ctx context.Context, tenantID, branchID, query string) ([]Enquiry, error)
	UpdateEnquiryStage(ctx context.Context, tenantID, branchID string, e Enquiry, expectedRevision int64, ev StageEvent) (Enquiry, error)
	UpdateFollowUp(ctx context.Context, tenantID, branchID string, e Enquiry, expectedRevision int64) (Enquiry, error)
	FindEnquiryByReturnToken(ctx context.Context, tenantID, branchID, token string) (Enquiry, bool, error)
	ListStageEvents(ctx context.Context, tenantID, branchID, enquiryID string) ([]StageEvent, error)
	AddScore(ctx context.Context, tenantID, branchID string, s ScoreEntry) (ScoreEntry, bool, error)
	FindScoreByOperation(ctx context.Context, tenantID, branchID, operationID string) (ScoreEntry, bool, error)
	ListScores(ctx context.Context, tenantID, branchID, enquiryID string) ([]ScoreEntry, error)
	CreateFamily(ctx context.Context, tenantID, branchID string, f Family) (Family, error)
	GetFamily(ctx context.Context, tenantID, branchID, familyID string) (Family, error)
	ListFamilies(ctx context.Context, tenantID, branchID string) ([]Family, error)
	ListFeePlans(ctx context.Context, tenantID, branchID, classLabel string) ([]FeePlan, error)
	GetPackConfig(ctx context.Context, tenantID, branchID, classLabel string) (PackConfig, error)
	SavePackConfig(ctx context.Context, tenantID, branchID string, c PackConfig) (PackConfig, error)
}

// Service applies the admissions rules for all five Module A features.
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

func newID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("id-%d", time.Now().UnixNano())
	}
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	h := hex.EncodeToString(b[:])
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:32]
}

func requireScope(tenantID, branchID, actorID string) error {
	if strings.TrimSpace(tenantID) == "" || strings.TrimSpace(branchID) == "" || strings.TrimSpace(actorID) == "" {
		return ErrScope
	}
	return nil
}

// NormalizePhone validates an E.164 number.
func NormalizePhone(raw string) (string, error) {
	p := strings.ReplaceAll(strings.TrimSpace(raw), " ", "")
	if _, err := validatePhone(p); err != nil {
		return "", err
	}
	return p, nil
}

func validatePhone(p string) (string, error) {
	if len(p) < 8 || len(p) > 16 || p[0] != '+' {
		return "", fmt.Errorf("%w: phone must be in +countrycode format", ErrInvalid)
	}
	if p[1] < '1' || p[1] > '9' {
		return "", fmt.Errorf("%w: phone must be in +countrycode format", ErrInvalid)
	}
	for i := 1; i < len(p); i++ {
		if p[i] < '0' || p[i] > '9' {
			return "", fmt.Errorf("%w: phone must contain digits only after +", ErrInvalid)
		}
	}
	return p, nil
}

// HashCNIC normalises digits and returns a tenant-salted SHA-256 hex hash.
// The plain CNIC is never stored or logged. Salting with the tenant id stops a
// stolen hash from being looked up across tenants or against a prebuilt table.
func HashCNIC(raw string) (string, error) {
	return hashCNIC("", raw)
}

func hashCNIC(tenantID, raw string) (string, error) {
	var b strings.Builder
	for _, r := range raw {
		if r >= '0' && r <= '9' {
			b.WriteRune(r)
		}
	}
	digits := b.String()
	if digits == "" {
		return "", nil
	}
	if len(digits) < 5 || len(digits) > 20 {
		return "", fmt.Errorf("%w: cnic must have 5 to 20 digits", ErrInvalid)
	}
	salt := "campuscore:cnic:v1:" + strings.ToLower(strings.TrimSpace(tenantID)) + ":"
	sum := sha256.Sum256([]byte(salt + digits))
	return hex.EncodeToString(sum[:]), nil
}

func canonicalHash(parts ...string) string {
	h := sha256.New()
	for _, p := range parts {
		h.Write([]byte(strings.TrimSpace(p)))
		h.Write([]byte{0})
	}
	return hex.EncodeToString(h.Sum(nil))
}

func normalizeEnquiryInput(in EnquiryInput) (EnquiryInput, error) {
	in.ChildName = strings.TrimSpace(in.ChildName)
	in.ChildNameUrdu = strings.TrimSpace(in.ChildNameUrdu)
	in.PreviousSchool = strings.TrimSpace(in.PreviousSchool)
	in.GuardianName = strings.TrimSpace(in.GuardianName)
	in.OwnerUserID = strings.TrimSpace(in.OwnerUserID)
	in.ClassLabel = strings.TrimSpace(in.ClassLabel)
	in.AcademicYear = strings.TrimSpace(in.AcademicYear)
	in.Notes = strings.TrimSpace(in.Notes)
	in.FamilyID = strings.TrimSpace(in.FamilyID)
	in.OperationID = strings.TrimSpace(in.OperationID)
	in.Source = strings.ToLower(strings.TrimSpace(in.Source))
	if in.ChildName == "" || len(in.ChildName) > 200 {
		return in, fmt.Errorf("%w: child name is required", ErrInvalid)
	}
	if in.GuardianName == "" || len(in.GuardianName) > 200 {
		return in, fmt.Errorf("%w: guardian name is required", ErrInvalid)
	}
	if in.ClassLabel == "" || len(in.ClassLabel) > 80 {
		return in, fmt.Errorf("%w: class is required", ErrInvalid)
	}
	if !validSources[in.Source] {
		return in, fmt.Errorf("%w: source must be walk_in, phone, whatsapp, qr_poster or web", ErrInvalid)
	}
	phone, err := NormalizePhone(in.GuardianPhone)
	if err != nil {
		return in, fmt.Errorf("%w: guardian phone must be in +countrycode format", ErrInvalid)
	}
	in.GuardianPhone = phone
	in.GuardianCnic = strings.TrimSpace(in.GuardianCnic)
	if len(in.Notes) > 4000 {
		return in, fmt.Errorf("%w: notes are too long", ErrInvalid)
	}
	return in, nil
}

// CreateEnquiry captures one lead (A-01). A duplicate guardian phone is flagged
// before a second record is created unless the enquiry explicitly links the
// existing family. The operation id makes an offline replay idempotent.
func (s *Service) CreateEnquiry(ctx context.Context, tenantID, branchID, actorID string, in EnquiryInput) (Enquiry, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return Enquiry{}, err
	}
	if s == nil || s.Store == nil {
		return Enquiry{}, ErrStore
	}
	normalized, err := normalizeEnquiryInput(in)
	if err != nil {
		return Enquiry{}, err
	}
	cnicHash, err := hashCNIC(tenantID, normalized.GuardianCnic)
	if err != nil {
		return Enquiry{}, err
	}
	if normalized.OwnerUserID == "" {
		normalized.OwnerUserID = strings.TrimSpace(actorID)
	}
	opHash := canonicalHash(normalized.ChildName, normalized.ChildNameUrdu, normalized.PreviousSchool, normalized.GuardianName,
		normalized.GuardianPhone, cnicHash, normalized.Source, normalized.OwnerUserID,
		normalized.ClassLabel, normalized.AcademicYear, normalized.Notes, normalized.FamilyID)
	if normalized.OperationID != "" {
		existing, found, err := s.Store.FindEnquiryByOperation(ctx, tenantID, branchID, normalized.OperationID)
		if err != nil {
			return Enquiry{}, err
		}
		if found {
			if existing.OperationHash != opHash {
				return Enquiry{}, ErrOperationConflict
			}
			return existing, nil
		}
	}

	var family Family
	if normalized.FamilyID != "" {
		family, err = s.Store.GetFamily(ctx, tenantID, branchID, normalized.FamilyID)
		if err != nil {
			if errors.Is(err, ErrNotFound) {
				return Enquiry{}, fmt.Errorf("%w: family does not exist in this branch", ErrFamily)
			}
			return Enquiry{}, err
		}
	} else {
		existing, err := s.Store.DuplicatePhoneEnquiries(ctx, tenantID, branchID, normalized.GuardianPhone, "")
		if err != nil {
			return Enquiry{}, err
		}
		if len(existing) > 0 {
			return Enquiry{}, &DuplicatePhoneError{Phone: normalized.GuardianPhone, Existing: existing}
		}
	}

	id := newID()
	now := s.now()
	familyID := normalized.FamilyID
	guardianName := normalized.GuardianName
	guardianPhone := normalized.GuardianPhone
	guardianHash := cnicHash
	var newFamily *Family
	if familyID != "" {
		// Guardian data comes from the shared family, entered once for all
		// siblings (module acceptance pack A scenario 4).
		guardianName = family.Name
		guardianPhone = family.PhoneE164
		if family.CNICHash != "" {
			guardianHash = family.CNICHash
		}
	} else {
		newFamily = &Family{
			ID:        newID(),
			TenantID:  strings.TrimSpace(tenantID),
			BranchID:  strings.TrimSpace(branchID),
			Name:      guardianName,
			PhoneE164: guardianPhone,
			CNICHash:  guardianHash,
			Guardians: []FamilyGuardian{{
				DisplayName: guardianName, PhoneE164: guardianPhone,
				CNICHash: guardianHash, Relationship: "guardian",
			}},
			CreatedBy: strings.TrimSpace(actorID),
			CreatedAt: now,
		}
		familyID = newFamily.ID
	}

	enquiry := Enquiry{
		ID:               id,
		Reference:        "ADM-" + strings.ToUpper(strings.ReplaceAll(id, "-", "")[:8]),
		TenantID:         strings.TrimSpace(tenantID),
		BranchID:         strings.TrimSpace(branchID),
		ChildName:        normalized.ChildName,
		ChildNameUrdu:    normalized.ChildNameUrdu,
		PreviousSchool:   normalized.PreviousSchool,
		GuardianName:     guardianName,
		GuardianPhone:    guardianPhone,
		GuardianCNICHash: guardianHash,
		Source:           normalized.Source,
		OwnerUserID:      normalized.OwnerUserID,
		ClassLabel:       normalized.ClassLabel,
		AcademicYear:     normalized.AcademicYear,
		Stage:            StageEnquiry,
		Notes:            normalized.Notes,
		FamilyID:         familyID,
		StageEnteredAt:   now,
		ReturnToken:      randomToken(),
		Revision:         1,
		OperationID:      normalized.OperationID,
		OperationHash:    opHash,
		CreatedBy:        strings.TrimSpace(actorID),
		CreatedAt:        now,
		UpdatedAt:        now,
	}
	stored, _, err := s.Store.CaptureEnquiry(ctx, tenantID, branchID, enquiry, newFamily)
	if err != nil {
		return Enquiry{}, err
	}
	return stored, nil
}

// GetEnquiry returns one lead.
func (s *Service) GetEnquiry(ctx context.Context, tenantID, branchID, enquiryID string) (Enquiry, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return Enquiry{}, err
	}
	if s == nil || s.Store == nil {
		return Enquiry{}, ErrStore
	}
	if strings.TrimSpace(enquiryID) == "" {
		return Enquiry{}, fmt.Errorf("%w: enquiry id is required", ErrNotFound)
	}
	return s.Store.GetEnquiry(ctx, tenantID, branchID, strings.TrimSpace(enquiryID))
}

// ListEnquiries returns branch enquiries, optionally filtered by name, phone or
// reference.
func (s *Service) ListEnquiries(ctx context.Context, tenantID, branchID, query string) ([]Enquiry, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	return s.Store.ListEnquiries(ctx, tenantID, branchID, strings.TrimSpace(query))
}

// ChangeStage moves an enquiry to a new stage and appends history (A-02).
// Forward moves may not skip a mandatory stage; every change needs a reason.
func (s *Service) ChangeStage(ctx context.Context, tenantID, branchID, actorID, enquiryID string, in StageInput) (Enquiry, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return Enquiry{}, err
	}
	if s == nil || s.Store == nil {
		return Enquiry{}, ErrStore
	}
	to := strings.ToLower(strings.TrimSpace(in.ToStage))
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		return Enquiry{}, ErrReason
	}
	enquiry, err := s.Store.GetEnquiry(ctx, tenantID, branchID, strings.TrimSpace(enquiryID))
	if err != nil {
		return Enquiry{}, err
	}
	if enquiry.Stage == to {
		return Enquiry{}, fmt.Errorf("%w: enquiry is already in %s", ErrInvalid, to)
	}
	if to == StageLost {
		// Any open stage can be marked lost with a reason.
	} else if to == StageEnquiry && enquiry.Stage == StageLost {
		// Reopening a lost lead restarts at enquiry with a reason.
	} else if enquiry.Stage == StageLost {
		return Enquiry{}, fmt.Errorf("%w: reopen the lost enquiry first", ErrInvalid)
	} else {
		fromIdx := stageIndex(enquiry.Stage)
		toIdx := stageIndex(to)
		if fromIdx < 0 || toIdx < 0 {
			return Enquiry{}, fmt.Errorf("%w: unknown stage %q", ErrInvalid, to)
		}
		if toIdx > fromIdx+1 {
			return Enquiry{}, fmt.Errorf("%w: cannot move from %s to %s", ErrStageSkip, enquiry.Stage, to)
		}
		if toIdx < fromIdx-1 {
			return Enquiry{}, fmt.Errorf("%w: move back one stage at a time", ErrInvalid)
		}
	}
	now := s.now()
	ev := StageEvent{
		ID:          newID(),
		EnquiryID:   enquiry.ID,
		FromStage:   enquiry.Stage,
		ToStage:     to,
		Reason:      reason,
		ActorUserID: strings.TrimSpace(actorID),
		OccurredAt:  now,
	}
	expected := enquiry.Revision
	enquiry.Stage = to
	enquiry.StageEnteredAt = now
	enquiry.Revision = expected + 1
	enquiry.UpdatedAt = now
	if to == StageLost {
		enquiry.LostReason = reason
	} else {
		enquiry.LostReason = ""
	}
	return s.Store.UpdateEnquiryStage(ctx, tenantID, branchID, enquiry, expected, ev)
}

// StageHistory returns the append-only stage history for one enquiry.
func (s *Service) StageHistory(ctx context.Context, tenantID, branchID, enquiryID string) ([]StageEvent, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	id := strings.TrimSpace(enquiryID)
	if id == "" {
		return nil, fmt.Errorf("%w: enquiry id is required", ErrNotFound)
	}
	if _, err := s.Store.GetEnquiry(ctx, tenantID, branchID, id); err != nil {
		return nil, err
	}
	return s.Store.ListStageEvents(ctx, tenantID, branchID, id)
}

// AddScore appends one test or interview score entry (module scenario 3). The
// operation id makes an offline replay idempotent, and two devices create two
// separate entries.
func (s *Service) AddScore(ctx context.Context, tenantID, branchID, actorID, enquiryID string, in ScoreInput) (ScoreEntry, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return ScoreEntry{}, err
	}
	if s == nil || s.Store == nil {
		return ScoreEntry{}, ErrStore
	}
	kind := strings.ToLower(strings.TrimSpace(in.Kind))
	if kind != "test" && kind != "interview" {
		return ScoreEntry{}, fmt.Errorf("%w: score kind must be test or interview", ErrInvalid)
	}
	if in.ScoreX100 < 0 || in.ScoreX100 > 10000 {
		return ScoreEntry{}, fmt.Errorf("%w: score must be between 0 and 100", ErrInvalid)
	}
	id := strings.TrimSpace(enquiryID)
	if id == "" {
		return ScoreEntry{}, fmt.Errorf("%w: enquiry id is required", ErrInvalid)
	}
	if _, err := s.Store.GetEnquiry(ctx, tenantID, branchID, id); err != nil {
		return ScoreEntry{}, err
	}
	opID := strings.TrimSpace(in.OperationID)
	if opID != "" {
		existing, found, err := s.Store.FindScoreByOperation(ctx, tenantID, branchID, opID)
		if err != nil {
			return ScoreEntry{}, err
		}
		if found {
			if existing.EnquiryID != id || existing.Kind != kind || existing.ScoreX100 != in.ScoreX100 {
				return ScoreEntry{}, ErrOperationConflict
			}
			return existing, nil
		}
	}
	entry := ScoreEntry{
		ID:          newID(),
		EnquiryID:   id,
		Kind:        kind,
		ScoreX100:   in.ScoreX100,
		DeviceID:    strings.TrimSpace(in.DeviceID),
		EnteredBy:   strings.TrimSpace(actorID),
		OperationID: opID,
		EnteredAt:   s.now(),
	}
	stored, _, err := s.Store.AddScore(ctx, tenantID, branchID, entry)
	return stored, err
}

// Scores lists every score entry for one enquiry, newest first.
func (s *Service) Scores(ctx context.Context, tenantID, branchID, enquiryID string) ([]ScoreEntry, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	return s.Store.ListScores(ctx, tenantID, branchID, strings.TrimSpace(enquiryID))
}

// Merit builds the deterministic merit list from all score entries. It averages
// each kind per applicant and sorts by total descending, then reference, so the
// same entries always produce the same order.
func (s *Service) Merit(ctx context.Context, tenantID, branchID string) ([]MeritRow, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	_, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return nil, err
	}
	return s.meritWithRule(ctx, tenantID, branchID, state.MeritRule, false)
}

// CreateFamily stores a shared family with its guardians.
func (s *Service) CreateFamily(ctx context.Context, tenantID, branchID, actorID string, in FamilyInput) (Family, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return Family{}, err
	}
	if s == nil || s.Store == nil {
		return Family{}, ErrStore
	}
	name := strings.TrimSpace(in.Name)
	if name == "" || len(name) > 200 {
		return Family{}, fmt.Errorf("%w: family name is required", ErrFamily)
	}
	phone, err := NormalizePhone(in.PhoneE164)
	if err != nil {
		return Family{}, fmt.Errorf("%w: phone must be in +countrycode format", ErrFamily)
	}
	cnicHash, err := hashCNIC(tenantID, in.GuardianCnic)
	if err != nil {
		return Family{}, err
	}
	guardians := make([]FamilyGuardian, 0, len(in.Guardians))
	for _, g := range in.Guardians {
		g.DisplayName = strings.TrimSpace(g.DisplayName)
		g.Relationship = strings.TrimSpace(g.Relationship)
		if g.DisplayName == "" {
			return Family{}, fmt.Errorf("%w: guardian name is required", ErrFamily)
		}
		if strings.TrimSpace(g.PhoneE164) != "" {
			p, err := NormalizePhone(g.PhoneE164)
			if err != nil {
				return Family{}, fmt.Errorf("%w: guardian phone must be in +countrycode format", ErrFamily)
			}
			g.PhoneE164 = p
		}
		if strings.TrimSpace(g.CNICHash) == "" && strings.TrimSpace(in.GuardianCnic) != "" {
			g.CNICHash = cnicHash
		}
		guardians = append(guardians, g)
	}
	if len(guardians) == 0 {
		guardians = append(guardians, FamilyGuardian{
			DisplayName: name, PhoneE164: phone, CNICHash: cnicHash, Relationship: "guardian",
		})
	}
	f := Family{
		ID:        newID(),
		TenantID:  strings.TrimSpace(tenantID),
		BranchID:  strings.TrimSpace(branchID),
		Name:      name,
		PhoneE164: phone,
		CNICHash:  cnicHash,
		Address:   strings.TrimSpace(in.Address),
		Guardians: guardians,
		CreatedBy: strings.TrimSpace(actorID),
		CreatedAt: s.now(),
	}
	return s.Store.CreateFamily(ctx, tenantID, branchID, f)
}

// GetFamily returns one family with shared guardian data.
func (s *Service) GetFamily(ctx context.Context, tenantID, branchID, familyID string) (Family, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return Family{}, err
	}
	if s == nil || s.Store == nil {
		return Family{}, ErrStore
	}
	return s.Store.GetFamily(ctx, tenantID, branchID, strings.TrimSpace(familyID))
}

// FamilyMatches suggests existing families by phone, CNIC hash and address
// similarity before a new family or second enquiry is created (A-05).
func (s *Service) FamilyMatches(ctx context.Context, tenantID, branchID, phone, cnic, address string) ([]FamilyMatch, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	families, err := s.Store.ListFamilies(ctx, tenantID, branchID)
	if err != nil {
		return nil, err
	}
	normPhone := strings.TrimSpace(phone)
	if normalized, err := NormalizePhone(normPhone); err == nil {
		normPhone = normalized
	}
	hash, _ := hashCNIC(tenantID, cnic)
	addrTokens := tokenSet(address)
	out := make([]FamilyMatch, 0)
	for _, f := range families {
		reasons := make([]string, 0, 3)
		score := 0
		if normPhone != "" && f.PhoneE164 == normPhone {
			reasons = append(reasons, "phone")
			score += 60
		}
		if hash != "" && f.CNICHash == hash {
			reasons = append(reasons, "cnic")
			score += 70
		}
		if len(addrTokens) > 0 && addressSimilarity(addrTokens, tokenSet(f.Address)) >= 0.5 {
			reasons = append(reasons, "address")
			score += 20
		}
		if len(reasons) > 0 {
			out = append(out, FamilyMatch{Family: f, Reasons: reasons, Score: score})
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].Score != out[j].Score {
			return out[i].Score > out[j].Score
		}
		return out[i].Family.ID < out[j].Family.ID
	})
	return out, nil
}

func tokenSet(text string) map[string]bool {
	out := map[string]bool{}
	for _, f := range strings.FieldsFunc(strings.ToLower(text), func(r rune) bool {
		return !(r >= 'a' && r <= 'z' || r >= '0' && r <= '9')
	}) {
		if len(f) > 1 {
			out[f] = true
		}
	}
	return out
}

func addressSimilarity(a, b map[string]bool) float64 {
	if len(a) == 0 || len(b) == 0 {
		return 0
	}
	common := 0
	for token := range a {
		if b[token] {
			common++
		}
	}
	union := len(a) + len(b) - common
	if union == 0 {
		return 0
	}
	return float64(common) / float64(union)
}

const siblingDiscountPercent = 10

// Quote computes the instant class-wise quote from live fee plans plus sibling
// and scholarship rules (A-03). Money stays in integer minor units with
// half-up rounding. A zero-payable total is allowed (100% scholarship).
func (s *Service) Quote(ctx context.Context, tenantID, branchID string, in QuoteInput) (Quote, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return Quote{}, err
	}
	if s == nil || s.Store == nil {
		return Quote{}, ErrStore
	}
	classLabel := strings.TrimSpace(in.ClassLabel)
	if classLabel == "" || len(classLabel) > 80 {
		return Quote{}, fmt.Errorf("%w: class is required", ErrInvalid)
	}
	if in.ScholarshipPercent < 0 || in.ScholarshipPercent > 100 {
		return Quote{}, fmt.Errorf("%w: scholarship percent must be between 0 and 100", ErrInvalid)
	}
	plans, err := s.Store.ListFeePlans(ctx, tenantID, branchID, classLabel)
	if err != nil {
		return Quote{}, err
	}
	if len(plans) == 0 {
		return Quote{}, ErrNoFeePlan
	}
	quote := Quote{ClassLabel: classLabel, Currency: "PKR", Lines: make([]QuoteLine, 0, len(plans)), GeneratedAt: s.now()}
	var monthly int64
	for _, p := range plans {
		currency := strings.TrimSpace(p.Currency)
		if currency != "" {
			if quote.Currency == "PKR" || quote.Currency == "" {
				quote.Currency = currency
			}
		}
		quote.Lines = append(quote.Lines, QuoteLine{
			Name: p.Name, Frequency: p.Frequency, AmountMinor: p.AmountMinor,
		})
		switch p.Frequency {
		case "monthly":
			monthly += p.AmountMinor
		case "term":
			monthly += (p.AmountMinor + 1) / 3
		case "annual":
			monthly += (p.AmountMinor + 6) / 12
		case "one_time":
			quote.OneTimeMinor += p.AmountMinor
		default:
			return Quote{}, fmt.Errorf("%w: unknown fee frequency %q", ErrInvalid, p.Frequency)
		}
	}
	quote.MonthlyMinor = monthly
	discountPercent := in.ScholarshipPercent
	if in.Sibling {
		discountPercent += siblingDiscountPercent
	}
	if discountPercent > 100 {
		discountPercent = 100
	}
	quote.DiscountPercent = discountPercent
	quote.DiscountMinor = (monthly*int64(discountPercent) + 50) / 100
	quote.PayableMonthlyMinor = monthly - quote.DiscountMinor
	quote.PayableOneTimeMinor = quote.OneTimeMinor
	quote.WhatsAppText = fmt.Sprintf(
		"Admission quote for %s: monthly fee %s %s after %d%% discount; one-time charges %s %s.",
		classLabel, quote.Currency, formatMinor(quote.PayableMonthlyMinor),
		discountPercent, quote.Currency, formatMinor(quote.PayableOneTimeMinor),
	)
	return quote, nil
}

// QuoteInput selects the class and discounts for a quote.
type QuoteInput struct {
	ClassLabel         string `json:"classLabel"`
	Sibling            bool   `json:"sibling"`
	ScholarshipPercent int    `json:"scholarshipPercent"`
}

// ScoreInput is the body for appending a score entry.
type ScoreInput struct {
	Kind        string `json:"kind"`
	ScoreX100   int    `json:"scoreX100"`
	DeviceID    string `json:"deviceId"`
	OperationID string `json:"operationId"`
}

// StageInput is the body for a stage change.
type StageInput struct {
	ToStage string `json:"toStage"`
	Reason  string `json:"reason"`
}

// SavePackConfig validates and stores the configurable pack for a class.
func (s *Service) SavePackConfig(ctx context.Context, tenantID, branchID, actorID string, in PackConfig) (PackConfig, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return PackConfig{}, err
	}
	if s == nil || s.Store == nil {
		return PackConfig{}, ErrStore
	}
	in.ClassLabel = strings.TrimSpace(in.ClassLabel)
	if in.ClassLabel == "" || len(in.ClassLabel) > 80 {
		return PackConfig{}, fmt.Errorf("%w: class is required", ErrInvalid)
	}
	if in.FormPriceMinor < 0 {
		return PackConfig{}, fmt.Errorf("%w: form price cannot be negative", ErrInvalid)
	}
	in.Currency = strings.ToUpper(strings.TrimSpace(in.Currency))
	if in.Currency == "" {
		in.Currency = "PKR"
	}
	if len(in.Currency) != 3 {
		return PackConfig{}, fmt.Errorf("%w: currency must be a 3-letter code", ErrInvalid)
	}
	var err error
	if in.Books, err = validatePackItems(in.Books); err != nil {
		return PackConfig{}, err
	}
	if in.Uniforms, err = validatePackItems(in.Uniforms); err != nil {
		return PackConfig{}, err
	}
	in.UpdatedBy = strings.TrimSpace(actorID)
	in.UpdatedAt = s.now()
	return s.Store.SavePackConfig(ctx, tenantID, branchID, in)
}

func validatePackItems(items []PackItem) ([]PackItem, error) {
	out := make([]PackItem, 0, len(items))
	for _, item := range items {
		item.Name = strings.TrimSpace(item.Name)
		item.Note = strings.TrimSpace(item.Note)
		if item.Name == "" {
			return nil, fmt.Errorf("%w: pack item needs a name", ErrInvalid)
		}
		if item.Quantity < 1 || item.Quantity > 999 {
			return nil, fmt.Errorf("%w: pack item quantity must be 1 to 999", ErrInvalid)
		}
		if len(out) >= 100 {
			return nil, fmt.Errorf("%w: too many pack items", ErrInvalid)
		}
		out = append(out, item)
	}
	return out, nil
}

// AdmissionPack assembles the branded printable pack for a class group (A-04).
func (s *Service) AdmissionPack(ctx context.Context, tenantID, branchID, classLabel, enquiryID string) (AdmissionPack, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return AdmissionPack{}, err
	}
	if s == nil || s.Store == nil {
		return AdmissionPack{}, ErrStore
	}
	classLabel = strings.TrimSpace(classLabel)
	enquiryID = strings.TrimSpace(enquiryID)
	var enquiry *Enquiry
	if enquiryID != "" {
		e, err := s.Store.GetEnquiry(ctx, tenantID, branchID, enquiryID)
		if err != nil {
			return AdmissionPack{}, err
		}
		enquiry = &e
		if classLabel == "" {
			classLabel = e.ClassLabel
		}
	}
	if classLabel == "" {
		return AdmissionPack{}, fmt.Errorf("%w: class is required", ErrInvalid)
	}
	cfg, err := s.Store.GetPackConfig(ctx, tenantID, branchID, classLabel)
	if err != nil && !errors.Is(err, ErrNotFound) {
		return AdmissionPack{}, err
	}
	if errors.Is(err, ErrNotFound) {
		cfg = PackConfig{ClassLabel: classLabel, Currency: "PKR"}
	}
	pack := AdmissionPack{
		ClassLabel:     classLabel,
		FormPriceMinor: cfg.FormPriceMinor,
		Currency:       cfg.Currency,
		Books:          nonNilItems(cfg.Books),
		Uniforms:       nonNilItems(cfg.Uniforms),
		DocumentsChecklist: []string{
			"Birth certificate or B-Form",
			"Previous school result card",
			"Guardian CNIC copy",
			"Two recent photographs",
		},
		Declaration: "I confirm the information above is correct and I accept the school rules and fee policy.",
		OrderText:   "Admission order for " + classLabel,
	}
	if pack.Currency == "" {
		pack.Currency = "PKR"
	}
	if enquiry != nil {
		pack.EnquiryID = enquiry.ID
		pack.Reference = enquiry.Reference
		pack.ChildName = enquiry.ChildName
		pack.ChildNameUrdu = enquiry.ChildNameUrdu
		pack.PreviousSchool = enquiry.PreviousSchool
		pack.GuardianName = enquiry.GuardianName
		pack.AcademicYear = enquiry.AcademicYear
		pack.OrderText = fmt.Sprintf("Admission order %s for %s", enquiry.Reference, classLabel)
		pack.ReturnToken = enquiry.ReturnToken
		if enquiry.ReturnToken != "" {
			pack.TrackingPayload = "campuscore://admissions/return/" + enquiry.ReturnToken
		}
	}
	return pack, nil
}

func nonNilItems(items []PackItem) []PackItem {
	if items == nil {
		return []PackItem{}
	}
	return items
}

func formatMinor(minor int64) string {
	if minor < 0 {
		return fmt.Sprintf("-%d.%02d", (-minor)/100, (-minor)%100)
	}
	return fmt.Sprintf("%d.%02d", minor/100, minor%100)
}

// randomToken returns an opaque 128-bit hex token. It carries no PII; a scan
// of the pack QR resolves the enquiry inside the same tenant and branch.
func randomToken() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return newID()
	}
	return hex.EncodeToString(b[:])
}

// SetFollowUp saves or clears the follow-up time and note for a lead.
func (s *Service) SetFollowUp(ctx context.Context, tenantID, branchID, actorID, enquiryID string, in FollowUpInput) (Enquiry, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return Enquiry{}, err
	}
	if s == nil || s.Store == nil {
		return Enquiry{}, ErrStore
	}
	note := strings.TrimSpace(in.Note)
	if len(note) > 500 {
		return Enquiry{}, fmt.Errorf("%w: follow-up note is too long", ErrInvalid)
	}
	enquiry, err := s.Store.GetEnquiry(ctx, tenantID, branchID, strings.TrimSpace(enquiryID))
	if err != nil {
		return Enquiry{}, err
	}
	expected := enquiry.Revision
	enquiry.FollowUpAt = in.FollowUpAt
	enquiry.FollowUpNote = note
	enquiry.Revision = expected + 1
	enquiry.UpdatedAt = s.now()
	return s.Store.UpdateFollowUp(ctx, tenantID, branchID, enquiry, expected)
}

// ConvertToAdmission moves a result-stage lead to admission in one step. It
// still goes through ChangeStage so the reason and history rules apply.
func (s *Service) ConvertToAdmission(ctx context.Context, tenantID, branchID, actorID, enquiryID, reason string) (Enquiry, error) {
	enquiry, err := s.GetEnquiry(ctx, tenantID, branchID, strings.TrimSpace(enquiryID))
	if err != nil {
		return Enquiry{}, err
	}
	if enquiry.Stage != StageResult {
		return Enquiry{}, fmt.Errorf("%w: only a result-stage enquiry can be converted to admission", ErrStageSkip)
	}
	reason = strings.TrimSpace(reason)
	if reason == "" {
		reason = "Converted to admission"
	}
	return s.ChangeStage(ctx, tenantID, branchID, actorID, enquiry.ID, StageInput{ToStage: StageAdmission, Reason: reason})
}

// Reminders returns every open lead with its stage SLA due time and marks the
// stale leads that need an automatic nudge (A-02).
func (s *Service) Reminders(ctx context.Context, tenantID, branchID string) ([]Reminder, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	enquiries, err := s.Store.ListEnquiries(ctx, tenantID, branchID, "")
	if err != nil {
		return nil, err
	}
	now := s.now()
	out := make([]Reminder, 0, len(enquiries))
	for _, e := range enquiries {
		hours, ok := stageSLAHours[e.Stage]
		entered := e.StageEnteredAt
		if entered.IsZero() {
			entered = e.CreatedAt
		}
		due := entered.Add(time.Duration(hours) * time.Hour)
		followDue := e.FollowUpAt != nil && !now.Before(*e.FollowUpAt)
		reason := "sla_due"
		message := fmt.Sprintf("%s %s is due for a stage review", e.Reference, e.ChildName)
		if ok {
			message = fmt.Sprintf("%s %s: %s stage review due", e.Reference, e.ChildName, e.Stage)
		}
		effectiveDue := due
		if followDue {
			reason = "follow_up_due"
			effectiveDue = *e.FollowUpAt
			message = fmt.Sprintf("%s %s: follow-up due", e.Reference, e.ChildName)
			if e.FollowUpNote != "" {
				message += " (" + e.FollowUpNote + ")"
			}
		}
		if e.Stage == StageLost {
			continue
		}
		if e.Stage == StageFeePaid && !followDue {
			// Fee paid is a finished pipeline state; only an explicit follow-up
			// on it still creates a reminder.
			continue
		}
		overdue := now.After(effectiveDue)
		overdueMinutes := 0
		if overdue {
			overdueMinutes = int(now.Sub(effectiveDue).Minutes())
		}
		if ok || followDue {
			out = append(out, Reminder{
				EnquiryID: e.ID, Reference: e.Reference, ChildName: e.ChildName,
				ClassLabel: e.ClassLabel, Stage: e.Stage, StageEnteredAt: entered,
				DueAt: effectiveDue, Overdue: overdue, OverdueMinutes: overdueMinutes,
				Reason: reason, Message: message, FollowUpAt: e.FollowUpAt, FollowUpNote: e.FollowUpNote,
			})
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].Overdue != out[j].Overdue {
			return out[i].Overdue
		}
		if !out[i].DueAt.Equal(out[j].DueAt) {
			return out[i].DueAt.Before(out[j].DueAt)
		}
		return out[i].Reference < out[j].Reference
	})
	return out, nil
}

// ReturnLookup resolves the opaque return token printed on a pack QR inside the
// caller's tenant and branch.
func (s *Service) ReturnLookup(ctx context.Context, tenantID, branchID, token string) (Enquiry, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return Enquiry{}, err
	}
	if s == nil || s.Store == nil {
		return Enquiry{}, ErrStore
	}
	token = strings.TrimSpace(token)
	if len(token) != 32 {
		return Enquiry{}, fmt.Errorf("%w: return token", ErrNotFound)
	}
	e, found, err := s.Store.FindEnquiryByReturnToken(ctx, tenantID, branchID, token)
	if err != nil {
		return Enquiry{}, err
	}
	if !found {
		return Enquiry{}, fmt.Errorf("%w: return token", ErrNotFound)
	}
	return e, nil
}
