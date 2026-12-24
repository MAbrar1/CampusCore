"""v9 prototype screens: AI copilot, cashier desk, handover inbox, owner private finance, setup flow, report library, security,
student directory, quick fee counter and dashboard/attendance additions. Imported by build_prototype.py. Sample data only."""

NAV_SCHOOL_V9 = [("copilot", "sparkle", "AI Copilot", ""), ("cashier", "banknote", "Cashier desk", ""), ("handover", "wallet", "Handover inbox", "1"),
                 ("finance", "vault", "My private finance", ""), ("setup", "list-check", "Setup flow", ""), ("reports", "chart", "Report library", ""), ("security", "shield", "Security", "")]

CSS = """
/* v9 additions */
.cpcard{display:flex;flex-direction:column}.cpcard .chat{flex:1;min-height:320px;max-height:560px;align-content:start}
.card>.hd{flex-wrap:wrap}.card>.hd .row{flex-wrap:wrap}.msg{min-width:0}
.chat{display:grid;gap:12px;padding:16px 18px;max-height:460px;overflow:auto;background:var(--cc-bg-subtle);border-radius:0 0 16px 16px}
.msg{max-width:min(620px,92%);padding:10px 14px;border-radius:14px;font-size:14px;line-height:1.55;overflow-wrap:anywhere}
.msg.me{justify-self:end;background:var(--cc-bg-brand);color:var(--cc-text-inverse);border-end-end-radius:4px}
.msg.bot{justify-self:start;background:var(--cc-bg-surface);border:1px solid var(--cc-border-default);border-end-start-radius:4px}
.msg .src{display:flex;flex-wrap:wrap;gap:6px;margin-top:8px}
.msg table{margin-top:8px;font-size:12.5px}.msg th,.msg td{padding:6px 10px}
.composer{display:flex;gap:8px;padding:12px 18px 16px;border-top:1px solid var(--cc-border-default);flex-wrap:wrap}
.composer .input{flex:1;min-width:180px}
.qchips{display:flex;gap:8px;flex-wrap:wrap}.qchip{border:1px solid var(--cc-border-default);background:var(--cc-bg-surface);border-radius:999px;padding:7px 13px;font:600 12.5px var(--cc-font);min-height:36px}
.qchip:hover{background:var(--cc-bg-brand-subtle);border-color:var(--cc-emerald-300)}.qchip[aria-pressed=true]{background:var(--cc-bg-brand-subtle);color:var(--cc-text-brand);border-color:var(--cc-emerald-400)}
.plan{border:1.5px dashed var(--cc-border-strong);border-radius:12px;padding:12px;margin-top:8px;background:var(--cc-bg-subtle)}
.kv{display:flex;justify-content:space-between;gap:12px;padding:8px 0;border-bottom:1px solid var(--cc-border-subtle);font-size:13.5px}.kv:last-child{border:0}.kv b{font-variant-numeric:tabular-nums}
.big{font:700 34px/1.1 var(--cc-font-display);letter-spacing:-.8px;font-variant-numeric:tabular-nums}
.hm{display:grid;grid-template-columns:110px repeat(20,minmax(14px,1fr));gap:3px;align-items:center;font-size:11.5px;overflow-x:auto;min-width:0}
.hm i{display:block;aspect-ratio:1;border-radius:4px;min-width:14px;background:var(--cc-status-success-bg)}.hm i.a{background:var(--cc-status-danger)}.hm i.l{background:var(--cc-gold-500)}.hm i.h{background:var(--cc-bg-sunken)}
.hm span{white-space:nowrap;color:var(--cc-text-secondary)}
.toast{position:fixed;inset-inline-end:20px;bottom:20px;background:var(--cc-bg-inverse);color:#fff;border-radius:12px;padding:12px 16px;font-size:13.5px;box-shadow:var(--cc-elev-3);z-index:50;max-width:min(380px,calc(100vw - 40px));opacity:0;transform:translateY(8px);pointer-events:none;transition:all var(--cc-motion-base) var(--cc-ease)}
.toast.show{opacity:1;transform:none}
.step{display:flex;gap:14px;align-items:flex-start;padding:14px 18px;border-bottom:1px solid var(--cc-border-subtle)}.step:last-child{border:0}
.step .num{width:30px;height:30px;border-radius:50%;display:grid;place-items:center;font:700 13px var(--cc-font);background:var(--cc-bg-sunken);color:var(--cc-text-secondary);flex:none}
.step.done .num{background:var(--cc-bg-brand);color:#fff}.step.next{background:var(--cc-bg-brand-subtle)}
.step label{display:flex;gap:10px;align-items:flex-start;cursor:pointer;flex:1}.step input[type=checkbox]{width:20px;height:20px;margin-top:2px;accent-color:var(--cc-bg-brand)}
.meter{height:12px;background:var(--cc-bg-sunken);border-radius:99px;overflow:hidden}.meter i{display:block;height:100%;background:linear-gradient(90deg,var(--cc-emerald-500),var(--cc-emerald-700));transition:width var(--cc-motion-base)}
.str{display:grid;grid-template-columns:repeat(4,1fr);gap:4px}.str i{height:6px;border-radius:99px;background:var(--cc-bg-sunken)}.str i.on1{background:var(--cc-status-danger)}.str i.on2{background:var(--cc-gold-500)}.str i.on3{background:var(--cc-emerald-500)}
.lockbox{display:grid;place-items:center;text-align:center;gap:12px;padding:44px 18px}.lockbox .ic{width:44px;height:44px;color:var(--cc-text-brand)}
.bulk{display:flex;gap:10px;align-items:center;flex-wrap:wrap;padding:10px 18px;background:var(--cc-bg-brand-subtle);color:var(--cc-text-brand);font-weight:600}
.catbar{display:grid;grid-template-columns:110px 1fr 90px;gap:10px;align-items:center;font-size:13px;margin:8px 0}
.star{border:0;background:none;font-size:18px;line-height:1;min-width:36px;min-height:36px;color:var(--cc-text-muted)}.star[aria-pressed=true]{color:var(--cc-gold-500)}
.rail{display:grid;gap:16px;align-content:start}
.tabs button{padding:11px 14px;border:0;background:none;color:var(--cc-text-secondary);font-weight:600;font-size:13.5px;border-bottom:2px solid transparent;white-space:nowrap}.tabs button[aria-selected=true]{color:var(--cc-text-brand);border-color:var(--cc-bg-brand)}
@media (max-width:560px){.hm{grid-template-columns:84px repeat(20,14px)}.catbar{grid-template-columns:84px 1fr 70px}.big{font-size:28px}}
"""


def screens(h):
    ic, chip, kpi, head, table, who = h["ic"], h["chip"], h["kpi"], h["head"], h["table"], h["who"]
    S = {}

    # ------------------------------------------------------------------ AI Copilot
    skills = ["Who has fee due in 7-B?", "Total dues school-wide", "Lowest attendance this month", "Hassan Raza", "7-B کی فیس باقی کس کی ہے؟", "7-B ki fees baqaya kis ki hai?", "Send fee reminders to 7-B defaulters", "Show Class 9-A dues"]
    S["copilot"] = head("AI Copilot", "Ask in English, Urdu or Roman Urdu. Answers come from the records you may see, with sources. Actions are prepared, never executed without you.",
                        '<span class="chip info"><i class="dot"></i>Demo: scripted over sample data</span>', "School / AI Copilot") + \
        '<div class="grid g-main"><div class="card cpcard"><div class="hd"><h3>Conversation</h3><div class="row"><span class="sm muted">Asking as</span><select id="cp-role" class="input" style="min-height:36px;width:auto" aria-label="Asking as"><option value="owner">Owner (all data)</option><option value="teacher">Teacher of 7-B (own class only)</option></select></div></div>' + \
        '<div class="chat" id="cp-chat" aria-live="polite"><div class="msg bot">Assalam o Alaikum. I can answer from fees, attendance and student records, and prepare actions for your approval. Try a suggestion on the right, or type your own question.</div></div>' + \
        '<form class="composer" id="cp-form"><input class="input" id="cp-in" aria-label="Ask the copilot" placeholder="Ask anything about your school" autocomplete="off"><button class="iconbtn" type="button" aria-label="Voice input (demo)" title="Voice in production (R-15)">' + ic("mic") + '</button><button class="btn pri" type="submit">' + ic("send", "sm") + 'Ask</button></form></div>' + \
        '<div class="rail"><div class="card"><div class="hd"><h3>Try asking</h3></div><div class="bd"><div class="qchips" id="cp-q">' + "".join(f'<button class="qchip" type="button">{s}</button>' for s in skills) + '</div></div></div>' + \
        '<div class="card"><div class="hd"><h3>Why this answer</h3></div><div class="bd" id="cp-why"><p class="sm muted" style="margin:0">Each answer lists the records and filters used. The model never sees tables; it picks from approved metrics (R-12) and the server adds your tenant, branch and role limits.</p></div></div>' + \
        '<div class="card"><div class="bd sm"><b>Safeguards</b><ul style="margin:8px 0 0;padding-inline-start:18px" class="sec"><li>Mirrors your permissions</li><li>Says it does not know instead of guessing</li><li>Agent never posts money, marks or roles</li><li>Works with AI off: screens stay usable</li></ul></div></div></div></div>'

    # ------------------------------------------------------------------ Cashier desk
    chips = ["Tea", "Stationery", "Cold drink", "Courier", "Repairs", "Fuel", "Other"]
    S["cashier"] = head("Cashier desk", "Counter 1 · Pooja Mehta. Receipts, small expenses and the end-of-day handover in one place. Works offline.",
                        '<span class="chip ok"><i class="dot"></i>Offline-safe</span><button class="btn" type="button" id="cd-reopen">Request reopen</button>', "School / Cashier desk") + \
        '<div class="grid g4">' + kpi("Opening float", "wallet", '<span data-bind="float"></span>', "Given by Principal 08:30") + kpi("Cash received", "coins", '<span data-bind="cash"></span>', '<span data-bind="rcount"></span> receipts · wallet <span data-bind="wallet"></span>', "up") + \
        kpi("Expenses today", "receipt", '<span data-bind="exp"></span>', '<span data-bind="ecount"></span> entries', "dn") + kpi("To hand over", "banknote", '<span data-bind="tohand"></span>', "Float + cash − expenses") + '</div><div style="height:16px"></div>' + \
        '<div class="grid g-main"><div class="grid"><div class="card"><div class="hd"><h3>Add an expense</h3><span class="sm muted" id="cd-lock"></span></div><div class="bd">' + \
        '<div class="qchips" id="cd-cats" role="group" aria-label="Category">' + "".join(f'<button class="qchip" type="button" aria-pressed="{"true" if c=="Tea" else "false"}">{c}</button>' for c in chips) + '</div>' + \
        '<div class="row" style="margin-top:14px;flex-wrap:wrap;align-items:flex-end"><div class="field sp" style="margin:0;min-width:140px"><label for="cd-amt">Amount (Rs)</label><input class="input" id="cd-amt" inputmode="numeric" placeholder="150"></div><div class="field sp" style="margin:0;min-width:180px"><label for="cd-note">Note (optional)</label><input class="input" id="cd-note" placeholder="e.g. staff room tea"></div><button class="btn pri" type="button" id="cd-add">' + ic("plus", "sm") + 'Add</button></div>' + \
        '<div class="qchips" style="margin-top:12px" id="cd-amts" aria-label="Quick amounts">' + "".join(f'<button class="qchip" type="button">{a}</button>' for a in [50, 100, 150, 300, 500]) + '</div><p class="help" id="cd-hint">Above Rs 1,000 needs approval. A bill photo is optional for Tea and required for Repairs.</p></div></div>' + \
        '<div class="card flush"><div class="hd"><h3>Today\'s expenses</h3><span class="chip neutral" id="cd-ecount2"></span></div><div class="bd"><div class="tablewrap"><table><thead><tr><th>Time</th><th>Category</th><th>Note</th><th class="num">Amount</th><th>Status</th></tr></thead><tbody id="cd-rows"></tbody></table></div></div></div></div>' + \
        '<div class="rail"><div class="card"><div class="hd"><h3>Day close</h3><span id="cd-state"></span></div><div class="bd"><div class="kv"><span>Opening float</span><b data-bind="float"></b></div><div class="kv"><span>+ Cash received</span><b data-bind="cash"></b></div><div class="kv"><span>− Expenses</span><b data-bind="exp"></b></div><div class="kv"><span><b>Hand over</b></span><b class="big" style="font-size:22px" data-bind="tohand"></b></div>' + \
        '<button class="btn pri" type="button" id="cd-close" style="width:100%;justify-content:center;margin-top:14px">' + ic("check", "sm") + 'Close day and hand over</button><p class="help" id="cd-slip">One tap creates one handover slip. The Principal is notified to receive it. Pressing twice or retrying offline never makes a second slip.</p></div></div>' + \
        '<div class="card"><div class="hd"><h3>Wallet and bank</h3></div><div class="bd"><div class="kv"><span>JazzCash / Easypaisa</span><b data-bind="wallet"></b></div><p class="help">Non-cash receipts are not handed over as cash. They reconcile to the bank deposit tracker.</p></div></div></div></div>'

    # ------------------------------------------------------------------ Handover inbox + money pulse
    S["handover"] = head("Handover inbox", "Receive the day's cash from each collector. Accept, accept with a difference, or dispute with a reason.",
                         '<div class="row"><span class="sm muted">You are</span><div class="seg" role="group" aria-label="Acting as"><button type="button" aria-pressed="false" data-role="collector">Pooja (collector)</button><button type="button" aria-pressed="true" data-role="principal">Principal</button></div></div>', "School / Handover inbox") + \
        '<div class="grid g4">' + kpi("Cash with collectors", "banknote", '<span data-bind="withcol"></span>', "Counter 1 not yet received", "dn") + kpi("Counters closed", "check", '<span data-bind="closedn"></span>', "of 2 counters") + kpi("Bank balance (synced 09:12)", "database", "Rs 2,418,000", "From deposit tracker") + kpi("Outstanding dues", "wallet", "Rs 4.31M", "312 families") + '</div><div style="height:16px"></div>' + \
        '<div class="grid g-main"><div class="card"><div class="hd"><h3>Pending slip</h3><span id="ho-state"></span></div><div class="bd" id="ho-body"></div></div>' + \
        '<div class="card flush"><div class="hd"><h3>Counters today</h3></div><div class="bd">' + table(["Counter","Collector","State"], [["1", "Pooja Mehta", '<span id="ho-c1"></span>'], ["2", "Imran Qureshi", chip("Closed · received", "ok")]]) + '</div></div></div>'

    # ------------------------------------------------------------------ Owner private finance
    S["finance"] = head("My private finance", "Only you can open this. It is separate from school books and never appears in school exports, audits, support bundles or Super Admin views.",
                        '<button class="btn" type="button" id="pf-lock">' + ic("lock", "sm") + 'Lock now</button>', "School / My private finance") + \
        '<div id="pf-gate" class="card"><div class="lockbox">' + ic("vault") + '<h3 style="margin:0;font:650 18px var(--cc-font-display)">Private vault is locked</h3><p class="sec" style="margin:0;max-width:46ch">Unlock with biometrics or your PIN. Demo PIN is <b>1234</b>. Lose the key and the recovery code and nobody, including the school, can read it.</p><div class="row"><input class="input" id="pf-pin" type="password" inputmode="numeric" maxlength="4" placeholder="PIN" aria-label="PIN" style="width:120px"><button class="btn pri" type="button" id="pf-unlock">Unlock</button></div><span class="help" id="pf-err"></span></div></div>' + \
        '<div id="pf-app" hidden><div class="banner info">' + ic("shield") + '<div><b>Private to you</b>Tenant Admin, Super Admin, support and other users cannot read these rows. The only bridge to school money is an explicit owner draw (PF-07).</div></div>' + \
        '<div class="grid g4">' + kpi("Net worth (tracked)", "pie", '<span data-bind="pf_net"></span>', "All accounts") + kpi("Income this month", "trend-up", '<span data-bind="pf_inc"></span>', "4 sources", "up") + kpi("Spent this month", "receipt", '<span data-bind="pf_exp"></span>', '<span data-bind="pf_ecount"></span> entries', "dn") + kpi("Safe to spend this week", "wallet", '<span data-bind="pf_safe"></span>', "After bills due") + '</div><div style="height:16px"></div>' + \
        '<div class="grid g-main"><div class="grid"><div class="card"><div class="hd"><h3>Add home or personal expense</h3></div><div class="bd"><div class="qchips" id="pf-cats" role="group" aria-label="Category">' + "".join(f'<button class="qchip" type="button" aria-pressed="{"true" if c=="Groceries" else "false"}">{c}</button>' for c in ["Groceries", "Utilities", "Fuel", "Medical", "Children", "Charity", "Other"]) + '</div><div class="row" style="margin-top:14px;flex-wrap:wrap;align-items:flex-end"><div class="field sp" style="margin:0;min-width:140px"><label for="pf-amt">Amount (Rs)</label><input class="input" id="pf-amt" inputmode="numeric" placeholder="2500"></div><div class="field sp" style="margin:0;min-width:160px"><label for="pf-acct">Paid from</label><select class="input" id="pf-acct"></select></div><button class="btn pri" type="button" id="pf-add">' + ic("plus", "sm") + 'Add</button></div></div></div>' + \
        '<div class="card"><div class="hd"><h3>This month by category</h3></div><div class="bd" id="pf-cat"></div></div>' + \
        '<div class="card"><div class="hd"><h3>Ask your private assistant</h3>' + chip("On-device or your consent", "info") + '</div><div class="bd"><div class="row" style="flex-wrap:wrap"><input class="input sp" id="pf-q" aria-label="Ask about your money" placeholder="How much did I spend on fuel?" style="min-width:200px"><button class="btn pri" type="button" id="pf-ask">' + ic("sparkle", "sm") + 'Ask</button></div><div class="qchips" style="margin-top:10px" id="pf-qs">' + "".join(f'<button class="qchip" type="button">{q}</button>' for q in ["How much did I spend on fuel?", "Total spent this month", "What is my net worth?", "Income this month"]) + '</div><div class="plan" id="pf-ans" aria-live="polite" style="display:none"></div></div></div></div>' + \
        '<div class="rail"><div class="card flush"><div class="hd"><h3>Accounts</h3></div><div class="bd" id="pf-accts"></div></div><div class="card"><div class="hd"><h3>Income sources</h3></div><div class="bd"><div class="kv"><span>Owner draw from school</span><b>Rs 200,000</b></div><div class="kv"><span>Shop rent</span><b>Rs 85,000</b></div><div class="kv"><span>Tuition (evening)</span><b>Rs 40,000</b></div><div class="kv"><span>Other</span><b>Rs 15,000</b></div><p class="help">An owner draw posts one entry in school books and one here, linked by reference. Neither side sees the other\'s detail.</p></div></div></div></div></div>'

    # ------------------------------------------------------------------ Setup flow
    steps = [("Campus and branches", "Name, logo, calendar, languages. Only Super Admin creates branches.", 1), ("Classes and sections", "Create classes, sections, capacity and roll-number rules. Rename Class to Grade if you prefer.", 1),
             ("Subjects and class-subject map", "Subjects with theory and practical marks, electives, then map to classes. Gaps are listed.", 1), ("Teachers and workload", "Add staff, assign subjects and class teachers, check weekly load.", 1),
             ("Fee plans and rules", "Heads, instalments, late fee, sibling and staff-child concessions, numbering formats.", 0), ("Students and families", "Import or admit students, link guardians and siblings, capture photos.", 0),
             ("ID cards", "Choose a template, preflight, print the first batch. Cards carry a sealed QR.", 0), ("Attendance", "Choose daily or period-wise, late rule, parent alert rule.", 0),
             ("Communication", "WhatsApp, SMS and app notices, templates, quiet hours, cost caps.", 0), ("Go-live gates", "Parallel run, backups verified, roles trained. Reads the meter above.", 0)]
    S["setup"] = head("Setup flow", "One guided order for the whole school: classes, sections, subjects, teachers, fees, students, ID cards, attendance and communication. Everything is customisable.",
                      '<a class="btn" href="#m-T">' + ic("palette", "sm") + 'Customisation studio</a>', "School / Setup flow") + \
        '<div class="card" style="margin-bottom:16px"><div class="bd"><div class="row" style="flex-wrap:wrap"><div class="sp" style="min-width:220px"><b id="su-pct" style="font-size:20px"></b><div class="sm muted" id="su-next"></div></div></div><div class="meter" style="margin-top:12px" role="progressbar" aria-label="Setup readiness"><i id="su-bar" style="width:0"></i></div></div></div>' + \
        '<div class="grid g-main"><div class="card flush"><div class="bd" id="su-steps">' + "".join(f'<div class="step" data-i="{i}" data-d="{d}"><span class="num">{i+1}</span><label><input type="checkbox" aria-label="Mark {t} done"><span><b>{t}</b><span class="muted sm" style="display:block">{s}</span></span></label></div>' for i, (t, s, d) in enumerate(steps)) + '</div></div>' + \
        '<div class="grid"><div class="card"><div class="hd"><h3>Your words</h3></div><div class="bd"><div class="field"><label for="su-cls">What do you call a class?</label><input class="input" id="su-cls" value="Class"></div><div class="field"><label for="su-sec">What do you call a section?</label><input class="input" id="su-sec" value="Section"></div><div class="plan sm" id="su-ex"></div></div></div>' + \
        '<div class="card"><div class="hd"><h3>Numbering formats</h3></div><div class="bd"><div class="field"><label for="su-fmt">Receipt number format</label><input class="input" id="su-fmt" value="RC-{YYYY}-{SEQ:6}"><span class="help">Tokens: {YYYY} {YY} {BR} {SEQ:n}</span></div><div class="plan sm" id="su-fx"></div></div></div></div></div>'

    # ------------------------------------------------------------------ Report library
    S["reports"] = head("Report library", "Every report by module, with favourites, last run and schedules. Export as PDF, Excel or CSV.",
                        '<a class="btn" href="#m-T">' + ic("plus", "sm") + 'Build a report</a><a class="btn pri" href="#copilot">' + ic("sparkle", "sm") + 'Ask in words</a>', "School / Report library") + \
        '<div class="card flush"><div class="hd"><div class="search" style="max-width:340px">' + ic("search", "sm") + '<input id="rp-q" aria-label="Search reports" placeholder="Search reports"></div><div class="seg" role="group" aria-label="Show" id="rp-seg"><button type="button" aria-pressed="true" data-f="all">All</button><button type="button" aria-pressed="false" data-f="fav">Favourites</button><button type="button" aria-pressed="false" data-f="sch">Scheduled</button></div></div><div class="bd"><div class="tablewrap"><table><thead><tr><th></th><th>Report</th><th>Module</th><th>Last run</th><th>Schedule</th><th></th></tr></thead><tbody id="rp-rows"></tbody></table></div></div></div>'

    # ------------------------------------------------------------------ Security
    S["security"] = head("Security and sessions", "Your school's rules for passwords, sessions and devices. Platform minimums cannot be lowered.",
                         '<button class="btn pri" type="button" id="sc-save">Save with preview</button>', "School / Security") + \
        '<div class="grid g2"><div class="card"><div class="hd"><h3>Policy</h3></div><div class="bd"><div class="field"><label for="sc-idle">Idle timeout</label><select class="input" id="sc-idle"><option>10 minutes</option><option selected>15 minutes</option><option>30 minutes</option></select><span class="help">Platform minimum: 30 minutes maximum.</span></div><div class="field"><label for="sc-lock">Lock after failed sign-ins</label><select class="input" id="sc-lock"><option>3</option><option selected>5</option></select></div><div class="field"><label for="sc-age">Password age</label><select class="input" id="sc-age"><option>60 days</option><option selected>90 days</option><option>Never</option></select></div><div class="field"><label for="sc-ip">IP allow-list (optional)</label><input class="input" id="sc-ip" placeholder="e.g. 203.0.113.0/24"></div><div class="row">' + chip("Two-factor required for admins", "ok") + chip("Passkeys on", "ok") + '</div></div></div>' + \
        '<div class="card"><div class="hd"><h3>Try a new password</h3></div><div class="bd"><div class="field"><label for="sc-pw">New password</label><input class="input" id="sc-pw" type="password" autocomplete="new-password"></div><div class="str" id="sc-str"><i></i><i></i><i></i><i></i></div><p class="help" id="sc-rules" style="margin-top:10px"></p></div></div></div><div style="height:16px"></div>' + \
        '<div class="card flush"><div class="hd"><h3>Active sessions</h3></div><div class="bd"><div class="tablewrap"><table><thead><tr><th>Device</th><th>Place</th><th>Last seen</th><th></th></tr></thead><tbody id="sc-rows"></tbody></table></div></div></div>'

    # ------------------------------------------------------------------ Students (B-16)
    S["students"] = head("Students", "1,248 enrolled across 38 sections. Saved views, bulk actions and quick preview. Search works offline.",
                         '<button class="btn" type="button">' + ic("upload", "sm") + 'Import</button><button class="btn pri" type="button">' + ic("plus", "sm") + 'Admit student</button>', "School / Students") + \
        '<div class="grid g-main"><div class="card flush"><div class="hd"><div class="search" style="max-width:340px">' + ic("search", "sm") + '<input id="sd-q" aria-label="Search students" placeholder="Name, GR no., guardian phone"><span class="kbd">/</span></div>' + chip("Works offline", "ok") + '</div>' + \
        '<div class="tabs" role="tablist" id="sd-tabs" style="padding:8px 18px 0;margin:0"><button role="tab" aria-selected="true" data-v="all">All</button><button role="tab" aria-selected="false" data-v="due">Fee dues</button><button role="tab" aria-selected="false" data-v="new">New</button><button role="tab" aria-selected="false" data-v="photo">No photo</button><button role="tab" aria-selected="false" data-v="docs">Missing docs</button></div>' + \
        '<div class="bulk" id="sd-bulk" hidden><span id="sd-n"></span><span class="sp"></span><button class="btn sm" type="button">ID cards</button><button class="btn sm" type="button">WhatsApp</button><button class="btn sm" type="button">Promote</button><button class="btn sm" type="button">Export</button></div>' + \
        '<div class="bd"><div class="tablewrap"><table><thead><tr><th><input type="checkbox" id="sd-all" aria-label="Select all"></th><th>Student</th><th>Class</th><th>Fees</th><th class="num">Attendance</th></tr></thead><tbody id="sd-rows"></tbody></table></div></div></div>' + \
        '<div class="card"><div class="hd"><h3>Quick preview</h3></div><div class="bd" id="sd-prev"><p class="sm muted" style="margin:0">Select a row to preview.</p></div></div></div>'

    # ------------------------------------------------------------------ Fee counter (C-34)
    S["fees"] = head("Fee counter", "Quick collect: pick the student, tap the exact amount, collect and print. Keyboard: F search · Tab chips · Enter collect.",
                     '<span class="chip ok"><i class="dot"></i>Offline-safe</span><a class="btn" href="#cashier">' + ic("banknote", "sm") + 'Cashier desk</a>', "School / Fees") + \
        '<div class="grid g-main"><div class="card"><div class="hd"><h3>Hassan Raza · 7-B</h3>' + chip("2 vouchers due", "warn") + '</div><div class="bd">' + \
        table(["Item", "Due", "Amount"], [["Tuition · November", "30 Nov", "Rs 9,500"], ["Transport · November", "30 Nov", "Rs 2,500"], ["Late fee", "—", "Rs 0"]], (2,)) + \
        '<p class="sm sec" style="margin:14px 0 6px"><b>Suggested amounts</b></p><div class="qchips" id="fc-chips"><button class="qchip" type="button" data-a="9500">Rs 9,500 tuition</button><button class="qchip" type="button" data-a="12000">Rs 12,000 full balance</button><button class="qchip" type="button" data-a="5000">Rs 5,000 part payment</button></div>' + \
        '<div class="row" style="margin-top:14px;flex-wrap:wrap;align-items:flex-end"><div class="field sp" style="margin:0;min-width:130px"><label for="fc-amt">Amount received</label><input class="input" id="fc-amt" value="12000" inputmode="numeric"></div><div class="field sp" style="margin:0;min-width:130px"><label for="fc-mode">Method</label><select class="input" id="fc-mode"><option>Cash</option><option>JazzCash</option><option>Bank transfer</option></select></div><div class="field sp" style="margin:0;min-width:130px"><label for="fc-tend">Cash tendered</label><input class="input" id="fc-tend" inputmode="numeric" placeholder="e.g. 15000"></div></div><p class="help" id="fc-chg" style="margin-top:8px"></p></div></div>' + \
        '<div class="card"><div class="hd"><h3>Receipt preview</h3></div><div class="bd"><div class="row"><span class="logo avatar">A</span><div><b>Al-Noor Public School</b><div class="muted sm" id="fc-no">Receipt RC-2026-004871</div></div></div><hr style="border:0;border-top:1px dashed var(--cc-border-strong);margin:14px 0"><div class="row sm"><span>Tuition</span><span class="sp"></span>9,500</div><div class="row sm"><span>Transport</span><span class="sp"></span>2,500</div><div class="row" style="margin-top:8px"><b>Total received</b><span class="sp"></span><b id="fc-tot">Rs 12,000</b></div><div class="row" style="margin-top:16px"><button class="btn pri sp" type="button" id="fc-go" style="justify-content:center">' + ic("receipt", "sm") + 'Collect and print</button></div><p class="help">Corrections are made by reversal requests, never by editing (C-35). Cash received here appears on the Cashier desk at once.</p></div></div></div>'
    return S


EXTRA_DASH = ('<div style="height:16px"></div><div class="grid g-main"><div class="card"><div class="hd"><h3>' + "AI daily brief" + '</h3><span class="chip info"><i class="dot"></i>Draft · sources attached</span></div><div class="bd sm" id="db-brief"></div></div>'
              '<div class="card"><div class="hd"><h3>Money pulse</h3></div><div class="bd"><div class="kv"><span>Cash with collectors</span><b data-bind="withcol"></b></div><div class="kv"><span>Pending handovers</span><b data-bind="pending"></b></div><div class="kv"><span>Expenses today</span><b data-bind="exp"></b></div><div class="kv"><span>Fees collected today (all modes)</span><b data-bind="coll"></b></div></div></div></div>')


def heat_html():
    seed = 7
    names = ["Hassan Raza", "Bilal Ahmed", "Sana Iqbal", "Usman Tariq", "Hira Malik", "Ayesha Khan", "Omar Farooq", "Daniyal Shah"]
    weights = [0.12, 0.2, 0.25, 0.14, 0.08, 0.03, 0.02, 0.1]
    out = ""
    for n, w in zip(names, weights):
        out += f"<span>{n}</span>"
        for d in range(20):
            seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
            x = (seed >> 8) % 1000 / 1000
            k = "h" if d in (5, 6, 12, 13, 19) else ("a" if x < w else ("l" if x < w + 0.07 else ""))
            out += f'<i class="{k}" title="{n} day {d+1}"></i>'
    return ('<div style="height:16px"></div><div class="card"><div class="hd"><h3>Month heatmap · Class 7-B and 9-A</h3><div class="row sm"><span class="chip ok">Present</span><span class="chip warn">Late</span><span class="chip bad">Absent</span><span class="chip neutral">Holiday</span></div></div><div class="bd"><div class="hm" role="img" aria-label="Attendance heatmap by student and day">' + out + '</div><p class="help" style="margin-top:12px">Frequent-absentee ranking, class comparison and late analytics (D-16) use the same data. One tap calls or WhatsApps the guardian.</p></div></div>')


JS = r"""
const $=(s,r=document)=>r.querySelector(s),$$=(s,r=document)=>[...r.querySelectorAll(s)];
const fmt=n=>'Rs '+Math.round(n).toLocaleString('en-US');
const toast=m=>{let t=$('#toast');t.textContent=m;t.classList.add('show');clearTimeout(toast.t);toast.t=setTimeout(()=>t.classList.remove('show'),3200)};
const ST={float:5000,rc:[],ex:[{t:'09:12',c:'Stationery',n:'Chart paper',a:450,s:'ok'},{t:'10:40',c:'Tea',n:'Staff room',a:300,s:'ok'},{t:'11:05',c:'Cold drink',n:'Visitors',a:150,s:'ok'}],slip:null,ack:null,role:'principal',n:4871};
for(let i=0;i<18;i++)ST.rc.push({m:'Cash',a:i<17?2300:2900});
for(let i=0;i<4;i++)ST.rc.push({m:'JazzCash',a:6750});
const sum=a=>a.reduce((x,y)=>x+y,0);
const cash=()=>sum(ST.rc.filter(r=>r.m==='Cash').map(r=>r.a)),wallet=()=>sum(ST.rc.filter(r=>r.m!=='Cash').map(r=>r.a));
const exp=()=>sum(ST.ex.filter(e=>e.s==='ok').map(e=>e.a)),tohand=()=>ST.float+cash()-exp();
/* ---------- bindings */
function render(){
 const v={float:fmt(ST.float),cash:fmt(cash()),wallet:fmt(wallet()),exp:fmt(exp()),tohand:fmt(tohand()),rcount:ST.rc.filter(r=>r.m==='Cash').length,ecount:ST.ex.length,
  withcol:fmt(ST.ack&&ST.ack.done?0:tohand()),closedn:(ST.slip?2:1)+'',pending:ST.slip&&!(ST.ack&&ST.ack.done)?'1':'0',coll:fmt(cash()+wallet())};
 $$('[data-bind]').forEach(e=>{const k=e.dataset.bind;if(k in v)e.textContent=v[k]});
 const rows=$('#cd-rows');if(rows){rows.innerHTML=ST.ex.map(e=>`<tr><td>${e.t}</td><td>${e.c}</td><td>${e.n||'—'}</td><td class="num">${fmt(e.a)}</td><td>${e.s==='ok'?'<span class="chip ok">Counted</span>':'<span class="chip warn">Needs approval</span>'}</td></tr>`).join('');$('#cd-ecount2').textContent=ST.ex.length+' entries'}
 const st=$('#cd-state');if(st){st.innerHTML=ST.ack&&ST.ack.done?'<span class="chip ok">Received</span>':ST.slip?'<span class="chip warn">Waiting for Principal</span>':'<span class="chip neutral">Day open</span>';
  $('#cd-close').disabled=!!ST.slip;$('#cd-close').style.opacity=ST.slip?.55:1;
  $('#cd-slip').textContent=ST.slip?`Slip ${ST.slip.id} for ${fmt(ST.slip.total)} created at ${ST.slip.at}. Verification code ${ST.slip.code}.`:'One tap creates one handover slip. The Principal is notified to receive it. Pressing twice or retrying offline never makes a second slip.';
  $('#cd-lock').textContent=ST.slip?'Day closed: new entries need a reopen request':'';$('#cd-add').disabled=!!ST.slip}
 const hb=$('#ho-body');if(hb){
  if(!ST.slip){hb.innerHTML='<div class="empty">'+'<span>Nothing waiting.</span><span class="sm">When Counter 1 closes the day, the slip appears here.</span></div>';$('#ho-state').innerHTML='<span class="chip neutral">No pending slip</span>'}
  else if(ST.ack&&ST.ack.done){hb.innerHTML=`<div class="banner ok"><div><b>Slip ${ST.slip.id} received</b>${ST.ack.v===0?'Counted equals slip. Cash movement posted and the collector day is locked.':'Counted '+fmt(ST.ack.counted)+' against '+fmt(ST.slip.total)+'. A variance case is open with reason: '+ST.ack.reason+'.'}</div></div>`;$('#ho-state').innerHTML=ST.ack.v===0?'<span class="chip ok">Received</span>':'<span class="chip bad">Variance case</span>'}
  else{hb.innerHTML=`<div class="kv"><span>Slip</span><b>${ST.slip.id}</b></div><div class="kv"><span>Collector</span><b>Pooja Mehta · Counter 1</b></div><div class="kv"><span>Opening float</span><b>${fmt(ST.float)}</b></div><div class="kv"><span>Cash received</span><b>${fmt(cash())}</b></div><div class="kv"><span>Expenses</span><b>${fmt(exp())}</b></div><div class="kv"><span>Slip total</span><b>${fmt(ST.slip.total)}</b></div>
   <div class="field" style="margin-top:14px"><label for="ho-cnt">Cash you counted (Rs)</label><input class="input" id="ho-cnt" inputmode="numeric" value="${ST.slip.total}"></div><div class="field" id="ho-rs" hidden><label for="ho-reason">Reason for the difference (required)</label><select class="input" id="ho-reason"><option value="">Choose a reason</option><option>Counting error</option><option>Unrecorded expense</option><option>Shortage under investigation</option></select></div>
   <div class="row" style="flex-wrap:wrap"><button class="btn pri" type="button" id="ho-ok">${ic('check')}Accept</button><button class="btn danger" type="button" id="ho-dis">Dispute</button></div><p class="help" id="ho-msg">Only a different authorised person can receive the slip.</p>`;
   $('#ho-state').innerHTML='<span class="chip warn">Awaiting receipt</span>';
   $('#ho-cnt').oninput=()=>{const d=+$('#ho-cnt').value!==ST.slip.total;$('#ho-rs').hidden=!d};
   $('#ho-ok').onclick=()=>ack(false);$('#ho-dis').onclick=()=>ack(true)}
  $('#ho-c1').innerHTML=ST.ack&&ST.ack.done?'<span class="chip ok">Closed · received</span>':ST.slip?'<span class="chip warn">Closed · not received</span>':'<span class="chip neutral">Open</span>'}
 const br=$('#db-brief');if(br)br.innerHTML=`<ul style="margin:0;padding-inline-start:18px;display:grid;gap:6px"><li>Collection so far today is <b>${fmt(cash()+wallet())}</b> across ${ST.rc.length} receipts.</li><li>Class 7-B has <b>3 families with dues</b> totalling Rs 22,500; two promised to pay by Friday.</li><li>${ST.slip&&!(ST.ack&&ST.ack.done)?'Counter 1 has closed and is <b>waiting for you</b> to receive '+fmt(ST.slip.total)+'.':ST.ack&&ST.ack.done?'Counter 1 handover received.':'Counter 1 is still open.'}</li></ul>`}
function ic(n){return `<svg class="ic sm" aria-hidden="true"><use href="#i-${n}"/></svg>`}
function ack(dispute){
 if(ST.role!=='principal'){$('#ho-msg').textContent='Blocked: the person who closed the day cannot receive it. Switch to Principal.';return}
 const c=+$('#ho-cnt').value||0,v=c-ST.slip.total,r=$('#ho-reason')?$('#ho-reason').value:'';
 if((v!==0||dispute)&&!r){$('#ho-rs').hidden=false;$('#ho-msg').textContent='A reason is required when the count differs or the slip is disputed.';return}
 ST.ack={done:true,counted:c,v:v,reason:dispute?('Disputed · '+r):r};render();toast(v===0?'Handover received and posted.':'Received with a difference. Variance case opened.')}
/* ---------- cashier */
let cat='Tea';
function bindCashier(){
 $('#cd-cats').onclick=e=>{const b=e.target.closest('button');if(!b)return;cat=b.textContent;$$('#cd-cats button').forEach(x=>x.setAttribute('aria-pressed',x===b))};
 $('#cd-amts').onclick=e=>{const b=e.target.closest('button');if(b)$('#cd-amt').value=b.textContent};
 $('#cd-add').onclick=()=>{if(ST.slip)return;const a=Math.round(+$('#cd-amt').value);if(!(a>0)){toast('Enter an amount');return}
  const big=a>1000;ST.ex.push({t:new Date().toTimeString().slice(0,5),c:cat,n:$('#cd-note').value,a:a,s:big?'pend':'ok'});$('#cd-amt').value='';$('#cd-note').value='';render();toast(big?'Above limit: saved as pending approval, not counted yet.':'Expense added. Hand-over reduced by '+fmt(a)+'.')};
 $('#cd-close').onclick=()=>{if(ST.slip)return;ST.slip={id:'HS-'+(new Date().getDate())+'-0001',total:tohand(),at:new Date().toTimeString().slice(0,5),code:String(Math.floor(100000+Math.random()*899999))};ST.ack=null;render();toast('Day closed. One slip sent to the Principal.')};
 $('#cd-reopen').onclick=()=>toast(ST.slip?'Reopen request sent with reason to the Principal.':'The day is still open.')}
function bindHandover(){
 $$('[data-role]').forEach(b=>b.onclick=()=>{ST.role=b.dataset.role;$$('[data-role]').forEach(x=>x.setAttribute('aria-pressed',x===b));render()})}
/* ---------- fee counter */
function bindFees(){
 const f=()=>{const a=+$('#fc-amt').value||0;$('#fc-tot').textContent=fmt(a);const t=+$('#fc-tend').value||0;$('#fc-chg').textContent=$('#fc-mode').value==='Cash'&&t?(t>=a?'Change to return: '+fmt(t-a):'Short by '+fmt(a-t)):''};
 $('#fc-chips').onclick=e=>{const b=e.target.closest('button');if(b){$('#fc-amt').value=b.dataset.a;f()}};$('#fc-amt').oninput=f;$('#fc-tend').oninput=f;$('#fc-mode').onchange=f;
 $('#fc-go').onclick=()=>{const a=+$('#fc-amt').value||0;if(!a)return;const m=$('#fc-mode').value;ST.rc.push({m:m==='Cash'?'Cash':m,a:a});ST.n++;$('#fc-no').textContent='Receipt RC-2026-00'+ST.n;render();toast('Receipt printed. '+fmt(a)+' added to the Cashier desk ('+m+').')};f()}
/* ---------- copilot */
const D=[['Ayesha Khan','7-B',0,97],['Hassan Raza','7-B',12000,91],['Maryam Siddiqui','9-A',0,99],['Bilal Ahmed','10-C',36500,82],['Zainab Ali','KG-A',0,95],['Usman Tariq','7-B',9500,88],['Sana Iqbal','9-A',18000,79],['Omar Farooq','10-C',0,96],['Hira Malik','KG-A',4500,93],['Daniyal Shah','7-B',0,90]].map(x=>({n:x[0],c:x[1],due:x[2],att:x[3]}));
const msg=(cls,html)=>{const m=document.createElement('div');m.className='msg '+cls;m.dir='auto';m.innerHTML=html;$('#cp-chat').appendChild(m);$('#cp-chat').scrollTop=1e9;return m};
const tbl=(h,r)=>'<table><thead><tr>'+h.map(x=>'<th>'+x+'</th>').join('')+'</tr></thead><tbody>'+r.map(a=>'<tr>'+a.map(x=>'<td>'+x+'</td>').join('')+'</tr>').join('')+'</tbody></table>';
const src=l=>'<div class="src">'+l.map(x=>'<span class="chip neutral">'+x+'</span>').join('')+'</div>';
function why(plan,rows,role,lang){$('#cp-why').innerHTML=`<div class="kv"><span>Plan</span><b style="text-align:end;font-size:12px;font-family:var(--cc-font-mono)">${plan}</b></div><div class="kv"><span>Rows read</span><b>${rows}</b></div><div class="kv"><span>Scope</span><b>${role==='teacher'?'Class 7-B only':'All classes'}</b></div><div class="kv"><span>Language</span><b>${lang}</b></div><div class="kv"><span>Mode</span><b>Read-only</b></div>`}
function answer(q){
 const role=$('#cp-role').value,ur=/[؀-ۿ]/.test(q),ru=/\b(ki|kis|hai|baqaya|hazri|kitne|bhejo|dikhao)\b/i.test(q),lang=ur?'Urdu':ru?'Roman Urdu':'English',l=q.toLowerCase();
 const cm=l.match(/(\d{1,2})\s*-?\s*([a-d])\b/)||l.match(/(kg)\s*-?\s*([a-d])\b/);let cls=cm?(cm[1].toUpperCase()+'-'+cm[2].toUpperCase()):null;
 const isFee=/fee|due|baqaya|owe|defaulter|فیس|واجب|باقی/.test(l)||/فیس|باقی/.test(q),isAtt=/attend|hazri|absent|حاضری/.test(l)||/حاضری/.test(q),isAct=/send|remind|bhejo|بھیج/.test(l)||/بھیج/.test(q);
 const rows=D.filter(s=>role==='owner'||s.c==='7-B');
 if(role==='teacher'&&cls&&cls!=='7-B'){msg('bot','I can only answer about Class 7-B for your role. Ask the Principal or switch role to see other classes.'+src(['Permission: teacher scope 7-B']));why('refused: out of scope',0,role,lang);return}
 if(role==='teacher'&&isFee&&!/7-?b/.test(l)&&!cls&&!isAct){msg('bot','Fee amounts are limited to your class. Showing 7-B only.')}
 if(isAct&&isFee){const c=cls||'7-B',t=D.filter(s=>s.c===c&&s.due>0);const m=msg('bot',`I prepared this plan. <b>Nothing is sent until you approve.</b><div class="plan"><b>Send fee reminder (WhatsApp, Urdu)</b><br>To ${t.length} guardians in ${c}: ${t.map(s=>s.n).join(', ')||'none'}<br>Total due ${fmt(t.reduce((a,s)=>a+s.due,0))} · est. cost Rs ${t.length*4}<div class="row" style="margin-top:10px"><button class="btn pri sm" type="button" data-ap>Approve and send</button><button class="btn sm" type="button" data-rj>Reject</button></div></div>`+src(['students','fee_balances','message_templates']));
  m.querySelector('[data-ap]').onclick=e=>{e.target.closest('.plan').innerHTML='<b>Approved by you.</b> '+t.length+' reminders queued (demo). Audit entry written with you as approver.';toast('Reminders queued (demo)')};m.querySelector('[data-rj]').onclick=e=>{e.target.closest('.plan').innerHTML='<b>Rejected.</b> No messages sent, no records changed.'};why('prepare: reminder to '+c+' due>0',t.length,role,lang);return}
 const nm=D.find(s=>l.includes(s.n.split(' ')[0].toLowerCase()));
 if(nm&&!(role==='teacher'&&nm.c!=='7-B')){msg('bot',`<b>${nm.n}</b> · Class ${nm.c}<br>Fee due: ${nm.due?fmt(nm.due):'none'} · Attendance this month: ${nm.att}%`+src(['students','fee_balances','attendance_summary']));why('student by name → profile',1,role,lang);return}
 if(isFee&&/total|school|sab|کل/.test(l+q)&&!cls){const t=rows.reduce((a,s)=>a+s.due,0);msg('bot',`Total dues in the sample data: <b>${fmt(t)}</b> from ${rows.filter(s=>s.due>0).length} families.`+src(['fee_balances']));why('sum(due) group all',rows.length,role,lang);return}
 if(isFee){const c=cls||(role==='teacher'?'7-B':null),t=(c?rows.filter(s=>s.c===c):rows).filter(s=>s.due>0).sort((a,b)=>b.due-a.due);
  const intro=ur?`${c||'تمام کلاسز'} میں فیس باقی:`:ru?`${c||'Sab classes'} mein fees baqaya:`:`Dues${c?' in '+c:''}:`;
  msg('bot',intro+(t.length?tbl(['Student','Class','Due'],t.map(s=>[s.n,s.c,fmt(s.due)])):'<br>Nobody has dues.')+src(['students','fee_balances']));why('students WHERE '+(c?'class='+c+' AND ':'')+'due>0 ORDER BY due DESC',t.length,role,lang);return}
 if(isAtt){const t=[...rows].sort((a,b)=>a.att-b.att).slice(0,4);msg('bot','Lowest attendance this month:'+tbl(['Student','Class','Attendance'],t.map(s=>[s.n,s.c,s.att+'%']))+src(['attendance_summary']));why('attendance_summary ORDER BY pct ASC LIMIT 4',rows.length,role,lang);return}
 msg('bot','I do not have that in the records I can see, so I will not guess. Try asking about fee dues, attendance or a student by name.'+src(['No matching metric in the dictionary']));why('no plan: abstained',0,role,lang)}
function bindCopilot(){
 $('#cp-form').onsubmit=e=>{e.preventDefault();const q=$('#cp-in').value.trim();if(!q)return;msg('me',q.replace(/</g,'&lt;'));$('#cp-in').value='';setTimeout(()=>answer(q),250)};
 $('#cp-q').onclick=e=>{const b=e.target.closest('button');if(b){$('#cp-in').value=b.textContent;$('#cp-form').requestSubmit()}}}
/* ---------- private finance */
const PF={pin:'1234',accts:[['Cash in hand',85000],['HBL current account',640000],['JazzCash',22500],['Committee (BC)',150000]],ex:[['Groceries',18500],['Utilities',14200],['Fuel',9800],['Fuel',6400],['Medical',7600],['Children',22000],['Charity',5000],['Groceries',9400]],inc:340000};
function pfRender(){
 const sp=sum(PF.ex.map(e=>e[1])),by={};PF.ex.forEach(e=>by[e[0]]=(by[e[0]]||0)+e[1]);const mx=Math.max(...Object.values(by));
 const v={pf_net:fmt(sum(PF.accts.map(a=>a[1]))),pf_inc:fmt(PF.inc),pf_exp:fmt(sp),pf_ecount:PF.ex.length,pf_safe:fmt(Math.max(0,(PF.inc-sp)/4-12000))};
 $$('[data-bind]').forEach(e=>{if(e.dataset.bind in v)e.textContent=v[e.dataset.bind]});
 $('#pf-cat').innerHTML=Object.entries(by).sort((a,b)=>b[1]-a[1]).map(([k,x])=>`<div class="catbar"><span>${k}</span><div class="bar"><i style="width:${x/mx*100}%"></i></div><b style="text-align:end">${fmt(x)}</b></div>`).join('');
 $('#pf-accts').innerHTML='<div class="list">'+PF.accts.map(a=>`<li><b>${a[0]}</b><span class="sp"></span><b>${fmt(a[1])}</b></li>`).join('')+'</div>';
 $('#pf-acct').innerHTML=PF.accts.map((a,i)=>`<option value="${i}">${a[0]}</option>`).join('')}
function bindFinance(){
 const lock=()=>{$('#pf-app').hidden=true;$('#pf-gate').hidden=false;$('#pf-pin').value=''};
 $('#pf-unlock').onclick=()=>{if($('#pf-pin').value===PF.pin){$('#pf-gate').hidden=true;$('#pf-app').hidden=false;$('#pf-err').textContent='';pfRender()}else $('#pf-err').textContent='Wrong PIN. After 5 tries the vault waits 15 minutes.'};
 $('#pf-lock').onclick=lock;let pc='Groceries';
 $('#pf-cats').onclick=e=>{const b=e.target.closest('button');if(!b)return;pc=b.textContent;$$('#pf-cats button').forEach(x=>x.setAttribute('aria-pressed',x===b))};
 $('#pf-add').onclick=()=>{const a=Math.round(+$('#pf-amt').value);if(!(a>0))return;PF.ex.push([pc,a]);PF.accts[+$('#pf-acct').value][1]-=a;$('#pf-amt').value='';pfRender();toast('Saved in your private vault only.')};
 const ask=q=>{const l=q.toLowerCase(),box=$('#pf-ans');box.style.display='block';let t;
  const k=['groceries','utilities','fuel','medical','children','charity'].find(c=>l.includes(c));
  if(k){const r=PF.ex.filter(e=>e[0].toLowerCase()===k);t=`You spent <b>${fmt(sum(r.map(e=>e[1])))}</b> on ${k} this month in ${r.length} entries.<div class="src" style="display:flex;gap:6px;margin-top:8px"><span class="chip neutral">Your entries: ${k}</span></div>`}
  else if(/net worth|balance|total money/.test(l))t=`Tracked accounts total <b>${fmt(sum(PF.accts.map(a=>a[1])))}</b>.`;else if(/income|earn/.test(l))t=`Income this month: <b>${fmt(PF.inc)}</b> from 4 sources.`;else if(/spent|spend|total/.test(l))t=`Total spent this month: <b>${fmt(sum(PF.ex.map(e=>e[1])))}</b> in ${PF.ex.length} entries.`;else t='I do not have that in your private entries, so I will not guess.';
  box.innerHTML=t+'<p class="help" style="margin:8px 0 0">Answered from your private vault only. Not logged in school AI usage. Not tax or investment advice.</p>'};
 $('#pf-ask').onclick=()=>ask($('#pf-q').value);$('#pf-qs').onclick=e=>{const b=e.target.closest('button');if(b){$('#pf-q').value=b.textContent;ask(b.textContent)}};
 $('#pf-q').onkeydown=e=>{if(e.key==='Enter')ask($('#pf-q').value)}}
/* ---------- setup */
function bindSetup(){
 const upd=()=>{const s=$$('#su-steps .step'),d=s.filter(x=>x.querySelector('input').checked);s.forEach(x=>x.classList.remove('done','next'));d.forEach(x=>x.classList.add('done'));
  const nx=s.find(x=>!x.querySelector('input').checked);if(nx)nx.classList.add('next');const p=Math.round(d.length/s.length*100);$('#su-pct').textContent=p+'% ready';$('#su-bar').style.width=p+'%';$('#su-bar').parentElement.setAttribute('aria-valuenow',p);
  $('#su-next').textContent=nx?'Next best step: '+nx.querySelector('b').textContent:'All steps done. Ready for the go-live gates.'};
 $$('#su-steps .step').forEach(x=>{x.querySelector('input').checked=x.dataset.d==='1';x.querySelector('input').onchange=upd});upd();
 const ex=()=>{const c=$('#su-cls').value||'Class',s=$('#su-sec').value||'Section';$('#su-ex').innerHTML=`Admit Hassan Raza to <b>${c} 7</b>, <b>${s} B</b>. Reports, receipts and the Urdu app use your words.`;
  const y=new Date().getFullYear(),f=$('#su-fmt').value.replace('{YYYY}',y).replace('{YY}',String(y).slice(2)).replace('{BR}','MAIN').replace(/\{SEQ:(\d)\}/,(m,n)=>'4871'.padStart(+n,'0')).replace('{SEQ}','4871');$('#su-fx').innerHTML='Next receipt number: <b>'+f+'</b>'};
 ['#su-cls','#su-sec','#su-fmt'].forEach(i=>$(i).oninput=ex);ex()}
/* ---------- reports */
const RP=[['Fee collection by day','Fees','Today 09:10','Daily 18:00 · WhatsApp'],['Defaulter list by class','Fees','Yesterday','Weekly Mon · Email'],['Cash handover statement','Cashier','Today 18:02','Daily · Owner'],['Attendance summary','Attendance','Today 08:30',''],['Class result sheet','Exams','12 Nov',''],['Income vs expense','Accounts','Today 07:00','Monthly 1st · Owner'],['Staff salary register','Payroll','1 Dec',''],['Admission funnel','Admissions','3 Dec','Weekly Fri'],['Passed-out directory','Archive','20 Oct',''],['Session comparison','Owner','Today 06:45',''],['ID card print log','ID Studio','Yesterday',''],['Audit: sensitive actions','Security','Today 07:15','Daily · Owner']].map((r,i)=>({n:r[0],m:r[1],l:r[2],s:r[3],f:i<3}));
function bindReports(){
 let flt='all';const draw=()=>{const q=$('#rp-q').value.toLowerCase();$('#rp-rows').innerHTML=RP.filter(r=>(!q||(r.n+r.m).toLowerCase().includes(q))&&(flt==='all'||(flt==='fav'&&r.f)||(flt==='sch'&&r.s))).map(r=>`<tr><td><button class="star" aria-pressed="${r.f}" aria-label="Favourite ${r.n}" data-n="${r.n}">${r.f?'★':'☆'}</button></td><td><b>${r.n}</b></td><td>${r.m}</td><td>${r.l}</td><td>${r.s||'<span class="muted">—</span>'}</td><td><button class="btn sm" type="button">Run</button> <button class="btn sm ghost" type="button">PDF</button> <button class="btn sm ghost" type="button">Excel</button></td></tr>`).join('')};
 $('#rp-q').oninput=draw;$('#rp-seg').onclick=e=>{const b=e.target.closest('button');if(!b)return;flt=b.dataset.f;$$('#rp-seg button').forEach(x=>x.setAttribute('aria-pressed',x===b));draw()};
 $('#rp-rows').onclick=e=>{const b=e.target.closest('.star');if(!b)return;const r=RP.find(x=>x.n===b.dataset.n);r.f=!r.f;draw()};draw()}
/* ---------- security */
function bindSecurity(){
 const rules=[[/.{12,}/,'12+ characters'],[/[A-Z]/,'uppercase'],[/[0-9]/,'number'],[/[^A-Za-z0-9]/,'symbol']];
 const chk=()=>{const p=$('#sc-pw').value,ok=rules.map(r=>r[0].test(p)),n=ok.filter(Boolean).length;$$('#sc-str i').forEach((b,i)=>{b.className=i<n?(n<=1?'on1':n<=2?'on2':'on3'):''});$('#sc-rules').textContent=rules.map((r,i)=>(ok[i]?'✓ ':'○ ')+r[1]).join('   ')+(p?'':'  (type to test)')};
 $('#sc-pw').oninput=chk;chk();
 const S=[['Front desk PC · Windows 11 · app 9.0.2','Lahore','Now'],['Principal laptop · macOS · app 9.0.2','Lahore','5 min ago'],['Owner phone · Android 14','Karachi','1 h ago'],['Unknown browser · Linux','Unknown','Yesterday 23:10']];
 const draw=()=>{$('#sc-rows').innerHTML=S.map((s,i)=>`<tr><td><b style="white-space:normal">${s[0]}</b></td><td>${s[1]}</td><td>${s[2]}</td><td>${i===0?'<span class="chip ok">This device</span>':`<button class="btn sm danger" data-i="${i}">Sign out</button>`}</td></tr>`).join('')};
 $('#sc-rows').onclick=e=>{const b=e.target.closest('[data-i]');if(b){S.splice(+b.dataset.i,1);draw();toast('Signed out. Device must sign in again.')}};draw();
 $('#sc-save').onclick=()=>toast('Preview: 12 users affected next sign-in. Confirm in the change flow.')}
/* ---------- students */
const SD=[['Ayesha Khan','GR-2041','7-B',0,97,0,0,0],['Hassan Raza','GR-2042','7-B',12000,91,0,0,0],['Maryam Siddiqui','GR-1190','9-A',0,99,0,0,0],['Bilal Ahmed','GR-0877','10-C',36500,82,0,0,1],['Zainab Ali','GR-2210','KG-A',0,95,1,1,0],['Usman Tariq','GR-2043','7-B',9500,88,0,0,0],['Sana Iqbal','GR-1188','9-A',18000,79,0,1,1],['Hira Malik','GR-2211','KG-A',4500,93,1,0,0]].map(x=>({n:x[0],g:x[1],c:x[2],due:x[3],att:x[4],nw:x[5],nop:x[6],nod:x[7]}));
function bindStudents(){
 let v='all',sel=new Set();const f={all:()=>1,due:s=>s.due>0,new:s=>s.nw,photo:s=>s.nop,docs:s=>s.nod};
 const draw=()=>{const q=$('#sd-q').value.toLowerCase();const r=SD.filter(s=>f[v](s)&&(!q||(s.n+s.g).toLowerCase().includes(q)));
  $('#sd-rows').innerHTML=r.map(s=>`<tr data-g="${s.g}"><td><input type="checkbox" data-g="${s.g}" aria-label="Select ${s.n}" ${sel.has(s.g)?'checked':''}></td><td><b>${s.n}</b><div class="muted sm">${s.g}${s.c==='7-B'&&s.n!=='Ayesha Khan'?' · sibling':''}</div></td><td>${s.c}</td><td>${s.due?'<span class="chip warn">Due '+fmt(s.due)+'</span>':'<span class="chip ok">Paid</span>'}<div class="bar" style="margin-top:6px;width:90px"><i style="width:${s.due?60:100}%"></i></div></td><td class="num">${s.att}%</td></tr>`).join('')||'<tr><td colspan="5"><div class="empty">No students in this view.</div></td></tr>';
  $('#sd-bulk').hidden=!sel.size;$('#sd-n').textContent=sel.size+' selected'};
 $('#sd-tabs').onclick=e=>{const b=e.target.closest('button');if(!b)return;v=b.dataset.v;$$('#sd-tabs button').forEach(x=>x.setAttribute('aria-selected',x===b));draw()};$('#sd-q').oninput=draw;
 $('#sd-all').onchange=e=>{$$('#sd-rows input[type=checkbox]').forEach(c=>{e.target.checked?sel.add(c.dataset.g):sel.delete(c.dataset.g)});draw()};
 $('#sd-rows').onclick=e=>{const c=e.target.closest('input[type=checkbox]');if(c){c.checked?sel.add(c.dataset.g):sel.delete(c.dataset.g);$('#sd-bulk').hidden=!sel.size;$('#sd-n').textContent=sel.size+' selected';return}
  const tr=e.target.closest('tr[data-g]');if(!tr)return;const s=SD.find(x=>x.g===tr.dataset.g);$('#sd-prev').innerHTML=`<div class="row"><span class="avatar">${s.n.split(' ').map(w=>w[0]).join('')}</span><div><b>${s.n}</b><div class="muted sm">${s.g} · Class ${s.c}</div></div></div><div class="kv" style="margin-top:12px"><span>Fee position</span><b>${s.due?fmt(s.due)+' due':'Paid up'}</b></div><div class="kv"><span>Attendance</span><b>${s.att}%</b></div><div class="kv"><span>Photo</span><b>${s.nop?'Missing':'On file'}</b></div><div class="kv"><span>Documents</span><b>${s.nod?'Missing':'Complete'}</b></div><div class="row" style="margin-top:12px;flex-wrap:wrap"><a class="btn sm pri" href="#fees">Collect fee</a><a class="btn sm" href="#copilot">Ask copilot</a></div>`};draw()}
function initScreens(){
 const k=(location.hash||'#console').slice(1);render();
 const B={cashier:bindCashier,handover:bindHandover,fees:bindFees,copilot:bindCopilot,finance:bindFinance,setup:bindSetup,reports:bindReports,security:bindSecurity,students:bindStudents};
 if(B[k]&&!initScreens.done[k]){B[k]();initScreens.done[k]=1;render()}}
initScreens.done={};
"""
