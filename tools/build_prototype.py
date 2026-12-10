"""Builds design/prototype/index.html: one self-contained, responsive, themeable, RTL-capable mockup.
Consumes design/tokens.css, components.css, icons sprite and brand lockups. No external requests."""
import csv, pathlib, html, sys
R = pathlib.Path(__file__).resolve().parents[1]
tok = (R/"design/tokens.css").read_text(); comp = (R/"design/prototype/components.css").read_text()
sprite = (R/"design/icons/sprite.svg").read_text()
logo = (R/"design/brand/svg/campuscore-lockup-horizontal-dark.svg").read_text()
tile = (R/"design/brand/svg/campuscore-mark-tile.svg").read_text().replace('id="','id="t').replace('url(#','url(#t')
rows = list(csv.DictReader(open(R/"docs/spec/FEATURE_CATALOGUE.csv", encoding="utf-8")))
mods = {}
for r in rows: mods.setdefault((r["module"], r["module_name"]), []).append(r)
def ic(n, c=""): return f'<svg class="ic {c}" aria-hidden="true"><use href="#i-{n}"/></svg>'
def chip(t, k="neutral", dot=True): return f'<span class="chip {k}">{"<i class=dot></i>" if dot else ""}{t}</span>'
def kpi(l, i, v, d, k=""): return f'<div class="card kpi"><div class="l">{ic(i,"sm")}{l}</div><div class="v">{v}</div><div class="d {k}">{d}</div></div>'
def head(t, p, acts="", crumb=""): return f'<div class="ph"><div><div class="crumb">{crumb}</div><h1>{t}</h1><p>{p}</p></div><div class="row">{acts}</div></div>'
def table(cols, data, num=()):
    th = "".join(f'<th class="{"num" if i in num else ""}">{c}</th>' for i, c in enumerate(cols))
    tr = "".join("<tr>"+"".join(f'<td class="{"num" if i in num else ""}">{c}</td>' for i, c in enumerate(r))+"</tr>" for r in data)
    return f'<div class="tablewrap"><table><thead><tr>{th}</tr></thead><tbody>{tr}</tbody></table></div>'
def who(n, s=""): return f'<div class="row"><span class="avatar">{"".join(w[0] for w in n.split()[:2])}</span><div><b>{n}</b><div class="muted sm">{s}</div></div></div>'
NAV = [("Platform", [("console","server","Tenants","14"),("tenant","school","Tenant 360",""),("release","package","Releases","")]),
       ("School", [("dashboard","home","Control tower",""),("students","users","Students","1,248"),("attendance","calendar-check","Attendance",""),("idstudio","id-card","ID Studio",""),("setup","list-check","Setup flow",""),("reports","chart","Report library","")]),
       ("Money", [("fees","coins","Fee counter","7"),("cashier","banknote","Cashier desk",""),("handover","wallet","Handover inbox","1"),("finance","vault","My private finance","")]),
       ("AI and system", [("copilot","sparkle","AI Copilot",""),("security","shield","Security",""),("sync","sync","Sync centre","3"),("branding","palette","Branding studio",""),("modules","layers","Modules",str(len(rows)))]),
       ("Mobile", [("parent","phone","Parent app (EN)",""),("parent-ur","globe","Parent app (UR)",""),("teacher","cap","Teacher app","")])]
def nav():
    out = ""
    for h, items in NAV:
        out += f'<div class="nav-h">{h}</div>'+"".join(f'<a href="#{k}" data-nav="{k}">{ic(i)}<span>{t}</span>{f"<span class=n>{n}</span>" if n else ""}</a>' for k,i,t,n in items)
    return f'<nav class="nav" aria-label="Primary">{out}</nav>'
# ---- screens
S = {}
S["console"] = head("Tenants","Every school on the platform. Only Super Admin creates tenants, branches and Tenant Admins.",'<button class="btn">'+ic("download","sm")+'Export</button><button class="btn pri">'+ic("plus","sm")+'Invite school</button>',"Platform / Tenants") + \
 '<div class="grid g4">'+kpi("Active tenants","school","14","+2 this month","up")+kpi("In trial","clock","6","2 expiring in 3 days","dn")+kpi("Devices online","laptop","212","of 240 leased")+kpi("Sync lag p95","sync","1.8 s","Within 5 s target","up")+'</div><div style="height:16px"></div>' + \
 '<div class="card flush"><div class="hd"><h3>All tenants</h3><div class="seg" role="group" aria-label="Filter"><button aria-pressed="true">All</button><button aria-pressed="false">Trial</button><button aria-pressed="false">Paid</button><button aria-pressed="false">Locked</button></div></div><div class="bd">' + \
 table(["School","Plan","Lifecycle","Branches","Devices","Trial ends"],[
  [who("Al-Noor Public School","Lahore"),"Growth",chip("Active","ok"),"3","41 / 50","—"],
  [who("Iqra Grammar Academy","Karachi"),"Core",chip("Trial · day 11 / 14","warn"),"1","6 / 10","3 Dec"],
  [who("Beaconlight Campus","Islamabad"),"Core",chip("Grace · 2 days left","bad"),"2","9 / 10","Ended"],
  [who("Roshan Education Trust","Peshawar"),"Enterprise",chip("Active","ok"),"7","88 / 100","—"],
  [who("Faisal Model School","Faisalabad"),"Core",chip("Locked","lock"),"1","0 / 10","Ended"],
  [who("Sunrise Montessori","Multan"),"Starter",chip("Invited","info"),"1","0 / 5","Not started"]],(3,4))+'</div></div>'
S["tenant"] = head("Iqra Grammar Academy","Tenant 360: lifecycle, entitlements, devices and the audit trail in one place.",'<button class="btn">Extend trial</button><button class="btn danger">Pause</button>',"Platform / Tenants / Iqra Grammar") + \
 '<div class="banner warn">'+ic("clock")+'<div><b>Trial ends in 3 days (14-day trial, 3-day grace)</b>Extending is audited with a reason. Data stays read-only during grace, then locks.</div></div>' + \
 '<div class="tabs" role="tablist"><a aria-current="true" href="#tenant">Overview</a><a href="#tenant">Entitlements</a><a href="#tenant">Branches</a><a href="#tenant">Devices</a><a href="#tenant">Billing</a><a href="#tenant">Audit</a></div>' + \
 '<div class="grid g-main"><div class="grid"><div class="card"><div class="hd"><h3>Trial state machine</h3></div><div class="bd"><div class="row" style="flex-wrap:wrap;gap:8px">'+" ".join([chip("invited","neutral"),chip("active","ok"),chip("expiring","warn"),chip("grace","bad"),chip("locked","lock"),chip("converted","info")])+'</div><p class="sec sm" style="margin-top:12px">Current: <b>expiring</b>. Next automatic transition: grace on 3 Dec 23:59 PKT.</p><div class="bar"><i style="width:79%"></i></div><p class="muted sm">Day 11 of 14</p></div></div>' + \
 '<div class="card flush"><div class="hd"><h3>Entitlements</h3></div><div class="bd">'+table(["Capability","Limit","Used"],[["Students","1,500","1,248"],["Branches","2","1"],["Devices","10","6"],["SMS credits","5,000","1,902"],["Online portal",chip("Enabled","ok"),""]],(1,2))+'</div></div></div>' + \
 '<div class="card"><div class="hd"><h3>Audit trail</h3>'+chip("Hash chain verified","ok")+'</div><div class="bd"><ul class="timeline"><li><b>Trial extended +3 days</b><div class="muted sm">platform_billing · 1 Dec 10:12</div></li><li><b>Tenant Admin invited</b><div class="muted sm">super_admin · 18 Nov 09:40</div></li><li><b>Branch “Main” created</b><div class="muted sm">super_admin · 18 Nov 09:38</div></li><li><b>Tenant created</b><div class="muted sm">super_admin · 18 Nov 09:30</div></li></ul></div></div></div>'
S["release"] = head("Releases","Staged rollout by ring with a one-click rollback. Signed artefacts only.",'<button class="btn pri">'+ic("upload","sm")+'Publish build</button>',"Platform / Releases") + \
 '<div class="card flush"><div class="bd">'+table(["Version","Channel","Ring","Adoption","Status"],[["8.0.3","stable","All",'<div class="bar" style="width:120px"><i style="width:64%"></i></div>',chip("Rolling out","info")],["8.0.2","stable","All",'<div class="bar" style="width:120px"><i style="width:36%"></i></div>',chip("Current","ok")],["8.1.0-rc1","beta","Pilot",'<div class="bar" style="width:120px"><i style="width:12%"></i></div>',chip("Canary","warn")]])+'</div></div>'
S["dashboard"] = head("Good morning, Ms. Saira","Al-Noor Public School · Main Campus · Tuesday 2 December",'<button class="btn">'+ic("filter","sm")+'Today</button><button class="btn pri">'+ic("plus","sm")+'Quick action</button>',"School / Control tower") + \
 '<div class="grid g4">'+kpi("Attendance today","calendar-check","94.2%","▲ 1.1 pts vs last week","up")+kpi("Fees collected today","coins","Rs 842,500","▲ 12% vs same day","up")+kpi("Outstanding dues","wallet","Rs 4.31M","312 families","dn")+kpi("Open tasks","check","9","2 need approval")+'</div><div style="height:16px"></div>' + \
 '<div class="grid g-main"><div class="card"><div class="hd"><h3>Needs your attention</h3></div><ul class="list"><li>'+ic("alert")+'<div><b>7 fee waivers waiting for approval</b><div class="muted sm">Accountant · oldest 2 days</div></div><span class="sp"></span><button class="btn sm">Review</button></li><li>'+ic("users")+'<div><b>Class 7-B has no attendance yet</b><div class="muted sm">Teacher: Mr. Hamza · due 09:15</div></div><span class="sp"></span><button class="btn sm">Nudge</button></li><li>'+ic("cloud-off")+'<div><b>Front desk PC offline 38 min</b><div class="muted sm">12 changes queued, nothing lost</div></div><span class="sp"></span><button class="btn sm">Open</button></li></ul></div>' + \
 '<div class="card"><div class="hd"><h3>System health</h3></div><div class="bd"><div class="row"><span class="chip ok"><i class="dot"></i>Cloud connected</span></div><div class="field" style="margin-top:14px"><div class="row sm"><span>Edge node</span><span class="sp"></span><b>Online</b></div><div class="row sm"><span>Pending sync</span><span class="sp"></span><b>0</b></div><div class="row sm"><span>Last backup</span><span class="sp"></span><b>02:00 today</b></div></div></div></div></div>'
S["students"] = head("Students","1,248 enrolled across 38 sections. Search works offline.",'<button class="btn">'+ic("upload","sm")+'Import</button><button class="btn pri">'+ic("plus","sm")+'Admit student</button>',"School / Students") + \
 '<div class="card flush"><div class="hd"><div class="search" style="max-width:360px">'+ic("search","sm")+'<input aria-label="Search students" placeholder="Name, GR no., guardian phone"><span class="kbd">/</span></div>'+chip("Works offline","ok")+'</div><div class="bd">' + \
 table(["Student","GR no.","Class","Guardian","Fees","Attendance"],[[who("Ayesha Khan","Girl"),"GR-2041","7-B","0300-1234567",chip("Paid","ok"),"97%"],[who("Hassan Raza","Boy"),"GR-2042","7-B","0321-7654321",chip("Due Rs 12,000","warn"),"91%"],[who("Maryam Siddiqui","Girl"),"GR-1190","9-A","0333-1112223",chip("Paid","ok"),"99%"],[who("Bilal Ahmed","Boy"),"GR-0877","10-C","0345-9988776",chip("Overdue Rs 36,500","bad"),"82%"],[who("Zainab Ali","Girl"),"GR-2210","KG-A","0301-5556677",chip("Paid","ok"),"95%"]],(5,))+'</div></div>'
S["fees"] = head("Fee counter","Fast collection with a printed receipt. Works offline; the ledger is append-only.",'<span class="chip ok"><i class="dot"></i>Offline-safe</span>',"School / Fees") + \
 '<div class="grid g-main"><div class="card"><div class="hd"><h3>Hassan Raza · 7-B</h3>'+chip("2 vouchers due","warn")+'</div><div class="bd">'+table(["Item","Due","Amount"],[["Tuition · November","30 Nov","Rs 9,500"],["Transport · November","30 Nov","Rs 2,500"],["Late fee","—","Rs 0"]],(2,))+ \
 '<div class="row" style="margin-top:16px"><div class="field sp" style="margin:0"><label>Amount received</label><input class="input" value="12,000" aria-label="Amount received"></div><div class="field sp" style="margin:0"><label>Method</label><select class="input"><option>Cash</option><option>JazzCash</option><option>Bank transfer</option></select></div></div></div></div>' + \
 '<div class="card"><div class="hd"><h3>Receipt preview</h3></div><div class="bd"><div class="row"><span class="logo avatar">A</span><div><b>Al-Noor Public School</b><div class="muted sm">Receipt RC-2025-004871</div></div></div><hr style="border:0;border-top:1px dashed var(--cc-border-strong);margin:14px 0"><div class="row sm"><span>Tuition</span><span class="sp"></span>9,500</div><div class="row sm"><span>Transport</span><span class="sp"></span>2,500</div><div class="row" style="margin-top:8px"><b>Total</b><span class="sp"></span><b>Rs 12,000</b></div><div class="row" style="margin-top:16px"><button class="btn pri sp" style="justify-content:center">'+ic("receipt","sm")+'Collect and print</button></div><p class="help">Corrections are made by reversal entries, never by editing.</p></div></div></div>'
cls = [("Ayesha Khan","p"),("Hassan Raza","a"),("Maryam Siddiqui","p"),("Bilal Ahmed","l"),("Zainab Ali","p"),("Usman Tariq","p")]
S["attendance"] = head("Attendance · Class 7-B","Tap a status. Saved on this device first, synced when online.",'<button class="btn pri">'+ic("check","sm")+'Submit register</button>',"School / Attendance") + \
 '<div class="banner info">'+ic("info")+'<div><b>Marks and attendance never auto-merge</b>If two devices disagree you will see a review card, not a silent overwrite.</div></div><div class="card"><ul class="list">' + \
 "".join(f'<li>{who(n,"Roll "+str(i+1))}<span class="sp"></span><div class="att" style="width:230px"><span class="{k if k=="p" else ""}">P</span><span class="{k if k=="a" else ""}">A</span><span class="{k if k=="l" else ""}">L</span><span>E</span></div></li>' for i,(n,k) in enumerate(cls)) + '</ul></div>'
def phone(inner, tab, rtl=False, tabs=None):
    t = tabs or [("home","Home"),("coins","Fees"),("calendar-check","Attendance"),("message","Messages")]
    tb = "".join(f'<a href="#" {"aria-current=page" if i==tab else ""}>{ic(n)}{l}</a>' for i,(n,l) in enumerate(t))
    return f'<div class="phone" {"dir=rtl" if rtl else ""}><div class="sb"><span>9:41</span><span>●●● ▮</span></div>{inner}<div class="tabbar">{tb}</div></div>'
S["parent"] = head("Parent app","Guardian view, English. One login for all children.","", "Mobile / Parent") + '<div class="cols">' + phone(
 '<div class="hdr"><div class="sm" style="opacity:.8">Welcome back</div><b style="font-size:20px">Mr. Raza</b><div class="row" style="margin-top:12px"><span class="chip" style="background:rgba(255,255,255,.16);color:#fff">Hassan · 7-B</span><span class="chip" style="background:rgba(255,255,255,.16);color:#fff">Ayesha · 4-A</span></div></div><div class="body"><div class="card kpi"><div class="l">'+ic("coins","sm")+'Fee due</div><div class="v">Rs 12,000</div><div class="d">Due 10 Dec · Hassan</div><button class="btn pri" style="width:100%;justify-content:center;margin-top:10px">Pay with JazzCash</button></div><div class="card kpi"><div class="l">'+ic("calendar-check","sm")+'Attendance this month</div><div class="v">91%</div><div class="bar"><i style="width:91%"></i></div></div><div class="card"><div class="hd"><h3>Latest notice</h3></div><div class="bd sm">Winter break starts 22 December. School reopens 5 January.</div></div></div>',0) + \
 phone('<div class="hdr"><b style="font-size:18px">Fees</b></div><div class="body"><div class="banner warn">'+ic("clock")+'<div><b>Offline</b>Showing the last synced balance (2 h ago).</div></div><div class="card"><ul class="list"><li><div><b>November tuition</b><div class="muted sm">Hassan</div></div><span class="sp"></span><b>9,500</b></li><li><div><b>Transport</b><div class="muted sm">Hassan</div></div><span class="sp"></span><b>2,500</b></li></ul></div></div>',1) + '</div>'
S["parent-ur"] = head("والدین ایپ","اردو، دائیں سے بائیں۔ وہی ڈیٹا، وہی اجازتیں۔","", "Mobile / Parent / Urdu") + '<div class="cols">' + phone(
 '<div class="hdr"><div class="sm" style="opacity:.8">خوش آمدید</div><b style="font-size:20px">جناب رضا</b></div><div class="body"><div class="card kpi"><div class="l">'+ic("coins","sm")+'واجب الادا فیس</div><div class="v">Rs 12,000</div><div class="d">آخری تاریخ ۱۰ دسمبر</div><button class="btn pri" style="width:100%;justify-content:center;margin-top:10px">جاز کیش سے ادائیگی</button></div><div class="card kpi"><div class="l">'+ic("calendar-check","sm")+'اس ماہ حاضری</div><div class="v">۹۱٪</div><div class="bar"><i style="width:91%"></i></div></div></div>',0,True,[("home","ہوم"),("coins","فیس"),("calendar-check","حاضری"),("message","پیغامات")]) + '</div>'
S["teacher"] = head("Teacher app","Marks, attendance and homework in under a minute.","","Mobile / Teacher") + '<div class="cols">' + phone(
 '<div class="hdr"><b style="font-size:18px">Mr. Hamza</b><div class="sm" style="opacity:.85">Next: 7-B · Mathematics · 09:40</div></div><div class="body"><div class="card"><div class="hd"><h3>Today</h3></div><ul class="list"><li><span class="chk on">'+ic("check","sm")+'</span><div><b>7-B attendance</b><div class="muted sm">Submitted</div></div></li><li><span class="chk"></span><div><b>9-A marks entry</b><div class="muted sm">Quiz 3 · due today</div></div></li><li><span class="chk"></span><div><b>Homework · Chapter 5</b><div class="muted sm">7-B, 7-C</div></div></li></ul></div><button class="btn pri" style="justify-content:center">'+ic("plus","sm")+'Quick attendance</button></div>',0,False,[("home","Today"),("users","Classes"),("edit","Marks"),("message","Chat")]) + '</div>'
S["idstudio"] = head("ID Studio","Design once, print any size. Cards carry a sealed QR credential, never raw personal data.",'<button class="btn">'+ic("eye","sm")+'Preview</button><button class="btn pri">'+ic("printer","sm")+'Print batch</button>',"School / ID Studio") + \
 '<div class="grid g-main"><div class="card"><div class="hd"><h3>Canvas</h3><div class="seg"><button aria-pressed="true">Landscape</button><button aria-pressed="false">Portrait</button></div></div><div class="bd"><div class="canvas"><div class="row" style="gap:28px;flex-wrap:wrap;justify-content:center">' + \
 '<div class="idcard"><div class="band">'+tile.replace('<svg','<svg width="24" height="24"',1)+'AL-NOOR PUBLIC SCHOOL</div><div class="photo">'+ic("user","lg")+'</div><div class="info"><b>Ayesha Khan</b>Class 7-B · GR-2041<br>Guardian: 0300-1234567<br>Valid to Mar 2026</div><svg class="qrs" viewBox="0 0 10 10"><rect width="10" height="10" fill="#fff"/><path d="M0 0h4v4H0zM6 0h4v4H6zM0 6h4v4H0zM5 5h1v1H5zM7 6h3v1H7zM6 8h2v2H6zM9 8h1v2H9z" fill="#0D1F1B"/></svg><div class="foot">SCAN TO VERIFY · CC8</div></div>' + \
 '<div class="idcard portrait"><div class="band">AL-NOOR</div><div class="photo" style="left:62px;top:60px;width:80px;height:98px">'+ic("user","lg")+'</div><div class="info" style="left:12px;top:172px;text-align:center"><b>Hassan Raza</b>7-B · GR-2042</div><div class="foot">STUDENT</div></div></div></div></div></div>' + \
 '<div class="card"><div class="hd"><h3>Settings</h3></div><div class="bd"><div class="field"><label>Template</label><select class="input"><option>Modern emerald</option><option>Classic</option></select></div><div class="field"><label>Paper</label><select class="input"><option>A4 · 10-up (CR80)</option><option>PVC printer</option></select></div><div class="field"><label>Credential validity</label><input class="input" value="Until 31 Mar 2026"><span class="help">Revocation is checked when online; stale offline cards show a warning.</span></div><div class="row">'+chip("Bleed 3 mm","info")+chip("Safe zone ok","ok")+'</div></div></div></div>'
S["sync"] = head("Sync centre","Nothing is lost. Every queued change, every conflict, in plain language.",'<button class="btn pri">'+ic("sync","sm")+'Sync now</button>',"School / Sync") + \
 '<div class="grid g4">'+kpi("Queued changes","cloud-off","12","Oldest 38 min")+kpi("Last sync","sync","2 min ago","Cloud reachable","up")+kpi("Conflicts","alert","1","Needs a person","dn")+kpi("Device lease","key","Valid","Renews in 6 days","up")+'</div><div style="height:16px"></div>' + \
 '<div class="card flush"><div class="hd"><h3>Review needed</h3></div><div class="bd">'+table(["Record","Local","Cloud","Action"],[["Attendance · 7-B · 2 Dec","Hassan: Late","Hassan: Absent",'<button class="btn sm">Choose</button>']])+'</div></div><div style="height:16px"></div>'+'<div class="card flush"><div class="hd"><h3>Outbox</h3></div><div class="bd">'+table(["Operation","Kind","State"],[["fee.receipt.create","Money · append-only",chip("Queued","warn")],["attendance.mark","Needs review rule",chip("Queued","warn")],["student.note.add","Mergeable",chip("Synced","ok")]])+'</div></div>'
S["branding"] = head("Branding studio","Tenant identity is runtime data. Colour, logo and Urdu name apply to the app, receipts and ID cards.",'<button class="btn pri">Save and publish</button>',"School / Branding") + \
 '<div class="grid g2"><div class="card"><div class="hd"><h3>Identity</h3></div><div class="bd"><div class="field"><label>School name</label><input class="input" value="Al-Noor Public School"></div><div class="field"><label>نام (اردو)</label><input class="input urdu" dir="rtl" value="النور پبلک اسکول"></div><div class="field"><label>Brand colour</label><div class="row"><span class="sw" style="background:#0F8A70"></span><span class="sw" style="background:#1C5FA8"></span><span class="sw" style="background:#8A2A5B"></span><span class="sw" style="background:#B6761B"></span><input class="input" value="#0F8A70" style="max-width:130px"></div><span class="help">Contrast checked: 4.9:1 on white, passes AA.</span></div></div></div>' + \
 '<div class="card"><div class="hd"><h3>Live preview</h3></div><div class="bd"><div class="canvas"><div class="idcard"><div class="band">AL-NOOR PUBLIC SCHOOL</div><div class="photo">'+ic("user","lg")+'</div><div class="info"><b>Student name</b>Class · GR no.</div><div class="foot">POWERED BY CAMPUSCORE</div></div></div></div></div></div>'
sys.path.insert(0, str(R/"tools"))
import proto_v9
S.update(proto_v9.screens(dict(ic=ic, chip=chip, kpi=kpi, head=head, table=table, who=who)))
S["dashboard"] += proto_v9.EXTRA_DASH
S["attendance"] += proto_v9.heat_html()
from acceptance_packs import PACKS
def mod_cards():
    out = ""
    for (c, n), fs in sorted(mods.items()):
        p0 = sum(1 for f in fs if f["priority"] == "P0")
        out += f'<a class="card kpi" href="#m-{c}" style="text-decoration:none;color:inherit"><div class="l"><span class="pill-tier">{c}</span>{html.escape(n)}</div><div class="v">{len(fs)}</div><div class="d">{p0} day-one</div></a>'
    return out
S["modules"] = head("Modules",f"{len(rows)} features in {len(mods)} modules. Every feature has a release, offline tier, persona and acceptance pack.",'<button class="btn">'+ic("download","sm")+'Catalogue CSV</button>',"School / Modules") + f'<div class="grid g4">{mod_cards()}</div>'

TIER = {"T1":"t1","T2":"t2","T3":"t3"}
for (c, n), fs in sorted(mods.items()):
    rel = {k: sum(1 for f in fs if f["release"] == k) for k in ["R1","R2","R3","R4","R5"]}
    rowsx = [[f'<b>{f["id"]}</b>', f'<b>{html.escape(f["name"])}</b><div class="muted sm">{html.escape(f["description"])}</div>', f["release"], f'<span class="pill-tier {TIER[f["offline_tier"]]}">{f["offline_tier"]}</span>', f["priority"], html.escape(f["persona"])] for f in fs]
    packs = "".join(f"<li>{html.escape(x)}</li>" for x in PACKS.get(c, []))
    S[f"m-{c}"] = head(html.escape(n), f"{len(fs)} features in module {c}. " + " · ".join(f"{k} {v}" for k, v in rel.items() if v), '<a class="btn" href="#modules">'+ic("layers","sm")+'All modules</a>', f"School / Modules / {c}") + \
      '<div class="grid g-main"><div class="card flush"><div class="hd"><h3>Features</h3></div><div class="bd">' + table(["ID","Feature","Rel","Tier","Pri","Persona"], rowsx) + '</div></div>' + \
      '<div class="card"><div class="hd"><h3>Module acceptance pack</h3></div><div class="bd"><ol class="sm" style="padding-inline-start:18px;margin:0">' + packs + '</ol><p class="help">Plus the universal definition of done.</p></div></div></div>'

labels = {k:t for _,its in NAV for k,_,t,_ in its}
secs = "".join(f'<section id="s-{k}" data-screen="{k}" hidden>{v}</section>' for k,v in S.items())
js = """
const app=document.querySelector('.app');
function go(){const k=(location.hash||'#console').slice(1);document.querySelectorAll('[data-screen]').forEach(s=>s.hidden=s.dataset.screen!==k);
const nk=k.startsWith('m-')?'modules':k;document.querySelectorAll('[data-nav]').forEach(a=>{if(a.dataset.nav===nk)a.setAttribute('aria-current','page')});
document.querySelectorAll('[data-nav]').forEach(a=>{if(a.dataset.nav!==nk)a.removeAttribute('aria-current')});
document.title=(labels[k]||k.toUpperCase())+' · CampusCore';if(window.initScreens)initScreens();app.classList.remove('open');document.documentElement.dir=(k==='parent-ur')?'rtl':document.documentElement.dir;scrollTo(0,0)}
const labels=%s;addEventListener('hashchange',go);
document.getElementById('theme').onclick=()=>{const d=document.documentElement;d.dataset.theme=d.dataset.theme==='dark'?'light':'dark'};
document.getElementById('menu').onclick=()=>app.classList.toggle('open');
""" % __import__("json").dumps(labels)
js += proto_v9.JS + "\ngo();"
page = f'''<!doctype html><html lang="en" data-theme="light"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>CampusCore</title>
<style>{tok}\n{comp}\n{proto_v9.CSS}</style></head><body>{sprite}
<div class="demo">Interactive design prototype · sample data only · not production</div>
<div class="app"><aside class="side"><div class="brand">{logo}</div><div class="tenant"><span class="logo">A</span><div><b>Al-Noor Public School</b><small>Main Campus</small></div></div>{nav()}</aside>
<div class="main"><header class="top"><button id="menu" class="iconbtn menu-btn" aria-label="Menu">{ic("menu")}</button><div class="search">{ic("search","sm")}<input aria-label="Search everything" placeholder="Search students, receipts, staff"><span class="kbd hide-sm">Ctrl K</span></div><span class="sp"></span><span class="chip ok hide-sm"><i class="dot"></i>Synced</span><button class="iconbtn" aria-label="Notifications">{ic("bell")}</button><button id="theme" class="iconbtn" aria-label="Toggle theme">{ic("moon")}</button><span class="avatar">SA</span></header>
<main class="page">{secs}</main></div></div><div id="toast" class="toast" role="status" aria-live="polite"></div><script>{js}</script></body></html>'''
(R/"design/prototype/index.html").write_text(page, encoding="utf-8")
print("prototype", len(page)//1024, "KB;", len(S), "screens")
