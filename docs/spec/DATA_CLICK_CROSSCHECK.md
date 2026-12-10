# Data Click IT Hub v7 cross-check

All 43 Data Click mockup screens were compared with CampusCore. **Covered** means the feature existed in v8. **Enhanced** means v9 appended detail to existing features. **Added** means v9 created a new feature. Every ID below is verified to exist in the catalogue by `tools/validate_crosscheck.py`.

Decisions: Data Click targets India (rupee, UPI, Hindi) and is a fixed 1440 px layout; CampusCore is Pakistan-first (PKR, JazzCash, Easypaisa, Urdu RTL) and responsive from 360 px, so the ideas were adopted and the visuals were not copied. Nothing from Data Click was dropped.

| # | Data Click screen | CampusCore features | Result |
|---|---|---|---|
| 01 | Dashboard | P-01 Live dashboard, P-14 Owner money pulse, R-16 AI daily brief and smart nudges, AA-13 Context side rail: activity, suggestions and shortcuts | Enhanced |
| 02 | Admission Enquiry (3-step wizard) | A-01 Enquiry capture, A-02 Lead pipeline, A-03 Instant fee quote, A-17 Conversion analytics | Enhanced |
| 03 | New Admission | A-04 Admission pack, A-05 Family linking, B-01 Student 360 and family record | Enhanced |
| 04 | All Students | B-16 Student directory workspace, B-01 Student 360 and family record, S-09 Universal fuzzy search | Added B-16 |
| 05 | Student Profile | B-01 Student 360 and family record, R-24 AI student and family summary cards, C-04 Offline collection counter | Enhanced |
| 06 | Passed Out Archive | U-11 Passed-out archive directory, U-01 Lifecycle state engine, U-10 Leaving and character certificates register | Added U-11 |
| 07 | Promotion | B-09 Promotion and repeaters engine, B-10 Year rollover wizard, U-02 Graduation wizard | Enhanced |
| 08 | Session Report | P-13 Session comparison report | Added P-13 |
| 09 | Fee Structure | C-01 Fee structure engine, C-02 Concessions and scholarships, C-03 Vouchers | Enhanced |
| 10 | Fee Collection | C-04 Offline collection counter, C-06 Partial, advance and arrears, C-34 Quick collect counter mode | Enhanced |
| 11 | Quick Fee Collect | C-34 Quick collect counter mode | Added C-34 |
| 12 | WhatsApp Reminder | C-36 Defaulter reminder campaign studio, G-02 Notification ladder with cost caps, C-09 Defaulter management, C-27 Early-payment and sibling nudges | Added C-36 |
| 13 | Fee Deletion Log | C-35 Receipt void requests and two-step approval log, C-05 Immutable fee ledger | Added C-35 |
| 14 | Attendance | D-01 Teacher marking, D-02 Parent absence alerts | Enhanced |
| 15 | Attendance Report | D-16 Attendance analytics and absentee ranking, D-10 Chronic absence flags | Added D-16 |
| 16 | Exams | E-05 Assessment cycle planner, E-36 Exam datesheet builder with clash detection | Enhanced |
| 17 | Marks Entry | E-02 Exams and marks, E-11 Grace-marks and moderation policy engine, E-15 Moderation, recheck and double-blind marking | Enhanced |
| 18 | Class Result | E-20 Result analytics, E-04 Report cards, R-24 AI student and family summary cards | Enhanced |
| 19 | Subjects | E-35 Subject master and class-subject map | Added E-35 |
| 20 | Class-Subject Map | E-35 Subject master and class-subject map, J-04 Workload and timetable | Added E-35 |
| 21 | Exam Schedule | E-36 Exam datesheet builder with clash detection, E-10 Exam seating and invigilation roster | Added E-36 |
| 22 | Expenses | C-14 Expenses and payables, CD-01 Collector petty-expense quick entry, CD-02 Expense categories, limits and rules designed by the school | Enhanced |
| 23 | Reports | S-24 Report library with favourites and schedules, S-06 Reports, exports and print centre, P-08 Scheduled reports and WhatsApp summary | Added S-24 |
| 24 | Income vs Expense | C-13 Accounting books and reports, P-10 Forecasts and scenarios | Enhanced |
| 25 | Staff Management | J-01 Staff 360 profile, J-03 Contract renewal and probation tracker, J-04 Workload and timetable, O-01 Document vault and expiry alerts | Covered |
| 26 | Salary Management | K-01 Salary register and payslips, K-02 Payroll engine | Covered |
| 27 | Salary Report | K-01 Salary register and payslips, K-11 Bank or wallet advice file | Enhanced |
| 28 | Notices | G-01 In-app inbox and notice board, G-12 Notice approval workflow, G-04 Feature-phone family channel | Enhanced |
| 29 | Admin Users and Permissions | T-05 Roles and permissions designer, T-06 View-as preview, T-13 Delegation and break-glass | Enhanced |
| 30 | Activity Log | S-02 Audit log with hash chain, AB-02 Data classification and masking | Enhanced |
| 31 | Sessions | T-09 Device and session manager, AB-15 Security policy designer and credential hygiene, AB-03 Session risk and app integrity | Added AB-15 |
| 32 | Backup and Restore | S-04 Per-tenant backup and restore, DW-08 Automatic local backups | Enhanced |
| 33 | Server Info | DW-12 Health and repair centre, SA-07 Tenant health | Enhanced |
| 34 | Settings | T-01 App Studio and module switches, T-03 Label and terminology editor, T-04 Custom field builder, T-19 Setup flow, readiness meter and numbering designer | Added T-19 |
| 35 | Password Change | AB-15 Security policy designer and credential hygiene, AB-10 Passkey and device-bound login, AB-01 Account recovery desk | Added AB-15 |
| 36 | Fee Receipt | T-14 Document and template designer, C-04 Offline collection counter | Enhanced |
| 37 | Admission Form | A-04 Admission pack, T-14 Document and template designer | Enhanced |
| 38 | Admit Card | E-10 Exam seating and invigilation roster, E-36 Exam datesheet builder with clash detection, T-14 Document and template designer | Enhanced |
| 39 | Report Card | E-04 Report cards, T-14 Document and template designer | Enhanced |
| 40 | Character Certificate | U-10 Leaving and character certificates register, T-14 Document and template designer | Enhanced |
| 41 | Transfer Certificate | U-10 Leaving and character certificates register, U-11 Passed-out archive directory | Enhanced |
| 42 | ID Card Maker | IC-01 ID Card Studio (visual designer), IC-02 Template library and brand kits, IC-03 Data binding and smart fields | Covered (deeper in CampusCore) |
| 43 | Themes | T-02 Brand and theme designer, AA-02 Themes | Enhanced |

Summary: 43 screens, 3 covered, 26 enhanced, 14 added (new features).
