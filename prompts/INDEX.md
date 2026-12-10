# Prompt index

198 prompts in 11 phases (82 hand-written, 116 generated feature slices). Run in order within a phase; honour *Depends on*. Start with `00_OPERATING_RULES.md`.

**How to use:** paste one prompt (and `00_OPERATING_RULES.md`) into your coding assistant. Review the diff and the verification labels. Only then start the next.

## Foundation

| Prompt | Title | Depends on | Features |
|---|---|---|---|
| [FND-01](00-foundation/FND-01.md) | Verify the toolchain and repo health | none | none (engineering) |
| [FND-02](00-foundation/FND-02.md) | Wire design tokens into the Flutter theme | FND-01 | AA-01, AA-02 |
| [FND-03](00-foundation/FND-03.md) | Localisation shell with Urdu right-to-left | FND-02 | AA-06, S-07 |
| [FND-04](00-foundation/FND-04.md) | Role-aware app shell and routing | FND-02, FND-03 | AA-03, AA-04, T-05 |
| [FND-05](00-foundation/FND-05.md) | Continuous integration | FND-01 | none (engineering) |
| [FND-06](00-foundation/FND-06.md) | Windows packaging skeleton | FND-05 | DW-01, SA-06 |

## Data and tenancy

| Prompt | Title | Depends on | Features |
|---|---|---|---|
| [DAT-01](01-data-and-tenancy/DAT-01.md) | Apply and verify the platform schema | FND-01 | S-01, SA-01 |
| [DAT-02](01-data-and-tenancy/DAT-02.md) | Tenant schema with row-level security | DAT-01 | S-01, MB-02 |
| [DAT-03](01-data-and-tenancy/DAT-03.md) | Local encrypted workspace database | FND-01 | OF-01, DW-02, DW-03 |
| [DAT-04](01-data-and-tenancy/DAT-04.md) | Authenticator and tenant context | DAT-02 | AB-10, S-01 |
| [DAT-05](01-data-and-tenancy/DAT-05.md) | Permission engine | DAT-04 | T-05, AB-13 |
| [DAT-06](01-data-and-tenancy/DAT-06.md) | Audit persistence | DAT-01 | S-02, SA-10 |
| [DAT-07](01-data-and-tenancy/DAT-07.md) | Private finance vault | DAT-02 | PF-01, PF-02, PF-03, PF-04 |

## Super Admin Console

| Prompt | Title | Depends on | Features |
|---|---|---|---|
| [CON-01](02-console/CON-01.md) | Super Admin: tenant directory | DAT-05 | SA-01, SA-07 |
| [CON-02](02-console/CON-02.md) | Super Admin: Tenant Admin invitation | CON-01 | SA-01, AB-01 |
| [CON-03](02-console/CON-03.md) | Super Admin: branch provisioning | CON-01 | SA-02, MB-02, MB-09 |
| [CON-04](02-console/CON-04.md) | Trial control API and screen | CON-01 | TR-04, TR-05, TR-01 |
| [CON-05](02-console/CON-05.md) | Plans and entitlements | CON-04 | SA-03, SA-22, TR-03 |
| [CON-06](02-console/CON-06.md) | Device enrolment and lease issuance | CON-05 | OF-04, DW-06, TR-07 |
| [CON-07](02-console/CON-07.md) | Just-in-time support access | CON-05 | SA-08, SA-09, X-03 |
| [CON-08](02-console/CON-08.md) | Release and update center | CON-01 | SA-06, SA-05 |

## Sync and offline

| Prompt | Title | Depends on | Features |
|---|---|---|---|
| [SYN-01](03-sync/SYN-01.md) | Outbox writer | DAT-03 | OF-02, DW-09 |
| [SYN-02](03-sync/SYN-02.md) | Push endpoint and inbox | SYN-01, DAT-04 | OF-02 |
| [SYN-03](03-sync/SYN-03.md) | Pull and cursors | SYN-02 | OF-02 |
| [SYN-04](03-sync/SYN-04.md) | Conflict queue and Sync centre | SYN-03 | W-03, OF-02 |
| [SYN-05](03-sync/SYN-05.md) | Campus Edge Node LAN sync | SYN-03 | OF-05, W-02 |
| [SYN-06](03-sync/SYN-06.md) | Snapshot, backup and restore | DAT-03, SYN-03 | DW-08, DW-15, S-04, W-04 |
| [SYN-07](03-sync/SYN-07.md) | Outage backfill mode | SYN-04 | W-11 |

## Money

| Prompt | Title | Depends on | Features |
|---|---|---|---|
| [MON-01](04-money/MON-01.md) | Ledger store in PostgreSQL | DAT-02 | C-05 |
| [MON-02](04-money/MON-02.md) | Fee structures and voucher generation | MON-01 | C-01, C-02, C-03, C-07 |
| [MON-03](04-money/MON-03.md) | Offline fee counter | MON-02, SYN-01 | C-04, C-06 |
| [MON-04](04-money/MON-04.md) | Receipt printing | MON-03 | S-06, T-02 |
| [MON-05](04-money/MON-05.md) | Reversals and corrections | MON-03 | C-05 |
| [MON-06](04-money/MON-06.md) | Daily closing and cashier handover | MON-03 | C-08, C-32 |
| [MON-07](04-money/MON-07.md) | Cashier day close and one-click handover | MON-06 | CD-01, CD-02, CD-03, CD-04, CD-05, CD-07, CD-08 |
| [MON-08](04-money/MON-08.md) | Quick collect counter and void approvals | MON-05 | C-34, C-35 |

## School day

| Prompt | Title | Depends on | Features |
|---|---|---|---|
| [DAY-01](05-school-day/DAY-01.md) | Student 360 and families | DAT-02 | B-01, B-02, B-03, B-04 |
| [DAY-02](05-school-day/DAY-02.md) | Bulk import wizard | DAY-01 | B-05, Z-01 |
| [DAY-03](05-school-day/DAY-03.md) | Attendance register | DAY-01, SYN-01 | D-01, D-02 |
| [DAY-04](05-school-day/DAY-04.md) | Parent app home, fees and attendance | DAY-03, MON-03 | H-01, H-02, H-03, H-05 |
| [DAY-05](05-school-day/DAY-05.md) | Teacher app today view and marks | DAY-03 | I-01, I-02, E-02 |
| [DAY-06](05-school-day/DAY-06.md) | Notices and notification ladder | DAY-04 | G-01, G-02, G-03 |
| [DAY-07](05-school-day/DAY-07.md) | Gate scan and release | DAY-01, IDC-01 | D-01 |

## ID and credentials

| Prompt | Title | Depends on | Features |
|---|---|---|---|
| [IDC-01](06-id-and-credentials/IDC-01.md) | Key custody interface | DAT-04 | IC-19, IC-23 |
| [IDC-02](06-id-and-credentials/IDC-02.md) | Credential issuance and revocation API | IDC-01 | IC-04, IC-19, IC-23 |
| [IDC-03](06-id-and-credentials/IDC-03.md) | ID Studio designer | IDC-02 | IC-01, IC-02, IC-03, IC-20, IC-24 |
| [IDC-04](06-id-and-credentials/IDC-04.md) | Batch print and imposition | IDC-03 | IC-07, IC-06, IC-10, IC-05 |
| [IDC-05](06-id-and-credentials/IDC-05.md) | Photo pipeline and Urdu text fitting | IDC-03 | IC-08, IC-09 |

## Branding

| Prompt | Title | Depends on | Features |
|---|---|---|---|
| [BRD-01](07-branding/BRD-01.md) | Brand version and contrast gate | CON-01 | T-02, T-03, AA-02 |
| [BRD-02](07-branding/BRD-02.md) | Brand binding to receipts, ID cards and app | BRD-01, MON-04, IDC-03 | T-02, IC-02 |
| [BRD-03](07-branding/BRD-03.md) | Bundle and license fonts | FND-03 | AA-06 |

## Feature families (R3 and later)

| Prompt | Title | Depends on | Features |
|---|---|---|---|
| [FAM-01](08-feature-families/FAM-01.md) | Admissions pipeline | DAY-01 | A-01, A-02, A-03, A-04, A-05 |
| [FAM-02](08-feature-families/FAM-02.md) | Admissions rules and fraud screening | FAM-01 | A-06, A-07, A-08, A-11 |
| [FAM-03](08-feature-families/FAM-03.md) | Academics diary exams and report cards | DAY-05 | E-01, E-03, E-04 |
| [FAM-04](08-feature-families/FAM-04.md) | Timetable and academic calendar | FAM-03 | E-05, E-07, E-08 |
| [FAM-05](08-feature-families/FAM-05.md) | Exam operations and integrity | FAM-03 | E-10, E-11, E-14, E-15, E-31, X-05, X-06 |
| [FAM-06](08-feature-families/FAM-06.md) | Quran and Hifz progress | DAY-01 | F-01, F-02, F-03, F-05 |
| [FAM-07](08-feature-families/FAM-07.md) | Staff records and leave | DAT-05 | J-01, J-02, J-07 |
| [FAM-08](08-feature-families/FAM-08.md) | Workload and substitution | FAM-07, FAM-04 | J-04, J-05, J-08 |
| [FAM-09](08-feature-families/FAM-09.md) | Payroll core | FAM-07, MON-01 | K-01, K-02, K-03, K-04 |
| [FAM-10](08-feature-families/FAM-10.md) | Transport routes and boarding | DAY-01 | L-01, L-02, L-03 |
| [FAM-11](08-feature-families/FAM-11.md) | Stores uniform and canteen | MON-01 | M-01, M-02, M-05, M-06 |
| [FAM-12](08-feature-families/FAM-12.md) | Library and visitors | DAY-01 | N-01, N-02 |
| [FAM-13](08-feature-families/FAM-13.md) | Safety and wellbeing cases | DAT-05 | N-03, N-04, N-05, N-06 |
| [FAM-14](08-feature-families/FAM-14.md) | Consent and data-subject requests | DAT-05 | O-05, O-06, O-08, O-04 |
| [FAM-15](08-feature-families/FAM-15.md) | Principal and owner dashboards | DAY-05, MON-06 | P-01, P-03, P-06, P-07 |
| [FAM-16](08-feature-families/FAM-16.md) | Public website and result lookup | DAY-01 | Q-01, Q-02, Q-03, Q-04 |
| [FAM-17](08-feature-families/FAM-17.md) | AI gateway safeguards | DAT-05 | R-01, R-02, R-03 |
| [FAM-18](08-feature-families/FAM-18.md) | Lifecycle graduation and retention | DAY-01 | U-01, U-02, U-08 |
| [FAM-19](08-feature-families/FAM-19.md) | Cost and usage center | CON-05 | CU-01, CU-02, CU-05 |
| [FAM-20](08-feature-families/FAM-20.md) | Multi-branch operations | CON-03, MON-01 | MB-01, MB-03, MB-05, MB-07 |
| [FAM-21](08-feature-families/FAM-21.md) | Hostel basics | DAY-01 | Y-01, Y-02, Y-03 |
| [FAM-22](08-feature-families/FAM-22.md) | Go-live readiness and parallel run | DAY-02 | Z-02, Z-03, Z-01 |
| [FAM-23](08-feature-families/FAM-23.md) | AI copilot, governed planner and action agent | DAT-02 | R-11, R-12, R-13, R-14, R-25 |
| [FAM-24](08-feature-families/FAM-24.md) | Owner private finance features | DAT-07 | PF-05, PF-06, PF-07, PF-08, PF-09, PF-10, PF-11, PF-12, PF-13, PF-14 |
| [FAM-25](08-feature-families/FAM-25.md) | App craft and distribution | DAY-03 | AP-01, AP-02, AP-03, AP-04, AP-05, AP-06, AP-07, AP-08, AP-09, AP-10, AP-11 |

## Hardening and release

| Prompt | Title | Depends on | Features |
|---|---|---|---|
| [HRD-01](09-hardening/HRD-01.md) | Threat-model walkthrough | CON-07 | AB-07, AB-05 |
| [HRD-02](09-hardening/HRD-02.md) | Backup and restore drill | SYN-06 | W-04, S-04 |
| [HRD-03](09-hardening/HRD-03.md) | Observability and PII filter | DAT-04 | S-22, AB-02 |
| [HRD-04](09-hardening/HRD-04.md) | Accessibility audit | FND-04 | AA-05 |
| [HRD-05](09-hardening/HRD-05.md) | Performance and low-end devices | DAY-03 | AA-07 |
| [HRD-06](09-hardening/HRD-06.md) | Release candidate | HRD-01, HRD-02, HRD-03, HRD-04, HRD-05, FND-06 | SA-06, Z-02 |

## Feature slices (every remaining catalogue feature)

| Prompt | Title | Depends on | Features |
|---|---|---|---|
| [SLC-001](10-feature-slices/SLC-001.md) | Fees, Accounts and Cash: C-09 to C-09 | FND-04, DAT-05, SYN-01 | C-09 |
| [SLC-002](10-feature-slices/SLC-002.md) | Desktop Workspace: DW-04 to DW-14 | FND-04, DAT-05, SYN-01 | DW-04, DW-05, DW-14 |
| [SLC-003](10-feature-slices/SLC-003.md) | Multi-Branch Management: MB-08 to MB-08 | FND-04, DAT-05 | MB-08 |
| [SLC-004](10-feature-slices/SLC-004.md) | Offline Platform Layer: OF-03 to OF-15 | FND-04, DAT-05, SYN-01 | OF-03, OF-08, OF-15 |
| [SLC-005](10-feature-slices/SLC-005.md) | Platform Services: S-05 to S-08 | FND-04, DAT-05 | S-05, S-08 |
| [SLC-006](10-feature-slices/SLC-006.md) | Super Admin Console: SA-04 to SA-19 | FND-04, DAT-05 | SA-04, SA-11, SA-19 |
| [SLC-007](10-feature-slices/SLC-007.md) | Customisation Studio: T-01 to T-08 | FND-04, DAT-05, SYN-01 | T-01, T-04, T-06, T-07, T-08 |
| [SLC-008](10-feature-slices/SLC-008.md) | Customisation Studio: T-09 to T-10 | FND-04, DAT-05, SYN-01 | T-09, T-10 |
| [SLC-009](10-feature-slices/SLC-009.md) | Free Trial Control: TR-02 to TR-11 | FND-04, DAT-05, SYN-01 | TR-02, TR-06, TR-08, TR-10, TR-11 |
| [SLC-010](10-feature-slices/SLC-010.md) | Free Trial Control: TR-13 to TR-15 | FND-04, DAT-05 | TR-13, TR-15 |
| [SLC-011](10-feature-slices/SLC-011.md) | Experience and Design System: AA-08 to AA-08 | FND-04, DAT-05, SYN-01 | AA-08 |
| [SLC-012](10-feature-slices/SLC-012.md) | Security and Privacy Engineering: AB-14 to AB-15 | FND-04, DAT-05, SYN-01 | AB-14, AB-15 |
| [SLC-013](10-feature-slices/SLC-013.md) | Student and Family Records: B-16 to B-16 | FND-04, DAT-05, SYN-01 | B-16 |
| [SLC-014](10-feature-slices/SLC-014.md) | Cost and Usage Center: CU-03 to CU-04 | FND-04, DAT-05 | CU-03, CU-04 |
| [SLC-015](10-feature-slices/SLC-015.md) | Desktop Workspace: DW-17 to DW-17 | FND-04, DAT-05, SYN-01 | DW-17 |
| [SLC-016](10-feature-slices/SLC-016.md) | Academics and Exams: E-35 to E-35 | FND-04, DAT-05, SYN-01 | E-35 |
| [SLC-017](10-feature-slices/SLC-017.md) | Parent App: H-04 to H-07 | FND-04, DAT-05, SYN-01 | H-04, H-06, H-07 |
| [SLC-018](10-feature-slices/SLC-018.md) | Teacher App: I-03 to I-04 | FND-04, DAT-05, SYN-01 | I-03, I-04 |
| [SLC-019](10-feature-slices/SLC-019.md) | Owner, Principal and Analytics: P-02 to P-14 | FND-04, DAT-05 | P-02, P-14 |
| [SLC-020](10-feature-slices/SLC-020.md) | Platform Services: S-24 to S-24 | FND-04, DAT-05 | S-24 |
| [SLC-021](10-feature-slices/SLC-021.md) | Customisation Studio: T-19 to T-19 | FND-04, DAT-05, SYN-01 | T-19 |
| [SLC-022](10-feature-slices/SLC-022.md) | Admissions and Enquiries: A-09 to A-14 | FND-04, DAT-05, SYN-01 | A-09, A-10, A-12, A-13, A-14 |
| [SLC-023](10-feature-slices/SLC-023.md) | Admissions and Enquiries: A-15 to A-15 | FND-04, DAT-05, SYN-01 | A-15 |
| [SLC-024](10-feature-slices/SLC-024.md) | Experience and Design System: AA-09 to AA-13 | FND-04, DAT-05, SYN-01 | AA-09, AA-10, AA-11, AA-12, AA-13 |
| [SLC-025](10-feature-slices/SLC-025.md) | Security and Privacy Engineering: AB-03 to AB-11 | FND-04, DAT-05, SYN-01 | AB-03, AB-04, AB-06, AB-08, AB-11 |
| [SLC-026](10-feature-slices/SLC-026.md) | Security and Privacy Engineering: AB-12 to AB-12 | FND-04, DAT-05 | AB-12 |
| [SLC-027](10-feature-slices/SLC-027.md) | Student and Family Records: B-06 to B-10 | FND-04, DAT-05, SYN-01 | B-06, B-07, B-08, B-09, B-10 |
| [SLC-028](10-feature-slices/SLC-028.md) | Student and Family Records: B-12 to B-14 | FND-04, DAT-05, SYN-01 | B-12, B-13, B-14 |
| [SLC-029](10-feature-slices/SLC-029.md) | Fees, Accounts and Cash: C-10 to C-14 | FND-04, DAT-05, SYN-01 | C-10, C-11, C-12, C-13, C-14 |
| [SLC-030](10-feature-slices/SLC-030.md) | Fees, Accounts and Cash: C-15 to C-19 | FND-04, DAT-05, SYN-01 | C-15, C-16, C-17, C-18, C-19 |
| [SLC-031](10-feature-slices/SLC-031.md) | Fees, Accounts and Cash: C-20 to C-24 | FND-04, DAT-05, SYN-01 | C-20, C-21, C-22, C-23, C-24 |
| [SLC-032](10-feature-slices/SLC-032.md) | Fees, Accounts and Cash: C-25 to C-36 | FND-04, DAT-05, SYN-01 | C-25, C-26, C-31, C-33, C-36 |
| [SLC-033](10-feature-slices/SLC-033.md) | Cashier Desk and Daily Handover: CD-06 to CD-11 | FND-04, DAT-05 | CD-06, CD-09, CD-10, CD-11 |
| [SLC-034](10-feature-slices/SLC-034.md) | Cost and Usage Center: CU-06 to CU-10 | FND-04, DAT-05 | CU-06, CU-07, CU-08, CU-09, CU-10 |
| [SLC-035](10-feature-slices/SLC-035.md) | Cost and Usage Center: CU-11 to CU-12 | FND-04, DAT-05 | CU-11, CU-12 |
| [SLC-036](10-feature-slices/SLC-036.md) | Attendance, Gate and Safety: D-03 to D-14 | FND-04, DAT-05, SYN-01 | D-03, D-04, D-05, D-06, D-14 |
| [SLC-037](10-feature-slices/SLC-037.md) | Attendance, Gate and Safety: D-15 to D-16 | FND-04, DAT-05 | D-15, D-16 |
| [SLC-038](10-feature-slices/SLC-038.md) | Desktop Workspace: DW-10 to DW-16 | FND-04, DAT-05, SYN-01 | DW-10, DW-11, DW-12, DW-13, DW-16 |
| [SLC-039](10-feature-slices/SLC-039.md) | Academics and Exams: E-06 to E-32 | FND-04, DAT-05, SYN-01 | E-06, E-09, E-12, E-13, E-32 |
| [SLC-040](10-feature-slices/SLC-040.md) | Academics and Exams: E-36 to E-36 | FND-04, DAT-05, SYN-01 | E-36 |
| [SLC-041](10-feature-slices/SLC-041.md) | Quran, Hifz and Islamic Studies: F-04 to F-15 | FND-04, DAT-05, SYN-01 | F-04, F-06, F-07, F-15 |
| [SLC-042](10-feature-slices/SLC-042.md) | Communication: G-04 to G-08 | FND-04, DAT-05 | G-04, G-05, G-06, G-07, G-08 |
| [SLC-043](10-feature-slices/SLC-043.md) | Communication: G-09 to G-20 | FND-04, DAT-05 | G-09, G-10, G-11, G-12, G-20 |
| [SLC-044](10-feature-slices/SLC-044.md) | Parent App: H-08 to H-12 | FND-04, DAT-05, SYN-01 | H-08, H-09, H-10, H-11, H-12 |
| [SLC-045](10-feature-slices/SLC-045.md) | Parent App: H-13 to H-18 | FND-04, DAT-05, SYN-01 | H-13, H-14, H-17, H-18 |
| [SLC-046](10-feature-slices/SLC-046.md) | Teacher App: I-05 to I-07 | FND-04, DAT-05, SYN-01 | I-05, I-07 |
| [SLC-047](10-feature-slices/SLC-047.md) | ID Card Studio: IC-11 to IC-15 | FND-04, DAT-05, SYN-01 | IC-11, IC-12, IC-13, IC-14, IC-15 |
| [SLC-048](10-feature-slices/SLC-048.md) | ID Card Studio: IC-16 to IC-22 | FND-04, DAT-05, SYN-01 | IC-16, IC-21, IC-22 |
| [SLC-049](10-feature-slices/SLC-049.md) | Staff and HR: J-03 to J-16 | FND-04, DAT-05, SYN-01 | J-03, J-06, J-09, J-16 |
| [SLC-050](10-feature-slices/SLC-050.md) | Payroll: K-05 to K-09 | FND-04, DAT-05, SYN-01 | K-05, K-06, K-07, K-08, K-09 |
| [SLC-051](10-feature-slices/SLC-051.md) | Payroll: K-10 to K-13 | FND-04, DAT-05, SYN-01 | K-10, K-13 |
| [SLC-052](10-feature-slices/SLC-052.md) | Transport: L-09 to L-09 | FND-04, DAT-05 | L-09 |
| [SLC-053](10-feature-slices/SLC-053.md) | Stores, Uniform and Canteen: M-07 to M-07 | FND-04, DAT-05 | M-07 |
| [SLC-054](10-feature-slices/SLC-054.md) | Multi-Branch Management: MB-04 to MB-13 | FND-04, DAT-05 | MB-04, MB-06, MB-12, MB-13 |
| [SLC-055](10-feature-slices/SLC-055.md) | Library, Safety and Wellbeing: N-08 to N-08 | FND-04, DAT-05, SYN-01 | N-08 |
| [SLC-056](10-feature-slices/SLC-056.md) | Compliance and Governance: O-01 to O-09 | FND-04, DAT-05, SYN-01 | O-01, O-02, O-03, O-07, O-09 |
| [SLC-057](10-feature-slices/SLC-057.md) | Compliance and Governance: O-10 to O-14 | FND-04, DAT-05, SYN-01 | O-10, O-11, O-13, O-14 |
| [SLC-058](10-feature-slices/SLC-058.md) | Offline Platform Layer: OF-06 to OF-12 | FND-04, DAT-05, SYN-01 | OF-06, OF-07, OF-09, OF-11, OF-12 |
| [SLC-059](10-feature-slices/SLC-059.md) | Offline Platform Layer: OF-13 to OF-16 | FND-04, DAT-05 | OF-13, OF-16 |
| [SLC-060](10-feature-slices/SLC-060.md) | Owner, Principal and Analytics: P-04 to P-13 | FND-04, DAT-05 | P-04, P-05, P-08, P-12, P-13 |
| [SLC-061](10-feature-slices/SLC-061.md) | Public Website and Growth: Q-07 to Q-07 | FND-04, DAT-05 | Q-07 |
| [SLC-062](10-feature-slices/SLC-062.md) | AI Assistants: R-16 to R-21 | FND-04, DAT-05 | R-16, R-17, R-18, R-20, R-21 |
| [SLC-063](10-feature-slices/SLC-063.md) | AI Assistants: R-24 to R-24 | FND-04, DAT-05 | R-24 |
| [SLC-064](10-feature-slices/SLC-064.md) | Platform Services: S-09 to S-17 | FND-04, DAT-05, SYN-01 | S-09, S-10, S-12, S-16, S-17 |
| [SLC-065](10-feature-slices/SLC-065.md) | Platform Services: S-18 to S-23 | FND-04, DAT-05 | S-18, S-19, S-20, S-21, S-23 |
| [SLC-066](10-feature-slices/SLC-066.md) | Super Admin Console: SA-12 to SA-16 | FND-04, DAT-05 | SA-12, SA-13, SA-14, SA-15, SA-16 |
| [SLC-067](10-feature-slices/SLC-067.md) | Super Admin Console: SA-20 to SA-21 | FND-04, DAT-05 | SA-20, SA-21 |
| [SLC-068](10-feature-slices/SLC-068.md) | Customisation Studio: T-11 to T-15 | FND-04, DAT-05, SYN-01 | T-11, T-12, T-13, T-14, T-15 |
| [SLC-069](10-feature-slices/SLC-069.md) | Customisation Studio: T-16 to T-18 | FND-04, DAT-05, SYN-01 | T-16, T-18 |
| [SLC-070](10-feature-slices/SLC-070.md) | Free Trial Control: TR-09 to TR-17 | FND-04, DAT-05, SYN-01 | TR-09, TR-12, TR-14, TR-16, TR-17 |
| [SLC-071](10-feature-slices/SLC-071.md) | Free Trial Control: TR-18 to TR-18 | FND-04, DAT-05 | TR-18 |
| [SLC-072](10-feature-slices/SLC-072.md) | Graduation, Alumni and Lifecycle: U-03 to U-07 | FND-04, DAT-05, SYN-01 | U-03, U-04, U-05, U-06, U-07 |
| [SLC-073](10-feature-slices/SLC-073.md) | Graduation, Alumni and Lifecycle: U-10 to U-11 | FND-04, DAT-05, SYN-01 | U-10, U-11 |
| [SLC-074](10-feature-slices/SLC-074.md) | Offline and Continuity: W-05 to W-09 | FND-04, DAT-05, SYN-01 | W-05, W-06, W-07, W-08, W-09 |
| [SLC-075](10-feature-slices/SLC-075.md) | Offline and Continuity: W-10 to W-10 | FND-04, DAT-05 | W-10 |
| [SLC-076](10-feature-slices/SLC-076.md) | Integrity and Trust: X-01 to X-04 | FND-04, DAT-05, SYN-01 | X-01, X-02, X-04 |
| [SLC-077](10-feature-slices/SLC-077.md) | Hostel and Boarding: Y-06 to Y-06 | FND-04, DAT-05, SYN-01 | Y-06 |
| [SLC-078](10-feature-slices/SLC-078.md) | Migration and Onboarding: Z-04 to Z-07 | FND-04, DAT-05, SYN-01 | Z-04, Z-05, Z-06, Z-07 |
| [SLC-079](10-feature-slices/SLC-079.md) | Admissions and Enquiries: A-16 to A-19 | FND-04, DAT-05, SYN-01 | A-16, A-17, A-18, A-19 |
| [SLC-080](10-feature-slices/SLC-080.md) | Security and Privacy Engineering: AB-09 to AB-09 | FND-04, DAT-05 | AB-09 |
| [SLC-081](10-feature-slices/SLC-081.md) | Student and Family Records: B-15 to B-15 | FND-04, DAT-05, SYN-01 | B-15 |
| [SLC-082](10-feature-slices/SLC-082.md) | Fees, Accounts and Cash: C-27 to C-29 | FND-04, DAT-05, SYN-01 | C-27, C-28, C-29 |
| [SLC-083](10-feature-slices/SLC-083.md) | Attendance, Gate and Safety: D-07 to D-11 | FND-04, DAT-05, SYN-01 | D-07, D-08, D-09, D-10, D-11 |
| [SLC-084](10-feature-slices/SLC-084.md) | Attendance, Gate and Safety: D-12 to D-13 | FND-04, DAT-05, SYN-01 | D-12, D-13 |
| [SLC-085](10-feature-slices/SLC-085.md) | Academics and Exams: E-16 to E-20 | FND-04, DAT-05, SYN-01 | E-16, E-17, E-18, E-19, E-20 |
| [SLC-086](10-feature-slices/SLC-086.md) | Academics and Exams: E-21 to E-25 | FND-04, DAT-05, SYN-01 | E-21, E-22, E-23, E-24, E-25 |
| [SLC-087](10-feature-slices/SLC-087.md) | Academics and Exams: E-26 to E-34 | FND-04, DAT-05, SYN-01 | E-26, E-27, E-28, E-29, E-34 |
| [SLC-088](10-feature-slices/SLC-088.md) | Quran, Hifz and Islamic Studies: F-08 to F-12 | FND-04, DAT-05, SYN-01 | F-08, F-09, F-10, F-11, F-12 |
| [SLC-089](10-feature-slices/SLC-089.md) | Quran, Hifz and Islamic Studies: F-13 to F-13 | FND-04, DAT-05, SYN-01 | F-13 |
| [SLC-090](10-feature-slices/SLC-090.md) | Communication: G-13 to G-17 | FND-04, DAT-05 | G-13, G-14, G-15, G-16, G-17 |
| [SLC-091](10-feature-slices/SLC-091.md) | Communication: G-18 to G-21 | FND-04, DAT-05 | G-18, G-19, G-21 |
| [SLC-092](10-feature-slices/SLC-092.md) | Parent App: H-15 to H-19 | FND-04, DAT-05 | H-15, H-19 |
| [SLC-093](10-feature-slices/SLC-093.md) | ID Card Studio: IC-17 to IC-18 | FND-04, DAT-05, SYN-01 | IC-17, IC-18 |
| [SLC-094](10-feature-slices/SLC-094.md) | Staff and HR: J-10 to J-14 | FND-04, DAT-05, SYN-01 | J-10, J-11, J-12, J-13, J-14 |
| [SLC-095](10-feature-slices/SLC-095.md) | Staff and HR: J-17 to J-17 | FND-04, DAT-05, SYN-01 | J-17 |
| [SLC-096](10-feature-slices/SLC-096.md) | Payroll: K-11 to K-12 | FND-04, DAT-05, SYN-01 | K-11, K-12 |
| [SLC-097](10-feature-slices/SLC-097.md) | Transport: L-04 to L-08 | FND-04, DAT-05, SYN-01 | L-04, L-05, L-06, L-07, L-08 |
| [SLC-098](10-feature-slices/SLC-098.md) | Transport: L-10 to L-10 | FND-04, DAT-05, SYN-01 | L-10 |
| [SLC-099](10-feature-slices/SLC-099.md) | Stores, Uniform and Canteen: M-03 to M-04 | FND-04, DAT-05, SYN-01 | M-03, M-04 |
| [SLC-100](10-feature-slices/SLC-100.md) | Library, Safety and Wellbeing: N-07 to N-10 | FND-04, DAT-05, SYN-01 | N-07, N-09, N-10 |
| [SLC-101](10-feature-slices/SLC-101.md) | Compliance and Governance: O-12 to O-15 | FND-04, DAT-05, SYN-01 | O-12, O-15 |
| [SLC-102](10-feature-slices/SLC-102.md) | Offline Platform Layer: OF-10 to OF-14 | FND-04, DAT-05, SYN-01 | OF-10, OF-14 |
| [SLC-103](10-feature-slices/SLC-103.md) | Owner, Principal and Analytics: P-09 to P-11 | FND-04, DAT-05 | P-09, P-10, P-11 |
| [SLC-104](10-feature-slices/SLC-104.md) | Public Website and Growth: Q-05 to Q-06 | FND-04, DAT-05 | Q-05, Q-06 |
| [SLC-105](10-feature-slices/SLC-105.md) | AI Assistants: R-04 to R-09 | FND-04, DAT-05 | R-04, R-05, R-06, R-07, R-09 |
| [SLC-106](10-feature-slices/SLC-106.md) | AI Assistants: R-10 to R-23 | FND-04, DAT-05 | R-10, R-15, R-19, R-22, R-23 |
| [SLC-107](10-feature-slices/SLC-107.md) | Platform Services: S-13 to S-15 | FND-04, DAT-05 | S-13, S-15 |
| [SLC-108](10-feature-slices/SLC-108.md) | Super Admin Console: SA-17 to SA-18 | FND-04, DAT-05 | SA-17, SA-18 |
| [SLC-109](10-feature-slices/SLC-109.md) | Customisation Studio: T-17 to T-17 | FND-04, DAT-05, SYN-01 | T-17 |
| [SLC-110](10-feature-slices/SLC-110.md) | Graduation, Alumni and Lifecycle: U-09 to U-09 | FND-04, DAT-05, SYN-01 | U-09 |
| [SLC-111](10-feature-slices/SLC-111.md) | Student App: V-01 to V-05 | FND-04, DAT-05, SYN-01 | V-01, V-02, V-03, V-04, V-05 |
| [SLC-112](10-feature-slices/SLC-112.md) | Hostel and Boarding: Y-04 to Y-05 | FND-04, DAT-05, SYN-01 | Y-04, Y-05 |
| [SLC-113](10-feature-slices/SLC-113.md) | Academics and Exams: E-33 to E-33 | FND-04, DAT-05, SYN-01 | E-33 |
| [SLC-114](10-feature-slices/SLC-114.md) | Quran, Hifz and Islamic Studies: F-14 to F-14 | FND-04, DAT-05, SYN-01 | F-14 |
| [SLC-115](10-feature-slices/SLC-115.md) | Teacher App: I-06 to I-06 | FND-04, DAT-05, SYN-01 | I-06 |
| [SLC-116](10-feature-slices/SLC-116.md) | AI Assistants: R-08 to R-08 | FND-04, DAT-05 | R-08 |
