import csv,re,sys
import pathlib; R=str(pathlib.Path(__file__).resolve().parents[1])+'/'
cat={x['id']:x for x in csv.DictReader(open(R+'docs/spec/FEATURE_CATALOGUE.csv',encoding='utf-8'))}
D=[("01","Dashboard","P-01 P-14 R-16 AA-13","Enhanced"),("02","Admission Enquiry (3-step wizard)","A-01 A-02 A-03 A-17","Enhanced"),("03","New Admission","A-04 A-05 B-01","Enhanced"),
("04","All Students","B-16 B-01 S-09","Added B-16"),("05","Student Profile","B-01 R-24 C-04","Enhanced"),("06","Passed Out Archive","U-11 U-01 U-10","Added U-11"),
("07","Promotion","B-09 B-10 U-02","Enhanced"),("08","Session Report","P-13","Added P-13"),("09","Fee Structure","C-01 C-02 C-03","Enhanced"),("10","Fee Collection","C-04 C-06 C-34","Enhanced"),
("11","Quick Fee Collect","C-34","Added C-34"),("12","WhatsApp Reminder","C-36 G-02 C-09 C-27","Added C-36"),("13","Fee Deletion Log","C-35 C-05","Added C-35"),
("14","Attendance","D-01 D-02","Enhanced"),("15","Attendance Report","D-16 D-10","Added D-16"),("16","Exams","E-05 E-36","Enhanced"),("17","Marks Entry","E-02 E-11 E-15","Enhanced"),
("18","Class Result","E-20 E-04 R-24","Enhanced"),("19","Subjects","E-35","Added E-35"),("20","Class-Subject Map","E-35 J-04","Added E-35"),("21","Exam Schedule","E-36 E-10","Added E-36"),
("22","Expenses","C-14 CD-01 CD-02","Enhanced"),("23","Reports","S-24 S-06 P-08","Added S-24"),("24","Income vs Expense","C-13 P-10","Enhanced"),("25","Staff Management","J-01 J-03 J-04 O-01","Covered"),
("26","Salary Management","K-01 K-02","Covered"),("27","Salary Report","K-01 K-11","Enhanced"),("28","Notices","G-01 G-12 G-04","Enhanced"),("29","Admin Users and Permissions","T-05 T-06 T-13","Enhanced"),
("30","Activity Log","S-02 AB-02","Enhanced"),("31","Sessions","T-09 AB-15 AB-03","Added AB-15"),("32","Backup and Restore","S-04 DW-08","Enhanced"),("33","Server Info","DW-12 SA-07","Enhanced"),
("34","Settings","T-01 T-03 T-04 T-19","Added T-19"),("35","Password Change","AB-15 AB-10 AB-01","Added AB-15"),("36","Fee Receipt","T-14 C-04","Enhanced"),("37","Admission Form","A-04 T-14","Enhanced"),
("38","Admit Card","E-10 E-36 T-14","Enhanced"),("39","Report Card","E-04 T-14","Enhanced"),("40","Character Certificate","U-10 T-14","Enhanced"),("41","Transfer Certificate","U-10 U-11","Enhanced"),
("42","ID Card Maker","IC-01 IC-02 IC-03","Covered (deeper in CampusCore)"),("43","Themes","T-02 AA-02","Enhanced")]
P=[("Signed MSIX / notarised macOS packaging","AP-01"),("Clean uninstall with data-keep choice","AP-02"),("Silent updates, restart prompts, rollback, channels, manual check, release notes","DW-11 SA-06 S-23"),
("Digital signing and notarisation","AP-01"),("Native controls, keyboard shortcuts, accessibility","AA-01 AA-05 AA-10"),("System tray or menu bar, native notifications","DW-10"),("Protocol handlers and file associations","AP-03"),
("Performance and resource budgets","AP-09 AA-11"),("Graceful degradation on old OS or hardware","AP-11"),("First-run onboarding and tours","Z-04 DW-01"),("About dialog with version, channel, licence","AP-04"),
("Integrated help, log access, report-an-issue","S-10 S-22"),("Settings import and export","AP-06 DW-15"),("Opt-in crash reporting","AP-05"),("Store listing and review readiness","AP-08"),
("Offline handling and connectivity indicator","OF-02 AA-07"),("Push notification preferences, permission rationale","AP-10 T-08"),("Biometric unlock and secure storage","AP-07 AB-10"),
("Haptics, gestures, touch targets, dynamic type, screen readers","AA-05 AP-10"),("Cross-platform code sharing, monorepo, secure storage, testing","F-01 F-03 H-04")]
bad=[]
for n,t,ids,s in D:
    for i in ids.split():
        if i not in cat: bad.append((n,i))
for t,ids in P:
    for i in ids.split():
        if i not in cat: bad.append((t,i))
print('missing ids',bad)
if bad: sys.exit(1)
nm=lambda i: cat[i]['name']
L=["# Data Click IT Hub v7 cross-check\n","All 43 Data Click mockup screens were compared with CampusCore. **Covered** means the feature existed in v8. **Enhanced** means v9 appended detail to existing features. **Added** means v9 created a new feature. Every ID below is verified to exist in the catalogue by `tools/validate_crosscheck.py`.\n",
"Decisions: Data Click targets India (rupee, UPI, Hindi) and is a fixed 1440 px layout; CampusCore is Pakistan-first (PKR, JazzCash, Easypaisa, Urdu RTL) and responsive from 360 px, so the ideas were adopted and the visuals were not copied. Nothing from Data Click was dropped.\n",
"| # | Data Click screen | CampusCore features | Result |","|---|---|---|---|"]
for n,t,ids,s in D: L.append(f"| {n} | {t} | "+", ".join(f"{i} {nm(i)}" for i in ids.split())+f" | {s} |")
a=sum(1 for d in D if d[3].startswith('Added')); e=sum(1 for d in D if d[3].startswith('Enhanced')); c=len(D)-a-e
L+=["",f"Summary: {len(D)} screens, {c} covered, {e} enhanced, {a} added (new features).\n"]
open(R+'docs/spec/DATA_CLICK_CROSSCHECK.md','w',encoding='utf-8').write("\n".join(L))
M=["# Professional-app pillars coverage\n","Source: the supplied text on professional desktop and mobile apps. Each pillar is mapped to catalogue features. v9 added module AP (11 features) for the pillars v8 did not own.\n","| Pillar | Features |","|---|---|"]
for t,ids in P: M.append(f"| {t} | "+", ".join(f"{i} {nm(i)}" for i in ids.split())+" |")
open(R+'docs/spec/APP_PILLARS_COVERAGE.md','w',encoding='utf-8').write("\n".join(M)+"\n")
print(len(D),'screens;',len(P),'pillars; ok')
