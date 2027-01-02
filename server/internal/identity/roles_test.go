package identity

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// docPath locates the architecture document. It honours CAMPUSCORE_REPO_ROOT (set when
// the tests run from a mounted module directory) and otherwise walks up from the package.
func docPath(t *testing.T, rel string) string {
	t.Helper()
	candidates := []string{}
	if root := os.Getenv("CAMPUSCORE_REPO_ROOT"); root != "" {
		candidates = append(candidates, filepath.Join(root, "docs", "architecture", rel))
	}
	dir, err := os.Getwd()
	if err == nil {
		for i := 0; i < 6; i++ {
			candidates = append(candidates, filepath.Join(dir, "docs", "architecture", rel))
			parent := filepath.Dir(dir)
			if parent == dir {
				break
			}
			dir = parent
		}
	}
	for _, path := range candidates {
		if _, err := os.Stat(path); err == nil {
			return path
		}
	}
	t.Skipf("architecture documents are not in this build context; set CAMPUSCORE_REPO_ROOT (first tried %v)", candidates[:1])
	return ""
}

func readDoc(t *testing.T, name string) string {
	t.Helper()
	raw, err := os.ReadFile(docPath(t, name))
	if err != nil {
		t.Fatalf("read %s: %v", name, err)
	}
	return string(raw)
}

func section(t *testing.T, doc, heading string) []string {
	t.Helper()
	idx := strings.Index(doc, heading)
	if idx < 0 {
		t.Fatalf("section %q missing", heading)
	}
	rest := doc[idx+len(heading):]
	if next := strings.Index(rest, "\n## "); next >= 0 {
		rest = rest[:next]
	}
	return strings.Split(rest, "\n")
}

// TestRoleTableMatches the architecture table: every documented tenant role must be known
// and no invented role may sit in the map.
func TestRoleTableMatches(t *testing.T) {
	doc := readDoc(t, "ROLES_AND_PERMISSIONS.md")
	lines := section(t, doc, "## Tenant system roles (19)")

	documented := map[string]bool{}
	for _, line := range lines {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "|") {
			continue
		}
		cell := strings.TrimSpace(strings.Split(line, "|")[1])
		if cell == "" || cell == "Role" || strings.HasPrefix(cell, "---") {
			continue
		}
		// One cell may list several roles, e.g. "principal, vice_principal".
		for _, raw := range strings.Split(cell, ",") {
			if role := strings.TrimSpace(raw); role != "" {
				documented[role] = true
			}
		}
	}
	if len(documented) != 19 {
		t.Fatalf("parsed %d tenant roles, want 19: %v", len(documented), documented)
	}

	for role := range documented {
		if _, ok := TenantRolePermissions[role]; !ok {
			t.Errorf("documented role %q is not seeded", role)
		}
	}
	for role := range TenantRolePermissions {
		if !documented[role] {
			t.Errorf("seeded role %q is not in the architecture document", role)
		}
	}
}

// TestCashPermissionDefaults asserts the documented default holders really hold the
// permission, so a free trial cannot collect cash without the cashier role.
func TestCashPermissionDefaults(t *testing.T) {
	doc := readDoc(t, "ROLES_AND_PERMISSIONS.md")
	lines := section(t, doc, "## Cash and owner-finance permissions (v9)")

	checked := 0
	for _, line := range lines {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "|") {
			continue
		}
		cells := strings.Split(line, "|")
		if len(cells) < 4 {
			continue
		}
		perm := strings.Trim(strings.TrimSpace(cells[1]), "`,")
		holders := strings.TrimSpace(cells[3])
		if perm == "" || perm == "Permission" || strings.HasPrefix(perm, "---") {
			continue
		}
		// "owner_draw.read, owner_draw.post" documents two codes in one cell.
		for _, code := range strings.Split(perm, ",") {
			code = strings.Trim(strings.TrimSpace(code), "`")
			if code == "" {
				continue
			}
			for _, holder := range strings.Split(holders, ",") {
				role := strings.Trim(strings.TrimSpace(holder), "`")
				if role == "" || strings.Contains(role, " ") {
					// Prose such as "tenant owner" is not a role code.
					continue
				}
				checked++
				if !holds(TenantPermissionsFor([]string{role}), code) {
					t.Errorf("role %q does not hold documented permission %q", role, code)
				}
			}
		}
	}
	if checked == 0 {
		t.Fatal("no cash permission defaults parsed; the document shape changed")
	}
}

// TestStudentPermissionDefaults asserts that the documented student roles really
// hold the read and write codes the API and the app shell use.
func TestStudentPermissionDefaults(t *testing.T) {
	doc := readDoc(t, "ROLES_AND_PERMISSIONS.md")
	lines := section(t, doc, "## Student record permissions")

	checked := 0
	for _, line := range lines {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "|") {
			continue
		}
		cells := strings.Split(line, "|")
		if len(cells) < 4 {
			continue
		}
		perm := strings.Trim(strings.TrimSpace(cells[1]), "`,")
		holders := strings.TrimSpace(cells[3])
		if perm == "" || perm == "Permission" || strings.HasPrefix(perm, "---") {
			continue
		}
		for _, holder := range strings.Split(holders, ",") {
			role := strings.Trim(strings.TrimSpace(holder), "`")
			if role == "" {
				continue
			}
			checked++
			if !holds(TenantPermissionsFor([]string{role}), perm) {
				t.Errorf("role %q does not hold documented permission %q", role, perm)
			}
		}
	}
	if checked == 0 {
		t.Fatal("no student permission defaults parsed; the document shape changed")
	}
}

// TestNoticePermissionDefaults asserts that the documented notice roles hold
// the read and write codes the HTTP routes check.
func TestNoticePermissionDefaults(t *testing.T) {
	doc := readDoc(t, "ROLES_AND_PERMISSIONS.md")
	lines := section(t, doc, "## Notice permissions")

	checked := 0
	for _, line := range lines {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "|") {
			continue
		}
		cells := strings.Split(line, "|")
		if len(cells) < 4 {
			continue
		}
		perm := strings.Trim(strings.TrimSpace(cells[1]), "`")
		holders := strings.TrimSpace(cells[3])
		if perm == "" || perm == "Permission" || strings.HasPrefix(perm, "---") {
			continue
		}
		for _, holder := range strings.Split(holders, ",") {
			role := strings.Trim(strings.TrimSpace(holder), "`")
			if role == "" {
				continue
			}
			checked++
			if !holds(TenantPermissionsFor([]string{role}), perm) {
				t.Errorf("role %q does not hold documented permission %q", role, perm)
			}
		}
	}
	if checked == 0 {
		t.Fatal("no notice permission defaults parsed; the document shape changed")
	}
}

func TestGatePermissionDefaults(t *testing.T) {
	doc := readDoc(t, "ROLES_AND_PERMISSIONS.md")
	lines := section(t, doc, "## Gate permissions")
	checked := 0
	for _, line := range lines {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "|") {
			continue
		}
		cells := strings.Split(line, "|")
		if len(cells) < 4 {
			continue
		}
		perm := strings.Trim(strings.TrimSpace(cells[1]), "`")
		holders := strings.TrimSpace(cells[3])
		if perm == "" || perm == "Permission" || strings.HasPrefix(perm, "---") {
			continue
		}
		for _, holder := range strings.Split(holders, ",") {
			role := strings.Trim(strings.TrimSpace(holder), "`")
			if role == "" {
				continue
			}
			checked++
			if !holds(TenantPermissionsFor([]string{role}), perm) {
				t.Errorf("role %q does not hold documented permission %q", role, perm)
			}
		}
	}
	if checked == 0 {
		t.Fatal("no gate permission defaults parsed; the document shape changed")
	}
	if holds(TenantPermissionsFor([]string{"teacher"}), "gate.scan") {
		t.Fatal("teacher must not hold gate.scan")
	}
}

func holds(perms []string, want string) bool {
	for _, p := range perms {
		if p == want || p == "*" {
			return true
		}
	}
	return false
}

func TestTenantPermissionsFor(t *testing.T) {
	got := TenantPermissionsFor([]string{" Fee_Cashier ", "teacher", "unknown_role"})
	want := []string{"ai.read", "ai.use", "attendance.read", "attendance.write", "cash.close", "desktop.workspace.manage", "desktop.workspace.read", "fees.defaulter.manage", "fees.defaulter.read", "fees.void.request", "fees.voucher.read", "marks.read", "marks.write", "policy.read", "stores.read", "stores.sell", "stores.wallet", "students.read"}
	if len(got) != len(want) {
		t.Fatalf("cashier: %v", got)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("cashier: %v, want %v", got, want)
		}
	}

	if perms := TenantPermissionsFor([]string{"tenant_admin"}); len(perms) != 1 || perms[0] != "*" {
		t.Fatalf("tenant admin: %v", perms)
	}

	// Duplicates across roles collapse and the order is stable.
	a := TenantPermissionsFor([]string{"principal", "accountant"})
	b := TenantPermissionsFor([]string{"accountant", "principal"})
	if len(a) != len(b) {
		t.Fatalf("order changed the set: %v %v", a, b)
	}
	for i := range a {
		if a[i] != b[i] {
			t.Fatalf("order changed the set: %v %v", a, b)
		}
	}
	if perms := TenantPermissionsFor(nil); len(perms) != 0 {
		t.Fatalf("no roles: %v", perms)
	}
	// A role that may use the gateway also opens the console that lists skills,
	// including the roles with built-in copilot skills.
	for _, role := range []string{"teacher", "accountant", "registrar", "admissions_officer", "fee_cashier"} {
		perms := TenantPermissionsFor([]string{role})
		if !holds(perms, "ai.read") || !holds(perms, "ai.use") {
			t.Fatalf("role %q must hold ai.read and ai.use", role)
		}
	}
}
