package admissions

import (
	"net/http"
	"strings"
)

// HTTP handlers for FAM-02 rules and screening.

func (s *Server) documents(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	out, err := s.Service.Documents(r.Context(), tenant, branch, r.PathValue("enquiryId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, out)
}

func (s *Server) confirmDocument(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body DocumentInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	rec, err := s.Service.ConfirmDocument(r.Context(), tenant, branch, subject(r), r.PathValue("enquiryId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, rec)
}

func (s *Server) meritRule(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	rule, err := s.Service.MeritRule(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, rule)
}

type meritRuleBody struct {
	BranchID        string `json:"branchId"`
	TestWeight      int    `json:"testWeight"`
	InterviewWeight int    `json:"interviewWeight"`
	TieBreak        string `json:"tieBreak"`
	BlindMarking    bool   `json:"blindMarking"`
}

func (s *Server) saveMeritRule(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body meritRuleBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	rule, err := s.Service.SaveMeritRule(r.Context(), tenant, branch, subject(r), MeritRule{
		TestWeight: body.TestWeight, InterviewWeight: body.InterviewWeight,
		TieBreak: body.TieBreak, BlindMarking: body.BlindMarking,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, rule)
}

type branchBody struct {
	BranchID string `json:"branchId"`
}

func (s *Server) publishMerit(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body branchBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	snap, err := s.Service.PublishMerit(r.Context(), tenant, branch, subject(r))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, snap)
}

func (s *Server) publishedMerit(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	snap, err := s.Service.PublishedMerit(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	if snap == nil {
		writeJSON(w, http.StatusOK, map[string]any{"published": false})
		return
	}
	writeJSON(w, http.StatusOK, snap)
}

func (s *Server) seats(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	items, err := s.Service.Seats(r.Context(), tenant, branch, subject(r))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *Server) setSeatCapacity(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body SeatCapacityInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	sum, err := s.Service.SetSeatCapacity(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, sum)
}

func (s *Server) addWaitlist(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body WaitlistInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	entry, err := s.Service.AddToWaitlist(r.Context(), tenant, branch, subject(r), body.EnquiryID, body.OperationID)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, entry)
}

func (s *Server) acceptOffer(w http.ResponseWriter, r *http.Request) {
	s.waitlistDecision(w, r, true)
}

func (s *Server) declineOffer(w http.ResponseWriter, r *http.Request) {
	s.waitlistDecision(w, r, false)
}

func (s *Server) waitlistDecision(w http.ResponseWriter, r *http.Request, accept bool) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	var entry WaitlistEntry
	var err error
	if accept {
		entry, err = s.Service.AcceptOffer(r.Context(), tenant, branch, subject(r), r.PathValue("entryId"))
	} else {
		entry, err = s.Service.DeclineOffer(r.Context(), tenant, branch, subject(r), r.PathValue("entryId"))
	}
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, entry)
}

func (s *Server) addSchoolNote(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body SchoolNoteInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	note, err := s.Service.AddSchoolNote(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, note)
}

func (s *Server) listSchoolNotes(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	items, err := s.Service.ListSchoolNotes(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *Server) screen(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body ScreeningInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.Screen(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	status := http.StatusOK
	if strings.TrimSpace(result.EnquiryID) != "" {
		status = http.StatusCreated
	}
	writeJSON(w, status, result)
}

func (s *Server) listScreenings(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	items, err := s.Service.ListScreenings(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}
