# (id, title, goal, deps, feats, read, files, steps, accept, tests)
P = []
def add(*a): P.append(a)
D = "docs/architecture/"
add("F-01","Verify the toolchain and repo health","Prove the checkout builds and every existing gate runs, before any change.","",[],["README.md","Makefile","docs/engineering/VERIFICATION.md"],["Makefile (read only)"],
 ["Run `make verify`. Record each target as pass, fail or not runnable.","If a toolchain is missing (Flutter, Go, Node, PostgreSQL), write it down; do not install silently.","Write `docs/engineering/TOOLCHAIN_REPORT.md` with versions and results."],
 ["Report lists every tool and version","No source file changed"],["None; this prompt only reports"])
add("F-02","Wire design tokens into the Flutter theme","Make ui_kit the only place colour, space and type come from.","F-01",["AA-01","AA-02"],["design/tokens.json","packages/ui_kit/lib/src/tokens.g.dart","docs/design/DESIGN_SYSTEM.md"],["packages/ui_kit/lib/src/theme.dart","packages/ui_kit/test/*"],
 ["Confirm theme.dart reads only tokens.g.dart.","Add light and dark ThemeData with text scale, 44 px minimum tap targets and focus ring from tokens.","Add a lint-style test that fails if a literal `Color(0x` appears outside tokens.g.dart."],
 ["Light and dark themes build","Contrast of primary on surface is at least 4.5:1 in both","No literal colours outside generated file"],["Widget test for both themes","Token-literal guard test"])
add("F-03","Localisation shell with Urdu right-to-left","Ship EN and UR strings and mirrored layout from the first screen.","F-02",["AA-06","S-07"],["packages/l10n/lib/l10n/app_en.arb","packages/l10n/lib/l10n/app_ur.arb","docs/design/UI_UX_BLUEPRINT.md"],["packages/l10n/**","apps/*/lib/app.dart"],
 ["Generate AppLocalizations.","Set supportedLocales en and ur; Directionality follows locale.","Use Noto Nastaliq for Urdu text with line height 2.0.","Add a CI check that every key in app_en.arb exists in app_ur.arb."],
 ["Switching to Urdu mirrors layout","No missing Urdu keys","No hard-coded user-facing string in app.dart"],["Golden or widget test for ur locale","Key parity test"])
add("F-04","Role-aware app shell and routing","Provide the sidebar, drawer and route guard that every screen plugs into.","F-02,F-03",["AA-03","AA-04","T-05"],["docs/design/UI_UX_BLUEPRINT.md","docs/architecture/ROLES_AND_PERMISSIONS.md","design/prototype/index.html"],["apps/campuscore/lib/shell/**","apps/campuscore/test/**"],
 ["Build a ShellScaffold with 264 px sidebar at 1024 px and wider, drawer below 900 px.","Add GoRouter with a guard that takes a set of permissions and shows a denied screen naming the needed role.","Show the sync status chip in the header (stub provider)."],
 ["Layout matches the prototype at 1440, 820 and 390 px","Unauthorised route shows denied state, not blank"],["Responsive widget tests at three widths","Guard test for allowed and denied"])
add("F-05","Continuous integration","Run every gate on each change with pinned tool versions.","F-01",[],["Makefile",".tool-versions"],[".github/workflows/ci.yml"],
 ["Create jobs: go, db (service PostgreSQL), design, idcard, flutter analyze and test.","Pin third-party actions by commit SHA.","Fail the build if generated files differ after regeneration."],
 ["All jobs green on a clean checkout","Generated-file drift fails CI"],["Workflow dry run with act or a pushed branch"])
add("F-06","Windows packaging skeleton","Produce a signed-installer pipeline stub for the desktop app and the Edge Node.","F-05",["DW-01","SA-06"],["docs/spec/PRODUCT_SPEC.md"],["infra/windows/**"],
 ["Add MSIX or Inno Setup script with placeholders for the signing certificate.","Add Edge Node as a Windows service definition.","Document that certificates are an open qualification item."],
 ["Unsigned test installer builds","No secret in the repo"],["Script lint only; certificate steps are ASSUMED"])
add("D-01","Apply and verify the platform schema","Make the platform control-plane schema reproducible from an empty database.","F-01",["S-01","SA-01"],["database/platform/001_platform_core.sql","database/tests/run.sh"],["database/platform/**","database/tests/**"],
 ["Create a migration runner that applies files in order and records checksums.","Run on an empty PostgreSQL and on a database already migrated; both must succeed.","Add a rollback note for each migration."],
 ["Idempotent second run","Checksum mismatch aborts"],["Run `database/tests/run.sh`"])
add("D-02","Tenant schema with row-level security","Prove one tenant can never read another's rows, even with a bug in app code.","D-01",["S-01","MB-02"],["database/tenant/001_tenant_core.sql","docs/architecture/DATA_MODEL.md"],["database/tenant/**","database/tests/tenant_platform_tests.sql"],
 ["Every table has tenant_id and, where branch scoped, branch_id in a composite key.","Enable and force RLS; the app role has no BYPASSRLS.","Add tests that set tenant A and try to read, update and insert for tenant B."],
 ["Cross-tenant read, update and insert all fail","Tests run against real PostgreSQL"],["SQL tests for each new table"])
add("D-03","Local encrypted workspace database","Create the per-device SQLCipher database and its migrations.","F-01",["OF-01","DW-02","DW-03"],["database/local/001_device_workspace.sql","docs/architecture/DATA_MODEL.md"],["packages/sync_client/lib/src/db/**"],
 ["Add Drift database with SQLCipher; key from OS secure storage, generated at first run.","Refuse to open without the key; never fall back to plaintext.","Create the workspace folder layout from the spec."],
 ["Database file is not readable without the key","Workspace layout matches the spec"],["Open with wrong key fails","Migration upgrade test"])
add("D-04","Authenticator and tenant context","Turn a bearer token into a verified principal with tenant and branch.","D-02",["AB-10","S-01"],["server/internal/httpx","docs/architecture/ROLES_AND_PERMISSIONS.md"],["server/internal/identity/**","server/cmd/api/main.go"],
 ["Define an Authenticator interface; implement OIDC JWT validation with key rotation.","Reject missing, expired and wrong-audience tokens.","Set tenant context on the database session for RLS."],
 ["Invalid tokens return 401 without detail","Tenant context reaches the database"],["Table tests for token cases","Integration test with RLS"])
add("D-05","Permission engine","Decide allow or deny from principal, action, resource, entitlement and state.","D-04",["T-05","AB-13"],["docs/architecture/ROLES_AND_PERMISSIONS.md","database/tenant/001_tenant_core.sql"],["server/internal/policy/**"],
 ["Implement `Decide(principal, action, resource, entitlements, state)` returning allow, deny and reason.","Enforce: cannot grant a permission you do not hold; plan caps permissions; tenant roles never carry platform permissions.","Add dual-control marker for high-risk actions."],
 ["Property test: no tenant role set yields a platform permission","Denials carry a reason code"],["Table and property tests; go test -race"])
add("D-06","Audit persistence","Store the audit hash chain in PostgreSQL and verify on read.","D-01",["S-02","SA-10"],["server/internal/audit","database/platform/001_platform_core.sql"],["server/internal/audit/store*.go"],
 ["Add a store that appends with the previous hash inside one transaction.","Add a verify command that walks the chain and reports the first break.","Never log payloads."],
 ["Concurrent appends keep a single chain","Tampering is detected"],["Integration test with parallel appends"])
add("C-01","Super Admin: tenant directory","List, create and view tenants; only Super Admin may create.","D-05",["SA-01","SA-07"],["design/prototype/index.html (#console)","docs/architecture/ROLES_AND_PERMISSIONS.md"],["server/internal/tenant/**","apps/super_admin/lib/features/tenants/**"],
 ["API: list, create, get. Create requires super_admin and writes an audit event.","Screen matches the prototype Tenants view with filters.","Empty, loading, error and denied states."],
 ["Only super_admin can create","Every create audited"],["API permission tests","Widget tests for states"])
add("C-02","Super Admin: Tenant Admin invitation","Create the first Tenant Admin by invitation, never by self sign-up.","C-01",["SA-01","AB-01"],["docs/architecture/ROLES_AND_PERMISSIONS.md"],["server/internal/tenant/invite*.go","apps/super_admin/lib/features/invites/**"],
 ["Single-use, expiring invite token stored hashed.","Accepting binds a user to the tenant as tenant_admin.","Revoke and resend with audit."],
 ["Token cannot be reused","Tenant roles cannot invite platform roles"],["Expiry, reuse and tampering tests"])
add("C-03","Super Admin: branch provisioning","Only Super Admin provisions branches; tenant admins can request.","C-01",["SA-02","MB-02","MB-09"],["docs/spec/PRODUCT_SPEC.md"],["server/internal/branch/**","apps/super_admin/lib/features/branches/**"],
 ["Branch belongs to one tenant; limit comes from entitlement.","Tenant admin submits a change request; super admin approves.","Approval creates the branch and an audit event."],
 ["Over-limit create returns a clear error","Request flow end to end"],["API and RLS tests"])
add("C-04","Trial control API and screen","Expose the trial state machine to Super Admin with reason and idempotency.","C-01",["TR-04","TR-05","TR-01"],["docs/architecture/TRIAL_AND_LICENSING.md","server/internal/trial","contracts/openapi.yaml","design/prototype/index.html (#tenant)"],["server/internal/trial/store*.go","server/internal/trial/http*.go","apps/super_admin/lib/features/trial/**"],
 ["Persist trial and events; every action needs actor, reason and idempotency key.","Implement PATCH /v1/platform/tenants/{id}/trial per OpenAPI.","Screen shows state, countdown, actions and audit trail as in the prototype."],
 ["Replaying a key returns the original result","Invalid transition returns 409","Dates use a clock interface"],["Reuse existing trial unit tests plus store tests"])
add("C-05","Plans and entitlements","Version entitlement snapshots and enforce caps on the server.","C-04",["SA-03","SA-22","TR-03"],["docs/architecture/TRIAL_AND_LICENSING.md"],["server/internal/entitlement/**"],
 ["Plan and trial grant both produce an entitlement snapshot with a hash.","Cap checks (students, branches, devices) run in the same transaction as the write.","Simulation endpoint shows the effect of a change without saving."],
 ["Over-cap write is refused with the cap named","Snapshot hash changes when limits change"],["Cap boundary tests"])
add("C-06","Device enrolment and lease issuance","Issue and renew signed leases for enrolled devices.","C-05",["OF-04","DW-06","TR-07"],["server/internal/lease","docs/architecture/TRIAL_AND_LICENSING.md"],["server/internal/device/**"],
 ["Enrol device with tenant and branch binding.","Issue lease with policy version, entitlement hash, epoch and max offline age.","Revoke by raising the epoch; client rejects older leases."],
 ["Cloned lease for another device is rejected","Rollback of device clock degrades to read-only"],["Use lease package tests plus API tests"])
add("C-07","Just-in-time support access","Give support scoped, time-limited access only with a tenant grant.","C-05",["SA-08","SA-09","X-03"],["docs/architecture/THREAT_MODEL.md"],["server/internal/support/**"],
 ["Tenant admin grants scope and duration; support session expires automatically.","Every read is logged to a transparency log the tenant can see.","No grant, no access."],
 ["Expired grant denies at once","Tenant sees every access"],["Expiry and scope tests"])
add("C-08","Release and update center","Stage releases by ring with a kill switch.","C-01",["SA-06","SA-05"],["design/prototype/index.html (#release)"],["server/internal/release/**","apps/super_admin/lib/features/releases/**"],
 ["Release record with channel, ring, artefact hash and signature.","Rollout percent and instant halt.","Clients fetch only signed manifests."],
 ["Unsigned manifest rejected","Halt stops new installs"],["Signature and ring tests"])
