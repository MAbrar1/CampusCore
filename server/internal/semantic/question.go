package semantic

import (
	"errors"
	"fmt"
	"regexp"
	"strings"

	"campuscore/server/internal/aiplan"
)

// ErrUnsupportedQuestion means the question did not match any approved metric
// in the dictionary. The caller refuses it and audits the attempt.
var ErrUnsupportedQuestion = errors.New("semantic: question is not covered by an approved metric")

// ParsedQuestion is the deterministic local-rules plan for one question. It
// never sets tenant, branch or class scope; the server adds scope from the
// caller's principal before validation and query building.
type ParsedQuestion struct {
	Plan       aiplan.Plan
	Confidence int
	Why        []string
}

var (
	classQuestionPattern = regexp.MustCompile(`(?i)\b(?:class|grade|کلاس)\s*[:=]?\s*([0-9A-Za-z\x{0600}-\x{06FF}]+(?:-[0-9A-Za-z\x{0600}-\x{06FF}]+)?)`)
	isoDatePattern       = regexp.MustCompile(`\b(20\d{2}-\d{2}-\d{2})\b`)
)

func containsAny(text string, words ...string) bool {
	for _, word := range words {
		if strings.Contains(text, word) {
			return true
		}
	}
	return false
}

// ParseQuestion maps a plain-language question to one approved metric and its
// allowed filters. It understands English, Roman Urdu and Urdu keywords for the
// three slice metrics. It refuses instruction-like text and unmatched questions
// instead of guessing.
func ParseQuestion(question string) (ParsedQuestion, error) {
	text := strings.TrimSpace(question)
	if text == "" || len(text) > 2000 {
		return ParsedQuestion{}, ErrUnsupportedQuestion
	}
	if aiplan.LooksLikeInstruction(text) {
		return ParsedQuestion{}, aiplan.ErrSuspiciousValue
	}
	lower := strings.ToLower(text)
	metric := ""
	switch {
	case containsAny(lower, "attendance", "hazri", "haziri", "حاضری"):
		metric = MetricAttendanceSummary
	case containsAny(lower, "fee", "fees", "collection", "وصولی", "fees collection"):
		metric = MetricFeeCollectionTotals
	case containsAny(lower, "student", "students", "enrol", "طلبہ", "تعداد"):
		metric = MetricStudentCount
	default:
		return ParsedQuestion{}, ErrUnsupportedQuestion
	}

	filters := map[string]string{}
	why := []string{fmt.Sprintf("Matched approved metric %s from the question.", metric)}

	if match := classQuestionPattern.FindStringSubmatch(text); match != nil && len(match) > 1 {
		if metric == MetricFeeCollectionTotals {
			// Fee totals are grouped by entry type and do not accept a class filter.
			return ParsedQuestion{}, ErrUnsupportedQuestion
		}
		filters["class"] = strings.TrimSpace(match[1])
		why = append(why, "Applied the class filter named in the question.")
	}

	if metric == MetricAttendanceSummary || metric == MetricFeeCollectionTotals {
		dates := isoDatePattern.FindAllString(text, -1)
		switch len(dates) {
		case 1:
			filters["from"] = dates[0]
			filters["to"] = dates[0]
			why = append(why, "Applied the date named in the question.")
		case 2:
			filters["from"] = dates[0]
			filters["to"] = dates[1]
			why = append(why, "Applied the date range named in the question.")
		}
	}

	confidence := 70
	if len(filters) > 0 {
		confidence = 85
	}
	return ParsedQuestion{
		Plan:       aiplan.Plan{Metric: metric, Filters: filters},
		Confidence: confidence,
		Why:        why,
	}, nil
}
