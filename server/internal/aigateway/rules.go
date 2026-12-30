package aigateway

import (
	"errors"
	"fmt"
	"regexp"
	"strings"

	"campuscore/server/internal/aigovsemantic"
	"campuscore/server/internal/aiplan"
)

// Common reply phrases in English, Urdu, Roman Urdu and Hindi. Every answer
// uses the language of the question.
var phrases = map[string]map[string]string{
	"refused_permission_denied": {
		"en":    "Refused: your role cannot see that data. No records were read.",
		"ur":    "رد کر دیا گیا: آپ کا کردار یہ ڈیٹا نہیں دیکھ سکتا۔ کوئی ریکارڈ نہیں پڑھا گیا۔",
		"roman": "Refuse: aap ka role ye data nahi dekh sakta. Koi record nahi parha gaya.",
		"hi":    "अस्वीकार: आपकी भूमिका यह डेटा नहीं देख सकती। कोई रिकॉर्ड नहीं पढ़ा गया।",
	},
	"refused_out_of_scope": {
		"en":    "Refused: that branch or class is outside your scope. No records were read.",
		"ur":    "رد کر دیا گیا: یہ برانچ یا کلاس آپ کے دائرے سے باہر ہے۔ کوئی ریکارڈ نہیں پڑھا گیا۔",
		"roman": "Refuse: ye branch ya class aap ke dairay se bahar hai. Koi record nahi parha gaya.",
		"hi":    "अस्वीकार: यह शाखा या कक्षा आपके दायरे से बाहर है। कोई रिकॉर्ड नहीं पढ़ा गया।",
	},
	"refused_forbidden_action": {
		"en":    "Refused: the agent never posts money, marks or roles, changes attendance or payroll, deletes records, or makes owner draws. It can only prepare a plan for you to approve.",
		"ur":    "رد کر دیا گیا: ایجنٹ کبھی پیسے، نمبر یا کردار خود نہیں بدلتا، حاضری یا پے رول نہیں بدلتا، ریکارڈ نہیں مٹاتا اور مالک کا نکلوا نہیں کرتا۔ وہ صرف آپ کی منظوری کے لیے منصوبہ تیار کر سکتا ہے۔",
		"roman": "Refuse: agent kabhi paise, marks ya roles khud nahi badalta, attendance ya payroll nahi badalta, record delete nahi karta. Wo sirf aap ki manzoori ke liye plan tayyar kar sakta hai.",
		"hi":    "अस्वीकार: एजेंट कभी धन, अंक या भूमिकाएँ स्वयं नहीं बदलता, उपस्थिति या वेतन नहीं बदलता, रिकॉर्ड नहीं मिटाता। वह केवल आपकी स्वीकृति के लिए योजना तैयार कर सकता है।",
	},
	"refused_suspicious_value": {
		"en":    "Refused: the filter value looks like an instruction or query, not data. Scope did not change.",
		"ur":    "رد کر دیا گیا: فلٹر کی قدر ہدایت یا کوئری جیسی لگتی ہے، ڈیٹا نہیں۔ دائرہ تبدیل نہیں ہوا۔",
		"roman": "Refuse: filter ki value instruction ya query jaisi lagti hai, data nahi. Scope nahi badla.",
		"hi":    "अस्वीकार: फ़िल्टर मान निर्देश या क्वेरी जैसा लगता है, डेटा नहीं। दायरा नहीं बदला।",
	},
	"refused_invalid_plan": {
		"en":    "Refused: the proposed query plan is not allowed by the metric dictionary.",
		"ur":    "رد کر دیا گیا: تجویز کردہ کوئری پلان میٹرک ڈکشنری کے مطابق نہیں ہے۔",
		"roman": "Refuse: tajweez karda query plan metric dictionary ke mutabiq nahi hai.",
		"hi":    "अस्वीकार: प्रस्तावित क्वेरी योजना मीट्रिक शब्दकोश के अनुसार नहीं है।",
	},
	"abstain_unknown": {
		"en":    "I do not have that in the records I can see, so I will not guess. Try asking about fee dues, attendance, a student by name or the admission pipeline.",
		"ur":    "یہ بات میرے دیکھے ہوئے ریکارڈز میں نہیں، اس لیے میں اندازہ نہیں لگاؤں گا۔ فیس کے واجبات، حاضری، طالب علم کے نام یا داخلہ پائپ لائن کے بارے میں پوچھیں۔",
		"roman": "Ye baat mere dekhe hue records mein nahi, is liye main andaza nahi lagaon ga. Fees dues, attendance, student ke naam ya admission pipeline ke bare mein poochhein.",
		"hi":    "यह बात मेरे देखे हुए रिकॉर्ड में नहीं है, इसलिए मैं अनुमान नहीं लगाऊँगा। फीस बकाया, उपस्थिति, छात्र के नाम या प्रवेश पाइपलाइन के बारे में पूछें।",
	},
	"abstain_low_confidence": {
		"en":    "I am not confident enough in this answer, so I will not guess. Narrow the question by class or ask for a different metric.",
		"ur":    "اس جواب پر میرے پاس کافی یقین نہیں، اس لیے میں اندازہ نہیں لگاؤں گا۔ سوال کو کلاس تک محدود کریں یا دوسرا میٹرک پوچھیں۔",
		"roman": "Is jawab par mere paas kafi yaqeen nahi, is liye main andaza nahi lagaon ga. Sawal ko class tak mehdood karein.",
		"hi":    "इस उत्तर पर मुझे पर्याप्त भरोसा नहीं है, इसलिए मैं अनुमान नहीं लगाऊँगा। प्रश्न को कक्षा तक सीमित करें।",
	},
	"fee_total": {
		"en":    "Total unpaid fees: %s from %d student(s).",
		"ur":    "کل واجب الادا فیس: %s، %d طالب علموں سے۔",
		"roman": "Total unpaid fees: %s, %d students se.",
		"hi":    "कुल बकाया फीस: %s, %d छात्रों से।",
	},
	"fee_class": {
		"en":    "Unpaid fees in %s: %s from %d student(s).",
		"ur":    "%s میں واجب الادا فیس: %s، %d طالب علموں سے۔",
		"roman": "%s mein unpaid fees: %s, %d students se.",
		"hi":    "%s में बकाया फीस: %s, %d छात्रों से।",
	},
	"fee_none": {
		"en":    "I found no student with unpaid dues in the records I can see.",
		"ur":    "میرے دیکھے ہوئے ریکارڈز میں کسی طالب علم کی واجب الادا فیس نہیں ملی۔",
		"roman": "Mere dekhe hue records mein kisi student ke unpaid dues nahi mile.",
		"hi":    "मेरे देखे हुए रिकॉर्ड में किसी छात्र की बकाया फीस नहीं मिली।",
	},
	"attendance_title": {
		"en":    "Attendance this month, lowest first (%d student(s)):",
		"ur":    "اس ماہ حاضری، سب سے کم پہلے (%d طالب علم):",
		"roman": "Is mah attendance, sab se kam pehle (%d students):",
		"hi":    "इस माह उपस्थिति, सबसे कम पहले (%d छात्र):",
	},
	"attendance_none": {
		"en":    "I found no attendance records for this month in the records I can see.",
		"ur":    "میرے دیکھے ہوئے ریکارڈز میں اس ماہ حاضری کا کوئی ریکارڈ نہیں ملا۔",
		"roman": "Mere dekhe hue records mein is mah attendance ka koi record nahi mila.",
		"hi":    "मेरे देखे हुए रिकॉर्ड में इस माह उपस्थिति का कोई रिकॉर्ड नहीं मिला।",
	},
	"student_title": {
		"en":    "Student record(s) matching that name:",
		"ur":    "اس نام سے ملنے والے طالب علم کا ریکارڈ:",
		"roman": "Is naam se milne wale student ka record:",
		"hi":    "उस नाम से मिले छात्र का रिकॉर्ड:",
	},
	"student_none": {
		"en":    "No student matched that name in the records I can see.",
		"ur":    "میرے دیکھے ہوئے ریکارڈز میں اس نام کا کوئی طالب علم نہیں ملا۔",
		"roman": "Mere dekhe hue records mein is naam ka koi student nahi mila.",
		"hi":    "मेरे देखे हुए रिकॉर्ड में उस नाम का कोई छात्र नहीं मिला।",
	},
	"admissions_title": {
		"en":    "Admission pipeline: %d enquiries across %d stage(s).",
		"ur":    "داخلہ پائپ لائن: %d درخواستیں، %d مراحل میں۔",
		"roman": "Admission pipeline: %d enquiries, %d stages mein.",
		"hi":    "प्रवेश पाइपलाइन: %d पूछताछ, %d चरणों में।",
	},
	"admissions_none": {
		"en":    "I found no admission enquiries in the records I can see.",
		"ur":    "میرے دیکھے ہوئے ریکارڈز میں داخلے کی کوئی درخواست نہیں ملی۔",
		"roman": "Mere dekhe hue records mein admission ki koi enquiry nahi mili.",
		"hi":    "मेरे देखे हुए रिकॉर्ड में प्रवेश की कोई पूछताछ नहीं मिली।",
	},
	"truncated": {
		"en":    " Showing the first %d records.",
		"ur":    " پہلے %d ریکارڈ دکھائے جا رہے ہیں۔",
		"roman": " Pehle %d records dikhaye ja rahe hain.",
		"hi":    " पहले %d रिकॉर्ड दिखाए जा रहे हैं।",
	},
	"plan_title": {
		"en":    "Send fee reminders",
		"ur":    "فیس یاد دہانی بھیجیں",
		"roman": "Fees reminder bhejein",
		"hi":    "फीस अनुस्मारक भेजें",
	},
	"plan_summary": {
		"en":    "%d guardian(s) will get a fee reminder for %s. Nothing is queued until you approve.",
		"ur":    "%d سرپرستوں کو %s کے لیے فیس یاد دہانی جائے گی۔ آپ کی منظوری سے پہلے کچھ قطار میں نہیں لگتا۔",
		"roman": "%d guardians ko %s ke liye fee reminder jayega. Aap ki manzoori se pehle kuch queue nahi hota.",
		"hi":    "%d अभिभावकों को %s के लिए फीस अनुस्मारक जाएगा। आपकी स्वीकृति से पहले कुछ कतार में नहीं लगता।",
	},
	"plan_prepared": {
		"en":    "I prepared this plan. Nothing is sent or queued until you approve it.",
		"ur":    "میں نے یہ منصوبہ تیار کیا ہے۔ آپ کی منظوری سے پہلے کچھ نہیں بھیجا یا قطار میں نہیں لگایا جاتا۔",
		"roman": "Main ne ye plan tayyar kiya hai. Aap ki manzoori se pehle kuch send ya queue nahi hota.",
		"hi":    "मैंने यह योजना तैयार की है। आपकी स्वीकृति से पहले कुछ भेजा या कतार में नहीं लगाया जाता।",
	},
	"plan_none": {
		"en":    "No student has unpaid dues in the records I can see, so there is nothing to remind.",
		"ur":    "میرے دیکھے ہوئے ریکارڈز میں کسی طالب علم کی واجب الادا فیس نہیں، اس لیے یاد دہانی کے لیے کچھ نہیں۔",
		"roman": "Mere dekhe hue records mein kisi student ke unpaid dues nahi, is liye reminder ke liye kuch nahi.",
		"hi":    "मेरे देखे हुए रिकॉर्ड में किसी छात्र की बकाया फीस नहीं है, इसलिए अनुस्मारक के लिए कुछ नहीं।",
	},
}

var tableHeaders = map[string]map[string]string{
	"student":    {"en": "Student", "ur": "طالب علم", "roman": "Student", "hi": "छात्र"},
	"class":      {"en": "Class", "ur": "کلاس", "roman": "Class", "hi": "कक्षा"},
	"due":        {"en": "Due", "ur": "باقی", "roman": "Baqi", "hi": "बकाया"},
	"attendance": {"en": "Attendance", "ur": "حاضری", "roman": "Hazri", "hi": "उपस्थिति"},
	"admission":  {"en": "Admission no.", "ur": "داخلہ نمبر", "roman": "Admission no.", "hi": "प्रवेश संख्या"},
	"status":     {"en": "Status", "ur": "حالت", "roman": "Status", "hi": "स्थिति"},
	"stage":      {"en": "Stage", "ur": "مرحلہ", "roman": "Stage", "hi": "चरण"},
	"count":      {"en": "Enquiries", "ur": "درخواستیں", "roman": "Enquiries", "hi": "पूछताछ"},
}

func langKey(language string) string {
	if _, ok := phrases["abstain_unknown"][language]; ok {
		return language
	}
	return "en"
}

func phrase(language, key string) string {
	table := phrases[key]
	if table == nil {
		return key
	}
	if value := table[langKey(language)]; value != "" {
		return value
	}
	return table["en"]
}

func header(language, key string) string {
	table := tableHeaders[key]
	if table == nil {
		return key
	}
	if value := table[langKey(language)]; value != "" {
		return value
	}
	return table["en"]
}

func refusalReason(err error) string {
	switch {
	case errors.Is(err, aiplan.ErrPermission):
		return "permission_denied"
	case errors.Is(err, aiplan.ErrOutOfScope), errors.Is(err, aiplan.ErrMissingTenant):
		return "out_of_scope"
	case errors.Is(err, aiplan.ErrSuspiciousValue):
		return "suspicious_value"
	case errors.Is(err, aiplan.ErrUnknownMetric):
		return "not_in_dictionary"
	default:
		return "invalid_plan"
	}
}

var (
	scrubCNIC  = regexp.MustCompile(`\b\d{5}-\d{7}-\d\b`)
	scrubPhone = regexp.MustCompile(`(?:\+92|0)\d{2,3}[\s-]?\d{7,8}`)
	scrubEmail = regexp.MustCompile(`[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}`)
)

// scrubQuestion removes personal data before any model adapter call. The
// removed values are never returned or logged.
func scrubQuestion(question string) string {
	out := scrubCNIC.ReplaceAllString(question, "[CNIC]")
	out = scrubEmail.ReplaceAllString(out, "[EMAIL]")
	out = scrubPhone.ReplaceAllString(out, "[PHONE]")
	return out
}

func buildRulesAnswer(language string, res semantic.Result) (string, *Table) {
	switch res.Metric {
	case semantic.MetricFeeDues:
		if res.RowCount == 0 {
			return phrase(language, "fee_none"), nil
		}
		var text string
		if class := strings.TrimSpace(res.Filters["class"]); class != "" {
			text = fmt.Sprintf(phrase(language, "fee_class"), class, fmtMinor(res.TotalDueMinor), res.RowCount)
		} else {
			text = fmt.Sprintf(phrase(language, "fee_total"), fmtMinor(res.TotalDueMinor), res.RowCount)
		}
		if res.Truncated {
			text += fmt.Sprintf(phrase(language, "truncated"), res.RowCount)
		}
		rows := make([][]string, 0, len(res.Rows))
		for _, row := range res.Rows {
			name := row.Name
			if language == "ur" && row.NameUrdu != "" {
				name = row.NameUrdu
			}
			rows = append(rows, []string{name, row.Class, fmtMinor(row.DueMinor)})
		}
		return text, &Table{
			Columns: []string{header(language, "student"), header(language, "class"), header(language, "due")},
			Rows:    rows, Truncated: res.Truncated,
		}
	case semantic.MetricAttendance:
		if res.RowCount == 0 {
			return phrase(language, "attendance_none"), nil
		}
		text := fmt.Sprintf(phrase(language, "attendance_title"), res.RowCount)
		rows := make([][]string, 0, len(res.Rows))
		for _, row := range res.Rows {
			name := row.Name
			if language == "ur" && row.NameUrdu != "" {
				name = row.NameUrdu
			}
			rows = append(rows, []string{name, row.Class, fmt.Sprintf("%d%%", row.AttendancePct)})
		}
		return text, &Table{
			Columns: []string{header(language, "student"), header(language, "class"), header(language, "attendance")},
			Rows:    rows, Truncated: res.Truncated,
		}
	case semantic.MetricStudentProfile:
		if res.RowCount == 0 {
			return phrase(language, "student_none"), nil
		}
		rows := make([][]string, 0, len(res.Rows))
		for _, row := range res.Rows {
			name := row.Name
			if language == "ur" && row.NameUrdu != "" {
				name = row.NameUrdu
			}
			attendance := "—"
			if row.Sessions > 0 {
				attendance = fmt.Sprintf("%d%%", row.AttendancePct)
			}
			rows = append(rows, []string{name, row.Class, row.AdmissionNumber, fmtMinor(row.DueMinor), attendance})
		}
		return phrase(language, "student_title"), &Table{
			Columns: []string{
				header(language, "student"), header(language, "class"), header(language, "admission"),
				header(language, "due"), header(language, "attendance"),
			},
			Rows: rows,
		}
	case semantic.MetricAdmissions:
		if res.RowCount == 0 {
			return phrase(language, "admissions_none"), nil
		}
		total := 0
		rows := make([][]string, 0, len(res.Rows))
		for _, row := range res.Rows {
			total += row.Count
			rows = append(rows, []string{row.Stage, fmt.Sprintf("%d", row.Count)})
		}
		return fmt.Sprintf(phrase(language, "admissions_title"), total, res.RowCount), &Table{
			Columns: []string{header(language, "stage"), header(language, "count")},
			Rows:    rows,
		}
	}
	return phrase(language, "abstain_unknown"), nil
}

func sourcesFor(res semantic.Result) []Source {
	out := make([]Source, 0, len(res.Tables)+2)
	out = append(out, Source{Kind: "metric", Ref: res.Metric})
	for _, table := range res.Tables {
		out = append(out, Source{Kind: "table", Ref: table})
	}
	out = append(out, Source{Kind: "scope", Ref: "tenant, branch and role limits injected by server"})
	return out
}

func factsFor(res semantic.Result) []string {
	return []string{
		fmt.Sprintf("metric=%s", res.Metric),
		fmt.Sprintf("rows=%d", res.RowCount),
		fmt.Sprintf("totalDueMinor=%d", res.TotalDueMinor),
		fmt.Sprintf("tables=%s", strings.Join(res.Tables, ",")),
	}
}
