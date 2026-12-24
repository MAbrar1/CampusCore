# Core school flow: from empty system to a running day

One guided order (T-19, Setup flow screen). Each step names what must exist before it, what it unlocks, and what the school can customise. Every label, number format, rule and template is data, not code.

| # | Step | Needs | Unlocks | Feature IDs | Customise |
|---|---|---|---|---|---|
| 1 | Campus and branches | tenant created by Super Admin | everything | T-01, T-07, SA-01 | name, logo, calendar, languages, terminology |
| 2 | Classes and sections | 1 | enrolment, timetable | B-03, B-04 | class and section names, capacity, roll rules |
| 3 | Subjects and class-subject map | 2 | marks, timetable, report cards | E-35, E-01 | marks, electives, grading scheme |
| 4 | Teachers and workload | 1, 3 | timetable, attendance rights | J-01, E-07 | roles, load limits |
| 5 | Fee plans and rules | 2 | vouchers, counter | C-01, C-02, C-23, T-19 | heads, instalments, late fee, concessions, numbering |
| 6 | Students and families | 2, 5 | attendance, fees, ID cards | B-01, B-05, B-16, A-04 | custom fields, import mapping |
| 7 | ID cards | 6 | gate, library, canteen | IC-01 to IC-24 | layout, fields, security features |
| 8 | Attendance | 4, 6 | parent alerts, reports | D-01, D-10, D-16 | daily or period, late rule, alert rule |
| 9 | Communication | 6 | notices, reminders | G-01, G-02, G-03, C-36 | channels, templates, quiet hours, caps |
| 10 | Go-live gates | 1 to 9 | production | Z-02, S-04 | gate list |

## Daily loop
Attendance marked (D-01) -> absent notices (G-03) -> fee counter (C-34) -> expenses (CD-01) -> day close and handover (CD-04, CD-05) -> owner money pulse (P-14) -> AI brief (R-16).

## Order of money
Fee voucher (charge) -> receipt (payment) -> cash day -> slip -> receipt of slip -> bank deposit (C-19). Every step is append-only; corrections are reversals.

## Customisation rule
If a school can ask "can we call it X" or "can we change this number", it is a setting. Settings are versioned, previewed and reversible (T-07).
