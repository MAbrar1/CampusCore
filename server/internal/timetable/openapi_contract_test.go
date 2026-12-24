package timetable

import (
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"strings"
	"testing"

	"gopkg.in/yaml.v3"
)

// TestOpenAPITimetableRequestContract checks the timetable request schemas
// against the Go request body structs decoded by the HTTP handlers.
func TestOpenAPITimetableRequestContract(t *testing.T) {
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
	requestRequired := map[string]map[string]bool{
		"TimetablePublishInput": {
			"branchId": true, "operationId": true, "periods": true, "entries": true,
		},
		"TimetableCalendarInput": {
			"branchId": true, "operationId": true, "terms": true, "events": true,
			"timings": true, "workingDays": true,
		},
		"TimetableAssessmentsInput": {"branchId": true, "operationId": true, "cycles": true},
		"TimetableClosureInput":     {"branchId": true, "operationId": true, "date": true, "reason": true},
	}
	cases := []struct {
		goType reflect.Type
		schema string
	}{
		{reflect.TypeOf(publishBody{}), "TimetablePublishInput"},
		{reflect.TypeOf(calendarBody{}), "TimetableCalendarInput"},
		{reflect.TypeOf(assessmentsBody{}), "TimetableAssessmentsInput"},
		{reflect.TypeOf(closureBody{}), "TimetableClosureInput"},
	}
	for _, tc := range cases {
		schema, ok := contractSchema(doc, tc.schema)
		if !ok {
			t.Errorf("missing component schema %s", tc.schema)
			continue
		}
		props, required := jsonContract(tc.goType)
		if override, ok := requestRequired[tc.schema]; ok {
			required = override
		}
		compareSets(t, tc.schema+" properties", schemaSet(t, schema["properties"]), props)
		compareSets(t, tc.schema+" required", schemaSet(t, schema["required"]), required)
		if allowed, ok := schema["additionalProperties"].(bool); !ok || allowed {
			t.Errorf("%s: additionalProperties must be false", tc.schema)
		}
	}

	checks := []struct {
		path, method, status, schema string
	}{
		{"/v1/timetable/publish", "post", "200", "TimetableView"},
		{"/v1/timetable/calendar", "put", "200", "TimetableCalendarView"},
		{"/v1/timetable/calendar/closures", "post", "201", "TimetableClosureResult"},
		{"/v1/timetable/assessments", "put", "200", "TimetableAssessmentView"},
	}
	for _, check := range checks {
		response := responseSchema(t, doc, check.path, check.method, check.status)
		want := "#/components/schemas/" + check.schema
		if got := response["$ref"]; got != want {
			t.Errorf("%s %s %s schema = %v, want %s", check.method, check.path, check.status, got, want)
		}
	}
	requestChecks := []struct {
		path, method, schema string
	}{
		{"/v1/timetable/publish", "post", "TimetablePublishInput"},
		{"/v1/timetable/calendar", "put", "TimetableCalendarInput"},
		{"/v1/timetable/calendar/closures", "post", "TimetableClosureInput"},
		{"/v1/timetable/assessments", "put", "TimetableAssessmentsInput"},
	}
	for _, check := range requestChecks {
		body := requestBodySchema(t, doc, check.path, check.method)
		want := "#/components/schemas/" + check.schema
		if got := body["$ref"]; got != want {
			t.Errorf("%s %s request schema = %v, want %s", check.method, check.path, got, want)
		}
	}
}

func contractSchema(doc map[string]any, name string) (map[string]any, bool) {
	components, _ := doc["components"].(map[string]any)
	schemas, _ := components["schemas"].(map[string]any)
	schema, ok := schemas[name].(map[string]any)
	return schema, ok
}

func pathNode(t *testing.T, doc map[string]any, path, method string) map[string]any {
	t.Helper()
	paths, _ := doc["paths"].(map[string]any)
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

func responseSchema(t *testing.T, doc map[string]any, path, method, status string) map[string]any {
	t.Helper()
	node := pathNode(t, doc, path, method)
	responses, _ := node["responses"].(map[string]any)
	response, _ := responses[status].(map[string]any)
	content, _ := response["content"].(map[string]any)
	media, _ := content["application/json"].(map[string]any)
	schema, _ := media["schema"].(map[string]any)
	if schema == nil {
		t.Fatalf("%s %s %s response has no JSON schema", method, path, status)
	}
	return schema
}

func requestBodySchema(t *testing.T, doc map[string]any, path, method string) map[string]any {
	t.Helper()
	node := pathNode(t, doc, path, method)
	body, _ := node["requestBody"].(map[string]any)
	content, _ := body["content"].(map[string]any)
	media, _ := content["application/json"].(map[string]any)
	schema, _ := media["schema"].(map[string]any)
	if schema == nil {
		t.Fatalf("%s %s request body has no JSON schema", method, path)
	}
	return schema
}

func jsonContract(t reflect.Type) (map[string]bool, map[string]bool) {
	props := map[string]bool{}
	required := map[string]bool{}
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
		props[name] = true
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
	return props, required
}

func schemaSet(t *testing.T, raw any) map[string]bool {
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
				t.Errorf("non-string schema entry %v", item)
				continue
			}
			out[text] = true
		}
	default:
		t.Errorf("unexpected schema set type %T", raw)
	}
	return out
}

func compareSets(t *testing.T, label string, got, want map[string]bool) {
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
