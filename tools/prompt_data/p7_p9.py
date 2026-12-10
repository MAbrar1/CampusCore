from prompt_data.p3_p6 import add, P
def fam(i, title, feats, mod, deps, screen, extra=None, accept=None):
    steps = ["Read the module acceptance pack for module %s and the catalogue rows for the listed features." % mod,
             "Server: tables with tenant and branch keys, RLS, permission checks, audit events. Reuse existing packages; do not create new infrastructure."] + (extra or []) + \
            ["Client: list, detail and form screens using the pattern in the UI blueprint; all six states; English and Urdu strings.",
             "Mark offline behaviour per the catalogue tier; sensitive classes use append-only or review conflict handling."]
    add(i, title, "Deliver only the listed features, end to end, at their catalogue tier.", deps, feats,
        ["docs/spec/FEATURE_CATALOGUE.csv (rows listed)", "docs/spec/MODULE_ACCEPTANCE_PACKS.md (module %s)" % mod, screen],
        ["server/internal/%s/**" % title.split()[0].lower(), "apps/campuscore/lib/features/%s/**" % title.split()[0].lower()],
        steps, accept or ["Every listed feature meets docs/engineering/DEFINITION_OF_DONE.md", "Module %s acceptance scenarios pass" % mod],
        ["Tests for each acceptance scenario that applies", "RLS and permission tests", "Offline replay test for T1 features"])
fam("G-01","Admissions pipeline",["A-01","A-02","A-03","A-04","A-05"],"A","R-01","docs/design/UI_UX_BLUEPRINT.md (list, board, form patterns)")
fam("G-02","Admissions rules and fraud screening",["A-06","A-07","A-08","A-11"],"A","G-01","docs/design/UI_UX_BLUEPRINT.md")
fam("G-03","Academics diary exams and report cards",["E-01","E-03","E-04"],"E","R-05","docs/design/UI_UX_BLUEPRINT.md",["Totals, grades and ranks must be identical on desktop, mobile and PDF."])
fam("G-04","Timetable and academic calendar",["E-05","E-07","E-08"],"E","G-03","docs/design/UI_UX_BLUEPRINT.md",["Reject double-booked teacher, room or class before publish."])
fam("G-05","Exam operations and integrity",["E-10","E-11","E-14","E-15","E-31","X-05","X-06"],"E","G-03","docs/design/UI_UX_BLUEPRINT.md",["Paper vault access is logged and time-boxed."])
fam("G-06","Quran and Hifz progress",["F-01","F-02","F-03","F-05"],"F","R-01","docs/design/UI_UX_BLUEPRINT.md",["Arabic text must keep diacritics when printed or exported."])
fam("G-07","Staff records and leave",["J-01","J-02","J-07"],"J","D-05","docs/design/UI_UX_BLUEPRINT.md")
fam("G-08","Workload and substitution",["J-04","J-05","J-08"],"J","G-07,G-04","docs/design/UI_UX_BLUEPRINT.md")
fam("G-09","Payroll core",["K-01","K-02","K-03","K-04"],"K","G-07,M-01","docs/design/UI_UX_BLUEPRINT.md",["Payroll runs are append-only; corrections are off-cycle entries (K-13)."])
fam("G-10","Transport routes and boarding",["L-01","L-02","L-03"],"L","R-01","docs/design/UI_UX_BLUEPRINT.md")
fam("G-11","Stores uniform and canteen",["M-01","M-02","M-05","M-06"],"M","M-01","docs/design/UI_UX_BLUEPRINT.md",["Canteen wallet balance is ledger-derived."])
fam("G-12","Library and visitors",["N-01","N-02"],"N","R-01","docs/design/UI_UX_BLUEPRINT.md")
fam("G-13","Safety and wellbeing cases",["N-03","N-04","N-05","N-06"],"N","D-05","docs/design/UI_UX_BLUEPRINT.md",["Restricted class: purpose-bound permission, access logged, minimal notification text."])
fam("G-14","Consent and data-subject requests",["O-05","O-06","O-08","O-04"],"O","D-05","docs/design/UI_UX_BLUEPRINT.md",["Consent is append-only; withdrawal is a new record."])
fam("G-15","Principal and owner dashboards",["P-01","P-03","P-06","P-07"],"P","R-05,M-06","design/prototype/index.html (#dashboard)")
fam("G-16","Public website and result lookup",["Q-01","Q-02","Q-03","Q-04"],"Q","R-01","docs/design/UI_UX_BLUEPRINT.md",["No operational login on the public site; result lookup needs a token and rate limit."])
fam("G-17","AI gateway safeguards",["R-01","R-02","R-03"],"R","D-05","docs/design/UI_UX_BLUEPRINT.md",["Every AI output is a draft in a review queue; log usage and budget; strip PII by default."])
fam("G-18","Lifecycle graduation and retention",["U-01","U-02","U-08"],"U","R-01","docs/design/UI_UX_BLUEPRINT.md",["Purge needs a scheduled date, an export offer and an audit event."])
fam("G-19","Cost and usage center",["CU-01","CU-02","CU-05"],"CU","C-05","design/prototype/index.html (#console)",["Tenant admins never see other tenants or platform margin."])
fam("G-20","Multi-branch operations",["MB-01","MB-03","MB-05","MB-07"],"MB","C-03,M-01","design/prototype/index.html (#tenant)")
fam("G-21","Hostel basics",["Y-01","Y-02","Y-03"],"Y","R-01","docs/design/UI_UX_BLUEPRINT.md")
fam("G-22","Go-live readiness and parallel run",["Z-02","Z-03","Z-01"],"Z","R-02","docs/design/UI_UX_BLUEPRINT.md",["Readiness gates block go-live until each is green or waived with a reason."])
add("H-01","Threat-model walkthrough","Test each row of the threat model with a real attempt, not a read-through.","C-07",["AB-07","AB-05"],["docs/architecture/THREAT_MODEL.md"],["tests/security/**","docs/architecture/THREAT_MODEL.md"],
 ["For each threat write one automated abuse test.","Mark rows VERIFIED only when the test runs in CI.","List threats without a test."],["Every VERIFIED row cites a test","Gaps are listed, not hidden"],["Security test suite"])
add("H-02","Backup and restore drill","Prove disaster recovery works from nothing.","S-06",["W-04","S-04"],["docs/engineering/VERIFICATION.md"],["docs/engineering/DR_RUNBOOK.md","tests/dr/**"],
 ["Restore the platform and one tenant to a clean environment.","Measure time and data loss.","Write the runbook from what actually happened."],["Restore succeeds and numbers recorded"],["Scripted drill"])
add("H-03","Observability and PII filter","Make production visible without leaking children's data.","D-04",["S-22","AB-02"],["server/internal/httpx"],["server/internal/obs/**"],
 ["Structured logs, traces and metrics with a field allow-list.","Fail tests if PII-like fields appear in log output.","Dashboards for sync lag, queue age, lease expiries."],["PII test passes","Allow-list enforced"],["Log scrubbing tests"])
add("H-04","Accessibility audit","Check every shipped screen against WCAG 2.2 AA.","F-04",["AA-05"],["docs/design/DESIGN_SYSTEM.md"],["docs/engineering/A11Y_REPORT.md"],
 ["Keyboard path, focus order, labels, 200 percent text, RTL order, contrast.","Fix failures; list what remains with severity."],["No open critical issues"],["Automated checks plus a manual checklist"])
add("H-05","Performance and low-end devices","Keep the app fast on a 4 GB Windows PC and a low-end phone.","R-03",["AA-07"],["docs/spec/PRODUCT_SPEC.md"],["tests/perf/**","docs/engineering/PERF_BUDGET.md"],
 ["Set budgets: cold start, student search, register open, receipt time.","Measure on the reference devices and record.","Fix the worst three."],["Budgets met or an owner and date recorded"],["Benchmark scripts"])
add("H-06","Release candidate","Cut a signed release candidate and run the go-live checklist.","H-01,H-02,H-03,H-04,H-05,F-06",["SA-06","Z-02"],["docs/engineering/DEFINITION_OF_DONE.md","docs/engineering/VERIFICATION.md"],["docs/engineering/RELEASE_NOTES.md"],
 ["Re-run every gate.","Update VERIFICATION.md with fresh labels.","Tag and sign; stage to the pilot ring only."],["All gates green","Known gaps listed in the notes"],["Full make verify"])

# ---- v9 additions: cashier, quick counter, private vault, AI copilot, owner finance, app craft
add("M-07","Cashier day close and one-click handover","One tap closes the collector's day into exactly one slip; a different person receives it.","M-06",["CD-01","CD-02","CD-03","CD-04","CD-05","CD-07","CD-08"],
 ["docs/architecture/CASHIER_HANDOVER.md","database/tenant/002_cashier_and_private_vault.sql","server/internal/handover","design/prototype/index.html (#cashier, #handover)"],
 ["server/internal/handover/store*.go","server/internal/handover/http*.go","apps/campuscore/lib/features/cashier/**"],
 ["Persist cash days, expenses, decisions, slips and receipts through the existing migration; do not change its constraints.","Expose close, receive and expense commands with idempotency keys; permissions cash.close and cash.receive.","Build the collector desk and handover inbox from the prototype with all six states; Urdu strings; offline queue for expense and close."],
 ["Expected hand-over equals float plus cash minus counted expenses to the paisa","Double tap or offline retry creates one slip","Closer cannot receive; difference needs a reason","Nothing can be added after close"],["Go and SQL integration tests; offline replay test for close"])
add("M-08","Quick collect counter and void approvals","Collect in under ten seconds from the keyboard; never delete a receipt, request and approve a void.","M-05",["C-34","C-35"],
 ["design/prototype/index.html (#fees)","docs/spec/MODULE_ACCEPTANCE_PACKS.md (module C)"],["apps/campuscore/lib/features/fees/quick/**","server/internal/fees/void*.go"],
 ["Quick counter: search, suggested amount chips, method, tendered cash and change, split payment, print.","Void flow: request with reason, approver decision, reversal entry, full trail and report.","Policy flag restricts approval to Owner or Super Admin."],
 ["Counter flow measured under ten seconds in a usability test","Void creates a mirrored entry, never an edit","Many voids by one user raise a flag"],["Widget tests, ledger tests, keyboard-only test"])
add("D-07","Private finance vault","Owner-only encrypted space for personal money with no school or platform access.","D-02",["PF-01","PF-02","PF-03","PF-04"],
 ["docs/architecture/PRIVATE_FINANCE.md","database/tenant/002_cashier_and_private_vault.sql","database/tests/cashier_vault_tests.sql"],["packages/private_vault/**","apps/campuscore/lib/features/private_finance/**","server/internal/vault/**"],
 ["Client-side encryption with a user secret and recovery code; store only ciphertext, nonce and key version.","Lock screen with biometric or PIN, auto-lock, wrong-PIN back-off.","Accounts, income and expense entry offline with sync of ciphertext; no server-side totals."],
 ["Tenant admin and Super Admin cannot read any vault row","Support bundle and tenant export contain no vault data","Without key and recovery code data stays unreadable"],["Existing SQL tests plus export and support-bundle exclusion tests; crypto round-trip tests"])
add("G-23","AI copilot, governed planner and action agent","Answer from records in plain language and prepare actions, without model access to tables.","D-02",["R-11","R-12","R-13","R-14","R-25"],
 ["docs/architecture/AI_COPILOT.md","server/internal/aiplan","docs/spec/MODULE_ACCEPTANCE_PACKS.md (module R)","design/prototype/index.html (#copilot)"],["server/internal/aigateway/**","server/internal/semantic/**","apps/campuscore/lib/features/copilot/**"],
 ["Gateway with provider adapter interface, budget, redaction and kill switch.","Semantic layer over the metric dictionary using aiplan.Validate before any query.","Chat UI, plan card, approve or reject; MayExecute before any action; fallback ladder badge."],
 ["Out-of-scope question refused and audited","Instruction inside a record cannot widen scope","Agent never posts money, marks or roles","Everything works with AI off"],["Extend aiplan injection corpus; permission matrix tests; golden question set"])
add("G-24","Owner private finance features","Budgets, bills, owner draws, loans, goals, forecast, statements and the private assistant.","D-07",["PF-05","PF-06","PF-07","PF-08","PF-09","PF-10","PF-11","PF-12","PF-13","PF-14"],
 ["docs/architecture/PRIVATE_FINANCE.md","docs/spec/MODULE_ACCEPTANCE_PACKS.md (module PF)","design/prototype/index.html (#finance)"],["apps/campuscore/lib/features/private_finance/**","server/internal/ownerdraw/**"],
 ["Owner draw posts one school ledger entry and one vault entry with a second approver.","Private assistant runs on-device or consented provider and logs only a count.","Statements and exports stay inside the vault and are password protected."],
 ["School side exposes no private detail","Assistant answers cite the owner's entries","Exports never include vault data"],["Owner draw integration test; privacy leak tests"])
add("G-25","App craft and distribution","Signed installers, clean uninstall, deep links, biometrics, performance budgets and store readiness.","R-03",["AP-01","AP-02","AP-03","AP-04","AP-05","AP-06","AP-07","AP-08","AP-09","AP-10","AP-11"],
 ["docs/spec/APP_PILLARS_COVERAGE.md","docs/spec/MODULE_ACCEPTANCE_PACKS.md (module AP)"],["infra/release/**","apps/campuscore/lib/platform/**","docs/engineering/PERF_BUDGET.md"],
 ["Build pipeline that refuses unsigned artefacts; MSIX and notarised macOS outputs.","Uninstall, deep link, About, crash-report consent and settings profile.","Performance budgets enforced in CI on a 2 GB Android profile and an older PC."],
 ["Unsigned build fails the pipeline","Uninstall leaves nothing when data removal is chosen","Budget regressions fail the build"],["Pipeline dry run; install and uninstall test on clean VMs"])
