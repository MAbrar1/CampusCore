# CampusCore v9: UI/UX Blueprint and Visual System

Behaviour and layout rules. Visual tokens are in `DESIGN_SYSTEM.md`; the clickable reference is `design/prototype/index.html`.

## 1. Design direction

**Visual point of view:** Institutional confidence with quiet precision. CampusCore is a professional school operating system, not a generic dashboard template. Use the v8 Emerald / Gold identity, quiet neutral work surfaces, high-contrast typography, restrained elevation, precise tables and deliberate whitespace. The mark follows `BRAND_GUIDELINES.md`. Schools own their identity in the tenant customization panel.

**Principles:** (1) Operational clarity beats decoration. (2) Dense data remains calm, aligned and scannable. (3) Offline, permission and financial state is explicit. (4) One component behaves the same across Admin, staff and mobile surfaces. (5) Urdu/RTL is a first-class layout, not a translated afterthought.

**Do not:** use excessive gradients, glass effects behind dense tables, tiny gray labels, decorative charts without provenance, generic “AI” decoration, random icon styles, or school logos/colour defaults copied from mockup demo tenants into production.

## 2. Design tokens

Canonical tokens: `design/tokens.json`; CSS export `design/tokens.css`; Flutter export `packages/ui_kit/lib/src/tokens.g.dart`; contrast report `docs/design/TOKENS_CONTRAST.md`. Use only semantic token aliases in components. Do not hardcode literal colour values in feature widgets. Palette and type are documented in `DESIGN_SYSTEM.md`. Gold is a highlight, not small body text on a light surface.

Typography: Inter for Latin UI, data and headlines; Noto Nastaliq Urdu for Urdu with Noto Naskh Arabic and system fallbacks. Do not bundle font files without licence review. Use tabular figures for financial values, counts and IDs. Urdu line height expands and controls use intrinsic height; never clip Nastaliq marks.

Spacing is a 4 px scale. Radius scale 4/8/12/16/20 px and pill. Motion 120/180/240 ms; honour reduced motion. Preferred target 48 px (never below 44 px for touch). Content max width 1680 px; 12-column desktop grid; breakpoints: compact 0 to 599, medium 600 to 1023, expanded 1024 to 1439, large 1440 and up. Desktop sidebar 264 px, collapsed 76 px.

## 3. Component catalogue

| Component | Variants / anatomy | Required states |
|---|---|---|
| AppShell | Console, school desktop, staff, parent, student; rail/drawer/bottom nav | active, offline, limited entitlement, update required |
| TopBar | Breadcrumb, workspace, search, sync badge, notifications, account | loading, disconnected, account locked |
| MetricCard | Label, value, period, trend, provenance | skeleton, no data, estimated, actual, stale |
| DataTable | Sticky header, compact/comfortable row, column visibility, filter chips, bulk toolbar | empty, loading, partial, error, offline, selection, permission |
| StatusPill | Success/info/warning/danger/neutral + text label | all semantic colors, icon or text, never color alone |
| FormField | Label, help, required, input, error/help text | idle, focus, invalid, disabled, readonly, async validation |
| ActionMenu | Context actions with permission and destructive grouping | disabled with reason, confirmation required |
| ConfirmDialog | Consequence, affected count, reason input, typed phrase for severe actions | cancel, pending, blocked, success/failure |
| SyncIndicator | Cloud, Edge, local queue, last sync, tier breakdown | connected, LAN-only, offline, conflict, failed, lease warning |
| AuditTimeline | Actor, scope, action, reason, before/after summary, integrity proof | loading, empty, filtered, evidence unavailable |
| BrandPreview | School logo, name, theme, typography, branch inheritance | incomplete identity, contrast error, pending approval |
| IDCanvas | physical mm ruler, bleed/safe overlays, layers, drag handles, zoom | selected, locked, overflow, invalid QR, preflight error |
| PrintPreflightPanel | exact size, bleed, DPI, fonts, page scale, stock | pass, warning, error/blocking |
| MobileActionCard | clear primary action, due time, offline indicator | due, complete, queued, blocked, failed |
| Toast/Banner | severity + action, persistent vs transient | success, warning, error, offline, undo |

## 4. Super Admin Console — wireframe

```text
┌────────────────────────────────────────────────────────────────────────────────────────┐
│ CampusCore Console  /  Platform   Search tenants…        Alerts  ● Status   Admin avatar│
├──────────────┬─────────────────────────────────────────────────────────────────────────┤
│ OVERVIEW     │ Platform overview                       [Last 24h ▼] [Export report]       │
│ Tenants      │ ┌─────────┐ ┌─────────┐ ┌──────────┐ ┌──────────────┐                     │
│ Trials       │ │ 128     │ │ 19      │ │ 7        │ │ PKR 2.4M     │                     │
│ Plans        │ │ tenants │ │ trials  │ │ attention│ │ month cost   │                     │
│ Entitlements │ └─────────┘ └─────────┘ └──────────┘ └──────────────┘                     │
│ Usage & Cost │ ┌────────────────────────────────┐ ┌──────────────────────────────────┐ │
│ Feature Flags│ │ Tenant growth / service usage  │ │ Trial lifecycle / renewals       │ │
│ Releases      │ └────────────────────────────────┘ └──────────────────────────────────┘ │
│ Audit & Risk │ Recent platform events / approvals / queued operations / service health   │
│ Support      │ Tenant table: Name | Plan | Branches | Students | Trial/License | Health  │
│ Settings     │ (all values are illustrative design data; real platform values need API) │
└──────────────┴─────────────────────────────────────────────────────────────────────────┘
```

Super Admin can provision Admins, set branch caps, configure plan/entitlement policy, grant/extend/pause/revoke trials with mandatory reason, set per-tenant feature flags, issue release gates and monitor service health. Sensitive controls require confirmation and dual-control where marked. The Console never offers a silent impersonation path.

## 5. School Admin Control Tower — wireframe

```text
┌─────────────────────────────────────────────────────────────────────────────────────────┐
│ [Tenant identity]  Workspace: Group / Central Campus ▼     Cloud ●  Edge ●  Queue 12     │
├───────────────┬─────────────────────────────────────────────────────────────────────────┤
│ Home          │ Good morning, [Admin display name]                [Create request]       │
│ Branches      │ ┌────────────┐ ┌────────────┐ ┌────────────┐ ┌───────────────┐            │
│ Students      │ │ Active     │ │ Attendance │ │ Fee due    │ │ Sync health   │            │
│ Admissions    │ └────────────┘ └────────────┘ └────────────┘ └───────────────┘            │
│ Fees & Ledger │ Branch comparison / daily finance / attendance / class activity          │
│ Attendance    │ Alerts and approvals / branch staff / term milestones                    │
│ Academics     │ Recent activity with source branch and last updated time                  │
│ HR & Payroll  │ Usage & Cost tab is tenant-scoped; global margin is not exposed           │
│ Communication │ Brand & Identity | Roles | Devices | Backup | Audit                       │
│ ID Studio     │                                                                        │
│ Reports       │                                                                        │
└───────────────┴─────────────────────────────────────────────────────────────────────────┘
```

Tenant Admin views every branch assigned to their tenant. Branch staff see only assigned branches unless an explicitly granted scope says otherwise. School identity is configured in Settings → Identity & Brand. Branch overrides have a visible inherited/override state and are limited by entitlements.

## 6. Brand and customization studio

Identity wizard screens: organization details → approved logo upload → English/Urdu display names → platform-constrained palette → typography preset → branch inheritance → public visibility → sample preview → confirmation and publish. Each change is a versioned draft; publishing requires role check and contrast/accessibility preflight. The empty first-run state uses labels and blank inputs, not a false school name or prior tenant logo.

Layout: left category rail (Identity, Logo, Colours, Typography, Branch Rules, Public Identity, ID Cards), center device previews (desktop/mobile/card), right inspector (token, permitted range, contrast, inheritance). Show status, changed-by and publish version.

## 7. ID Card Studio

```text
┌───────────────────────────────────────────────────────────────────────────────────────────┐
│ ID CARD STUDIO   Student Classic v8  · Draft     Undo Redo   Preview   [Preflight] [Print] │
├────────────────┬───────────────────────────────────────────┬──────────────────────────────┤
│ ELEMENTS       │ CANVAS (millimetres)                      │ PROPERTIES                   │
│ Text           │ ┌───────────────────────────────────────┐ │ Position X/Y                 │
│ Bound field    │ │ tenant logo / school identity         │ │ Width / Height                │
│ Photo          │ │ student photo   name / class / roll   │ │ Font / weight / line height   │
│ QR             │ │                 encrypted QR          │ │ Align / direction / colour   │
│ Shape          │ └───────────────────────────────────────┘ │ Data binding / visibility     │
│ Image          │ Front | Back | A4 sheet | Bleed / Safe     │ │ Layer / Lock / Hide           │
│ Signature      │ 85.60 × 53.98 mm · 300 DPI · zoom 100%     │ │ Security / QR / Validity      │
│ Layers         │                                             │ │                              │
├────────────────┴───────────────────────────────────────────┴──────────────────────────────┤
│ Preflight: 0 errors · 1 warning  |  Paper: A4  |  Scale: 100%  |  Calibration: Not run    │
└───────────────────────────────────────────────────────────────────────────────────────────┘
```

Selection must be accessible by keyboard; arrow key nudge, shift for larger increment, shift+click multi-select, undo/redo. Inspector stores exact mm geometry. Canvas overlays trim, bleed, safe zone and printer area. Preflight errors block export; warnings require acknowledgement. Batch render pins tenant identity version, template version, QR key ID, data snapshot and print job ID. Production export must use the approved server/device credential signer—not a demo signing key.

## 8. Offline & Sync Center

Show four separate things: Internet, Edge Node LAN and local device health, then queue state. The header reports last cloud contact, last Edge sync, device lease expiry/freshness and schema. Main queue sections show outbox, inbox, conflicts, rejected operations and attachments. Per-module coverage shows required records + files, not vague “sync %”. Workspace location is changeable through a quiesced/checksummed migration workflow. Backup and restore controls show last verified restore, not just last backup time.

Semantics: `Saved locally` means the transaction + outbox committed. `Queued` means not yet server-acknowledged. `Accepted` means authoritative server ACK. `Applied` means inbound changes are committed locally. `Conflict` needs review. `Complete` needs all required manifests and checksums. A locally pending fee must never show “Paid”.

## 9. Responsive behavior

- 1440+: full rail, 12-column grid, split panes and dense tables with column visibility.
- 1024–1439: collapsible 72 px rail, content max width and reduced side panels.
- 600–1023: drawer navigation, two-column cards, horizontal table scroll with persistent first column where feasible.
- ≤599: bottom navigation for primary mobile tasks, one-column cards, action-first hierarchy, filters in sheets, full-width forms.
- Desktop app does not simply shrink to phone width; mobile flows are role-specific and re-composed.
- Keyboard: skip-to-content, logical tab order, row/action controls, visible focus, escape dismissal when safe, focus management in modal dialogs.
- RTL: logical margin/padding/alignment; mirror navigation flow only; do not mirror logos, QR, serial identifiers or numeric contents. Apply bidi isolation to IDs, phone numbers, currency and code.
- Text up to 200%; Urdu text uses natural height and appropriate line spacing. No clipped Nastaliq text.

## 10. State design coverage

Every core screen defines loading/skeleton, empty, partial, error/retry, offline, permission denied, locked entitlement, trial grace/expired, conflict, stale data, long-content, accessibility/zoom and RTL states. Forms define validation timing and recovery. Destructive actions explain scope and irreversible consequence, require reason where policy says so, and use undo or recovery where possible. Data tables show units, time window, source and estimated/actual provenance.

## 11. Visual asset index

- Interactive prototype: `design/prototype/index.html` (static local demo; sample data; action outcomes are simulated). core screens (including the AI copilot, cashier desk, daily handover, owner private finance, setup, reports and security screens) plus one detail view for each of the 38 modules.
- Screenshots: `design/prototype/shots/` at desktop, tablet and mobile widths.
- Tokens: `design/tokens.json`, `design/tokens.css`, `packages/ui_kit`.
- Brand kit and icons: `design/brand/`, `design/icons/`.
- ID card templates: `packages/id_card_engine/templates/`; printable calibration and proof sheets: `assets/id-cards/` (built by `tools/build_id_assets.py`).

## Information architecture
- **Console (platform):** Tenants, Tenant 360, Releases, Support, Billing, Security, Cost.
- **School desktop:** Control tower, Students, Fees, Attendance, Academics, Staff, Transport, Communication, ID Studio, Sync centre, Branding studio, Modules, Settings.
- **Mobile:** Parent (Home, Fees, Attendance, Messages). Teacher (Today, Classes, Marks, Chat).
Navigation shows only what the role may open. A route the role lacks shows a denied state naming the role needed, never a blank.

## Global behaviour
1. **Status bar.** The header chip always shows Synced, Syncing, Offline (with queue size) or Review needed.
2. **Search.** One global search (Ctrl K). Student lookup works offline from the local index.
3. **Dangerous actions.** Reason field, confirmation that names the object, and an audit note shown after.
4. **Money screens.** Corrections are reversals. The UI never offers "edit receipt".
5. **Conflicts.** Shown as a review card with both versions side by side and a clear choice.
6. **Forms.** Autosave drafts locally. Validation inline, in plain words, in the user's language.
7. **Tables.** Sticky header, keyboard navigation, column chooser, export respects permissions. On phones a table becomes a list of cards.

## Responsive summary
| Width | Layout |
|---|---|
| 1440+ | Sidebar and up to 4 KPI columns |
| 1024 to 1439 | Sidebar, 4 then 2 columns |
| 600 to 1023 | Drawer sidebar, single main column, two-column grids collapse |
| under 600 | One column, 44 px targets, bottom tab bar in mobile apps |

Checked at 1440, 820 and 390 px: no horizontal overflow on any prototype screen.

## Screen inventory (prototype)
Tenants, Tenant 360 (trial machine, entitlements, audit), Releases, Control tower, Students, Fee counter with receipt preview, Attendance, Parent app (English and Urdu), Teacher app, ID Studio, Sync centre, Branding studio, Modules explorer.

## Not yet mocked
224 features have no dedicated mockup and use the list, detail, form and wizard patterns. See `docs/spec/FEATURE_SCREEN_TRACEABILITY.md`.

## Accessibility checklist
Focus ring on every control, labelled inputs, status never by colour alone, 200 percent text zoom without loss, screen reader order matches visual order in both directions, and touch targets of 44 px.
