package academics

import (
	"encoding/json"
	"net/http"
	"os"
	"testing"
)

// TestReportCardParityFixture pins the same server fixture that the mobile and
// PDF tests read, so totals, grades and ranks cannot drift across surfaces.
func TestReportCardParityFixture(t *testing.T) {
	raw, err := os.ReadFile("testdata/report_card_parity.json")
	if err != nil {
		t.Fatalf("read fixture: %v", err)
	}
	var fixture struct {
		Batch    json.RawMessage `json:"batch"`
		Expected map[string]struct {
			StudentName    string  `json:"studentName"`
			TotalMarksX100 float64 `json:"totalMarksX100"`
			MaxMarksX100   float64 `json:"maxMarksX100"`
			PercentageX100 float64 `json:"percentageX100"`
			Grade          string  `json:"grade"`
			GpaX100        float64 `json:"gpaX100"`
			Rank           float64 `json:"rank"`
		} `json:"expected"`
	}
	if err := json.Unmarshal(raw, &fixture); err != nil {
		t.Fatalf("decode fixture: %v", err)
	}
	store := NewMemoryStore()
	teacher := principal(testTenant, "teacher-1", []string{testBranch}, ActionRead, ActionWrite)
	h := handlerFor(t, teacher, store)
	code, batch := call(t, h, http.MethodPost, "/v1/academics/report-cards/generate", string(fixture.Batch))
	if code != http.StatusCreated {
		t.Fatalf("generate status %d: %v", code, batch)
	}
	items, _ := batch["items"].([]any)
	if len(items) != len(fixture.Expected) {
		t.Fatalf("generated %d cards, want %d", len(items), len(fixture.Expected))
	}
	for _, rawItem := range items {
		card := rawItem.(map[string]any)
		id := card["studentId"].(string)
		want, ok := fixture.Expected[id]
		if !ok {
			t.Fatalf("unexpected student %s", id)
		}
		if card["studentName"] != want.StudentName ||
			card["totalMarksX100"].(float64) != want.TotalMarksX100 ||
			card["maxMarksX100"].(float64) != want.MaxMarksX100 ||
			card["percentageX100"].(float64) != want.PercentageX100 ||
			card["grade"] != want.Grade ||
			card["gpaX100"].(float64) != want.GpaX100 ||
			card["rank"].(float64) != want.Rank {
			t.Fatalf("card %s = %v, want %+v", id, card, want)
		}
	}
}
