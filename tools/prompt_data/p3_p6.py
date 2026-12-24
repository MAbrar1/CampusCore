from prompt_data.p0_p2 import add, P
add("S-01","Outbox writer","Every local write also records an idempotent operation in the same transaction.","D-03",["OF-02","DW-09"],["docs/architecture/SYNC_PROTOCOL.md","contracts/sync-operation.schema.json"],["packages/sync_client/lib/src/outbox/**"],
 ["Wrap writes so entity change and outbox row commit together.","Operation carries id, entity, base revision, payload hash and class (mergeable, append-only, review).","Assign class from the entity registry; unknown entity fails closed."],
 ["Crash between write and outbox cannot happen","Unknown entity is rejected"],["Transaction atomicity test"])
add("S-02","Push endpoint and inbox","Accept batches idempotently with per-operation results.","S-01,D-04",["OF-02"],["server/internal/syncproc","contracts/openapi.yaml"],["server/internal/sync/http*.go","server/internal/sync/store*.go"],
 ["Implement POST /v1/sync/push per OpenAPI over the syncproc core.","Persist inbox rows keyed by operation id.","Return ACCEPTED, DUPLICATE, REJECTED, CONFLICT or RETRY with a signed receipt."],
 ["Same batch twice yields DUPLICATE with one effect","Sequence gap returns RETRY"],["Replay and gap tests"])
add("S-03","Pull and cursors","Deliver changes since a cursor, scoped by tenant, branch and entitlement.","S-02",["OF-02"],["docs/architecture/SYNC_PROTOCOL.md"],["server/internal/sync/pull*.go","packages/sync_client/lib/src/pull/**"],
 ["Monotonic commit index per tenant.","Page with a bounded size; client stores the cursor transactionally.","Never send rows outside the principal's branch scope."],
 ["Resuming after a crash repeats no change","Out-of-scope rows never returned"],["Cursor and scope tests"])
add("S-04","Conflict queue and Sync centre","Show every conflict as a plain review card.","S-03",["W-03","OF-02"],["design/prototype/index.html (#sync)"],["apps/campuscore/lib/features/sync/**"],
 ["Screen with queued count, oldest age, last sync, lease state, outbox list.","Review card shows both versions and a clear choice; choice becomes a new operation.","Offline banner names what still works."],
 ["Choosing never edits history","All states reachable in tests"],["Widget tests for each state"])
add("S-05","Campus Edge Node LAN sync","Let devices sync through the branch node when the internet is down.","S-03",["OF-05","W-02"],["docs/architecture/SYNC_PROTOCOL.md","server/cmd/edge/main.go"],["server/internal/edge/**"],
 ["Edge accepts pushes, stores them durably, and relays to the cloud when possible.","Edge never invents authority: it forwards operations unchanged and signs receipts with its own key.","Degraded-mode ladder: cloud, edge, peer, local only."],
 ["Operation applied once whether it arrives via edge or cloud","Edge restart loses nothing"],["Failure-injection tests"])
add("S-06","Snapshot, backup and restore","Create verified encrypted backups and restore to a new device.","D-03,S-03",["DW-08","DW-15","S-04","W-04"],["docs/engineering/VERIFICATION.md"],["packages/sync_client/lib/src/backup/**","server/internal/backup/**"],
 ["Local nightly encrypted restore point with hash.","New-device bootstrap from snapshot plus pull.","Restore drill command that proves a backup restores."],
 ["Backup restores to identical row counts","Tampered backup is refused"],["Round-trip and tamper tests"])
add("S-07","Outage backfill mode","After a long outage, replay safely and show what was entered late.","S-04",["W-11"],["docs/architecture/SYNC_PROTOCOL.md"],["packages/sync_client/lib/src/backfill/**"],
 ["Mark operations created during an outage with a late-entry flag.","Show late entries in reports without altering their real timestamps.","Rate-limit replay to protect the server."],
 ["Late flag survives sync","Server stays within rate limit"],["Simulation test with 10k operations"])
add("M-01","Ledger store in PostgreSQL","Persist the double-entry ledger with database-enforced immutability.","D-02",["C-05"],["server/internal/ledger","database/tenant/001_tenant_core.sql"],["server/internal/ledger/pgstore*.go"],
 ["Post balanced entries in one transaction with an idempotency key.","Triggers reject UPDATE and DELETE on ledger tables.","Balance query by account and date."],
 ["Unbalanced entry fails in SQL and Go","Duplicate key returns the first result"],["SQL and Go integration tests"])
add("M-02","Fee structures and voucher generation","Generate monthly vouchers exactly, and only once.","M-01",["C-01","C-02","C-03","C-07"],["docs/spec/MODULE_ACCEPTANCE_PACKS.md (module C)"],["server/internal/fees/**"],
 ["Fee plan with heads, concessions, sibling rules, pro-rata.","Voucher run is idempotent per period and student.","All amounts are integer paisa; use the money package."],
 ["Totals equal plan to the paisa","Rerun creates no duplicates"],["Golden tests for pro-rata and concessions"])
add("M-03","Offline fee counter","Collect, allocate and print a receipt with no internet.","M-02,S-01",["C-04","C-06"],["design/prototype/index.html (#fees)"],["apps/campuscore/lib/features/fees/**"],
 ["Search student, show dues, take amount and method.","Allocate across vouchers oldest first; partial and advance supported.","Write receipt as an append-only operation with an idempotency key."],
 ["Ten syncs create one receipt","Screen has all states and works offline"],["Offline receipt test","Allocation tests"])
add("M-04","Receipt printing","Print a branded, numbered receipt on A4, A5 and thermal.","M-03",["S-06","T-02"],["docs/design/BRAND_GUIDELINES.md"],["apps/campuscore/lib/features/fees/print/**"],
 ["Use tenant identity at runtime; no hard-coded school.","Receipt number is per branch and gap-free per device block.","Urdu and English layouts."],
 ["Receipt shows tenant name and logo","Numbers never repeat across devices"],["Golden print tests"])
add("M-05","Reversals and corrections","Fix mistakes by mirrored entries with reason and approver.","M-03",["C-05"],["docs/spec/MODULE_ACCEPTANCE_PACKS.md (module C)"],["server/internal/fees/reversal*.go","apps/campuscore/lib/features/fees/reversal/**"],
 ["Reversal mirrors the original entries.","Needs reason; amounts over a policy limit need a second approver.","Original stays visible with a link."],
 ["No edit or delete path exists","Approver cannot be the cashier"],["Reversal and approval tests"])
add("M-06","Daily closing and cashier handover","Close the till with expected, counted and variance.","M-03",["C-08","C-32"],["docs/spec/MODULE_ACCEPTANCE_PACKS.md (module C)"],["server/internal/fees/close*.go","apps/campuscore/lib/features/fees/close/**"],
 ["Expected cash equals receipts in cash for the shift.","Variance needs a reason before closing.","Handover record signed by both cashiers."],
 ["Cannot close with unexplained variance","Closed day rejects back-dated receipts"],["Close and handover tests"])
add("R-01","Student 360 and families","Store students, guardians and rights once.","D-02",["B-01","B-02","B-03","B-04"],["docs/spec/MODULE_ACCEPTANCE_PACKS.md (module B)"],["server/internal/students/**","apps/campuscore/lib/features/students/**"],
 ["Student with legal, call and Urdu names; guardians with rights flags.","Class, section and roll number rules.","Identity changes go to review, never silent merge."],
 ["Legal name never overwritten","Two-device edit raises a conflict"],["Identity conflict test"])
add("R-02","Bulk import wizard","Import 2,000 students with row-level errors and safe re-runs.","R-01",["B-05","Z-01"],["docs/spec/MODULE_ACCEPTANCE_PACKS.md (module B)"],["server/internal/imports/**","apps/campuscore/lib/features/import/**"],
 ["Map columns, validate, preview, commit in chunks.","Return failures with row numbers and reasons.","Re-run is idempotent via a natural key."],
 ["5 bad rows do not block 1,995 good rows","No duplicates on re-run"],["Fixture import test"])
add("R-03","Attendance register","Mark a class in seconds, offline, with events not overwrites.","R-01,S-01",["D-01","D-02"],["design/prototype/index.html (#attendance)","docs/spec/MODULE_ACCEPTANCE_PACKS.md (module D)"],["server/internal/attendance/**","apps/campuscore/lib/features/attendance/**"],
 ["Attendance is an append-only event; the register is a derived view.","Two teachers marking one period both stay as events; latest authorised result wins in the view.","Absence alert goes out once per student per day."],
 ["No silent overwrite","Alert not repeated on retry"],["Two-device test","Alert dedupe test"])
add("R-04","Parent app home, fees and attendance","Show a guardian only their children, in English or Urdu.","R-03,M-03",["H-01","H-02","H-03","H-05"],["design/prototype/index.html (#parent, #parent-ur)"],["apps/campuscore/lib/features/parent/**"],
 ["Activation with child switcher; shared-phone profiles.","Home, fees (read and pay intent), attendance summary.","Low-data mode and offline cached view with its age."],
 ["Guardian cannot see other children","Cached data shows its age"],["Scope and offline tests"])
add("R-05","Teacher app today view and marks","Let a teacher mark attendance and enter marks on a phone.","R-03",["I-01","I-02","E-02"],["design/prototype/index.html (#teacher)"],["apps/campuscore/lib/features/teacher/**"],
 ["Today view with next class and tasks.","Marks entry with revision and mandatory reason after publish.","Works offline."],
 ["Marks changes after publish create a revision","Offline entry syncs without loss"],["Revision test"])
add("R-06","Notices and notification ladder","Reach guardians cheaply and in order of cost.","R-04",["G-01","G-02","G-03"],["docs/architecture/THREAT_MODEL.md"],["server/internal/notify/**"],
 ["In-app first, then push, then WhatsApp share, then SMS, each with a cost cap.","Message text is minimal; no sensitive detail in the lock screen.","Provider adapter interface with idempotency and reconciliation."],
 ["Cost cap stops sending","No student detail in push text"],["Ladder and cap tests"])
add("R-07","Gate scan and release","Verify an ID credential offline and control pickups.","R-01,I-01",["D-01"],["docs/architecture/ID_CREDENTIAL_PROFILE.md"],["apps/campuscore/lib/features/gate/**","server/internal/gate/**"],
 ["Scan stores event with device time and cache age.","Approved collector list; unapproved person blocks release and escalates.","Show verified-fresh or stale warning."],
 ["Stale cache shows a warning","Unapproved collector is blocked"],["Scan and pickup tests"])
add("I-01","Key custody interface","Isolate credential keys behind an interface with rotation.","D-04",["IC-19","IC-23"],["docs/architecture/ID_CREDENTIAL_PROFILE.md","server/internal/credential"],["server/internal/keys/**"],
 ["KeyProvider with file-based dev implementation and KMS adapter stub.","Active and retired key ids; rotation without breaking old tokens until expiry.","Never log key material."],
 ["Old key still opens until expiry","Key bytes never appear in logs"],["Rotation tests"])
add("I-02","Credential issuance and revocation API","Issue, reissue and revoke student and staff credentials.","I-01",["IC-04","IC-19","IC-23"],["server/internal/credential","docs/architecture/ID_CREDENTIAL_PROFILE.md"],["server/internal/credential/http*.go","server/internal/credential/store*.go"],
 ["Issue with state machine draft, issued, active, suspended, revoked, expired, replaced.","Reissue invalidates the previous reference.","Publish a revocation list with version for offline caches."],
 ["Revoked token fails after cache refresh","Wrong tenant or audience fails"],["Use credential tests plus API tests"])
add("I-03","ID Studio designer","Let a school design cards visually within safe geometry.","I-02",["IC-01","IC-02","IC-03","IC-20","IC-24"],["design/prototype/index.html (#idstudio)","packages/id_card_engine"],["apps/campuscore/lib/features/idstudio/**"],
 ["Canvas with trim, bleed and safe zone; landscape and portrait.","Bind fields; add up to 6 custom fields; QR bound to the opaque credential only.","Undo and redo history; save as a versioned template."],
 ["Preflight blocks unsafe templates","Template validates against the schema"],["Use id_card_engine tests plus widget tests"])
add("I-04","Batch print and imposition","Print a class of cards on A4 or a PVC printer.","I-03",["IC-07","IC-06","IC-10","IC-05"],["packages/id_card_engine/src/imposition.js"],["apps/campuscore/lib/features/idstudio/print/**"],
 ["Use impose() for layout with crop marks.","Duplex alignment test page.","Preflight report before printing."],
 ["Cards never overlap or leave the printable area","Back side aligns with front"],["Imposition tests"])
add("I-05","Photo pipeline and Urdu text fitting","Make photos and long Urdu names print cleanly.","I-03",["IC-08","IC-09"],["docs/design/DESIGN_SYSTEM.md"],["packages/id_card_engine/src/fit*.js","apps/campuscore/lib/features/idstudio/photo/**"],
 ["Crop, face-centre and compress photos locally.","Fit text by shrinking to a floor, then wrapping, then warning.","Never truncate a name silently."],
 ["Long names wrap or warn","Photos meet minimum dpi"],["Fit and photo tests"])
add("B-01","Brand version and contrast gate","Publish a school brand only if it is readable.","C-01",["T-02","T-03","AA-02"],["design/tokens.json","docs/design/TOKENS_CONTRAST.md","design/prototype/index.html (#branding)"],["server/internal/brand/**","apps/campuscore/lib/features/branding/**"],
 ["Brand version: Latin and Urdu name, logo, primary colour.","Server runs the same contrast checks as build_tokens.py before publishing.","Rollback to an earlier version."],
 ["Low-contrast colour is refused with the ratio shown","Platform chrome never changes"],["Contrast tests"])
add("B-02","Brand binding to receipts, ID cards and app","Apply the active brand everywhere at runtime.","B-01,M-04,I-03",["T-02","IC-02"],["docs/design/BRAND_GUIDELINES.md"],["packages/ui_kit/lib/src/brand/**"],
 ["Theme loader reads the active brand version.","Receipts and ID templates read the same version.","Cache the brand for offline use."],
 ["No literal school name in code or assets","Offline start shows the cached brand"],["Search test for hard-coded names"])
add("B-03","Bundle and license fonts","Ship Inter and Urdu fonts legally and measure size.","F-03",["AA-06"],["docs/design/DESIGN_SYSTEM.md"],["assets/fonts/**","packages/ui_kit/pubspec.yaml","docs/engineering/FONT_LICENSES.md"],
 ["Add Inter and Noto Nastaliq Urdu with their licences.","Subset where licence allows; record sizes.","Register in pubspec."],
 ["Licences recorded","Urdu renders without box glyphs"],["Golden test with Urdu sample"])
