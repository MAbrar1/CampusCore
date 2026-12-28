package imports

import (
	"io"
	"strings"
	"unicode"
)

// MappingSuggestion is one proposed source-column to target-field mapping.
type MappingSuggestion struct {
	Source     string `json:"source"`
	Target     string `json:"target"`
	Confidence string `json:"confidence"`
}

// Analysis is the result of reading a CSV or spreadsheet header row without
// writing anything. The wizard shows these mapping suggestions to the user.
type Analysis struct {
	Format          string              `json:"format"`
	Headers         []string            `json:"headers"`
	Suggestions     []MappingSuggestion `json:"suggestions"`
	MissingRequired []string            `json:"missingRequired"`
	MergedCells     int                 `json:"mergedCells"`
}

var knownFields = []string{
	FieldAdmissionNumber, FieldLegalName, FieldCallName, FieldUrduName,
	FieldAcademicYear, FieldClassLabel, FieldSectionLabel, FieldRollNumber,
}

// suggestionAliases uses compact keys: lowercase letters and digits only, with
// Arabic letter variants folded. English and Urdu legacy column names both map.
var suggestionAliases = map[string]string{
	"admissionnumber": FieldAdmissionNumber, "admissionno": FieldAdmissionNumber,
	"admission": FieldAdmissionNumber, "admissionid": FieldAdmissionNumber,
	"admno": FieldAdmissionNumber, "adm": FieldAdmissionNumber,
	"registrationnumber": FieldAdmissionNumber, "registrationno": FieldAdmissionNumber,
	"regno": FieldAdmissionNumber, "regnumber": FieldAdmissionNumber,
	"داخلہنمبر": FieldAdmissionNumber, "داخلہ": FieldAdmissionNumber,
	"رجسٹریشننمبر": FieldAdmissionNumber, "رجسٹریشن": FieldAdmissionNumber,

	"legalname": FieldLegalName, "legal": FieldLegalName,
	"studentname": FieldLegalName, "name": FieldLegalName,
	"fullname": FieldLegalName, "learnername": FieldLegalName,
	"نام": FieldLegalName, "طالبعلمکانام": FieldLegalName, "طالبعلم": FieldLegalName,
	"مکملنام": FieldLegalName, "شاگردکانام": FieldLegalName,

	"callname": FieldCallName, "call": FieldCallName, "preferred": FieldCallName,
	"preferredname": FieldCallName, "nickname": FieldCallName, "petname": FieldCallName,
	"عرفینام": FieldCallName, "عرفی": FieldCallName, "پکارکانام": FieldCallName,
	"مختصرنام": FieldCallName,

	"urduname": FieldUrduName, "urdu": FieldUrduName,
	"اردونام": FieldUrduName, "اردو": FieldUrduName,

	"academicyear": FieldAcademicYear, "academicyr": FieldAcademicYear,
	"year": FieldAcademicYear, "session": FieldAcademicYear,
	"sessionyear": FieldAcademicYear, "تعلیمیسال": FieldAcademicYear,
	"سال": FieldAcademicYear, "سیشن": FieldAcademicYear,

	"class": FieldClassLabel, "classlabel": FieldClassLabel, "grade": FieldClassLabel,
	"gradelabel": FieldClassLabel, "gradelevel": FieldClassLabel,
	"کلاس": FieldClassLabel, "درجہ": FieldClassLabel, "جماعت": FieldClassLabel,

	"section": FieldSectionLabel, "sectionlabel": FieldSectionLabel,
	"sec": FieldSectionLabel, "سیکشن": FieldSectionLabel, "حصہ": FieldSectionLabel,

	"roll": FieldRollNumber, "rollno": FieldRollNumber, "rollnumber": FieldRollNumber,
	"rollnum": FieldRollNumber, "رولنمبر": FieldRollNumber, "رول": FieldRollNumber,
}

// compactHeader keeps letters and digits only, lowercases Latin and folds
// common Arabic/Urdu letter variants so legacy headers match reliably.
func compactHeader(value string) string {
	value = strings.TrimSpace(strings.TrimPrefix(value, "\ufeff"))
	var b strings.Builder
	for _, r := range strings.ToLower(value) {
		switch r {
		case '\u0640', '\u064b', '\u064c', '\u064d', '\u064e', '\u064f', '\u0650', '\u0651', '\u0652':
			continue
		case 'ي', 'ى', 'ۍ':
			r = 'ی'
		case 'ك':
			r = 'ک'
		case 'ة', 'ه':
			r = 'ہ'
		}
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			b.WriteRune(r)
		}
	}
	return b.String()
}

// SuggestMapping returns one suggestion per target field, in header order.
func SuggestMapping(headers []string) []MappingSuggestion {
	out := []MappingSuggestion{}
	used := make(map[string]bool)
	for _, raw := range headers {
		source := strings.TrimSpace(strings.TrimPrefix(raw, "\ufeff"))
		compact := compactHeader(source)
		if source == "" || compact == "" {
			continue
		}
		target := ""
		confidence := "medium"
		for _, field := range knownFields {
			if compact == compactHeader(field) {
				target, confidence = field, "high"
				break
			}
		}
		if target == "" {
			target = suggestionAliases[compact]
		}
		if target == "" || used[target] {
			continue
		}
		used[target] = true
		out = append(out, MappingSuggestion{Source: source, Target: target, Confidence: confidence})
	}
	return out
}

func analysisFor(format string, table sheet, merged int) Analysis {
	headers := []string{}
	for _, header := range table.header {
		if strings.TrimSpace(header) != "" {
			headers = append(headers, header)
		}
	}
	suggestions := SuggestMapping(headers)
	suggested := make(map[string]bool, len(suggestions))
	for _, item := range suggestions {
		suggested[item.Target] = true
	}
	missing := []string{}
	for _, required := range []string{FieldAdmissionNumber, FieldLegalName} {
		if !suggested[required] {
			missing = append(missing, required)
		}
	}
	return Analysis{
		Format: format, Headers: headers, Suggestions: suggestions,
		MissingRequired: missing, MergedCells: merged,
	}
}

// AnalyzeCSV reads CSV headers and returns mapping suggestions. It never writes.
func AnalyzeCSV(r io.Reader) (Analysis, error) {
	table, err := parseCSV(r)
	if err != nil {
		return Analysis{}, err
	}
	return analysisFor("csv", table, 0), nil
}

// AnalyzeSpreadsheet reads an XLSX file and returns mapping suggestions. It
// never writes. Merged cells are counted in the result.
func AnalyzeSpreadsheet(data []byte) (Analysis, error) {
	table, err := parseXLSX(data)
	if err != nil {
		return Analysis{}, err
	}
	return analysisFor("xlsx", table, table.mergedCells), nil
}
