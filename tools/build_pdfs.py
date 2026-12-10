"""Builds docs/pdf/*.pdf from the markdown docs, catalogue and design assets via Chromium; then checks every page."""
import pathlib, csv, re, html, subprocess, sys, base64, collections
import markdown
from playwright.sync_api import sync_playwright
R = pathlib.Path(__file__).resolve().parents[1]; OUT = R/"docs/pdf"; OUT.mkdir(parents=True, exist_ok=True)
VER = "9.0.0"; FONT = pathlib.Path("/home/claude/fontcache/node_modules/@fontsource/noto-nastaliq-urdu/files/noto-nastaliq-urdu-arabic-400-normal.woff")
b64 = lambda p: base64.b64encode(pathlib.Path(p).read_bytes()).decode()
CSS = """
@font-face{font-family:'Noto Nastaliq Urdu';src:url(data:font/woff;base64,%s) format('woff')}
@page{size:A4;margin:16mm 0 17mm 0}@page cover{size:A4;margin:0}
*{box-sizing:border-box}html{-webkit-print-color-adjust:exact;print-color-adjust:exact}
body{margin:0;font:9.6pt/1.5 'Inter',sans-serif;color:#0D1F1B;orphans:3;widows:3}
.cover{page:cover;height:297mm;width:210mm;background:#06201C;color:#fff;padding:26mm 22mm;display:flex;flex-direction:column;justify-content:space-between;page-break-after:always;position:relative;overflow:hidden}
.cover .ring{position:absolute;right:-60mm;top:-40mm;width:170mm;height:170mm;border-radius:50%%;border:22mm solid rgba(63,184,150,.16)}
.cover img.logo{align-self:flex-start;height:15mm;width:auto;position:relative}.cover h1{color:#fff;border:0;padding:0;margin-top:0;font:700 34pt/1.08 'Inter Display','Inter';letter-spacing:-.8pt;margin:0 0 5mm;position:relative}
.cover p{font-size:12pt;color:#B7E8D6;max-width:130mm;margin:0;position:relative}.cover .meta{font-size:9pt;color:#82D4BA;position:relative;display:flex;justify-content:space-between}
.cover .gold{width:22mm;height:1.6mm;background:#F0CF7A;margin-bottom:6mm}
.body{padding:0 20mm}
h1{font:700 21pt/1.15 'Inter Display','Inter';letter-spacing:-.4pt;color:#06201C;margin:0 0 4mm;padding-top:2mm;border-top:1.2mm solid #0B6B58;margin-top:9mm;break-after:avoid}.body:first-of-type h1:first-child{margin-top:0}
.first h1,h1.nobreak{break-before:auto}
h2{font:650 14pt/1.25 'Inter Display','Inter';color:#0B6B58;margin:7mm 0 2.5mm;break-after:avoid}h3{font:650 11pt/1.3 'Inter';margin:5mm 0 2mm;break-after:avoid}
p{margin:0 0 2.6mm}ul,ol{margin:0 0 3mm;padding-left:5.5mm}li{margin:0 0 1mm}
code{font:8.4pt 'DejaVu Sans Mono',monospace;background:#EAEFEC;border-radius:3px;padding:.2mm 1.1mm;overflow-wrap:anywhere}
pre{background:#0D1F1B;color:#E6F3EE;border-radius:2.5mm;padding:3.5mm;font:8pt/1.45 'DejaVu Sans Mono',monospace;white-space:pre-wrap;overflow-wrap:anywhere;break-inside:avoid}pre code{background:none;padding:0;color:inherit}
table{width:100%%;border-collapse:collapse;table-layout:auto;margin:0 0 4mm;font-size:8.4pt;break-inside:auto}
th{background:#0B6B58;color:#fff;text-align:left;font-weight:600;padding:1.8mm 2.2mm}td{padding:1.6mm 2.2mm;border-bottom:.3mm solid #DCE4DF;vertical-align:top;overflow-wrap:anywhere}
tr{break-inside:avoid}tbody tr:nth-child(even) td{background:#F5F7F5}thead{display:table-header-group}
blockquote{margin:0 0 3mm;padding:2mm 4mm;border-left:1.2mm solid #D4A63A;background:#FBF0D2;color:#4D3708}
img.fig{max-width:100%%;border:.3mm solid #DCE4DF;border-radius:2mm;display:block;margin:2mm 0}
.shot{width:100%%;height:53mm;object-fit:cover;object-position:top;border:.3mm solid #DCE4DF;border-radius:2mm;display:block}.shot.t{height:70mm}
.fig-cap{font-size:8pt;color:#667870;margin:0 0 4mm}
.grid2{display:grid;grid-template-columns:1fr 1fr;gap:4mm}.grid3{display:grid;grid-template-columns:repeat(3,1fr);gap:4mm}.grid3 img{width:100%%;border:.3mm solid #DCE4DF;border-radius:2mm}
.sw{display:inline-block;width:17mm;margin:0 2mm 2mm 0;font-size:7pt;text-align:center}.sw i{display:block;height:11mm;border-radius:2mm;border:.3mm solid #DCE4DF;margin-bottom:.8mm}
.icons{display:grid;grid-template-columns:repeat(9,1fr);gap:2mm;margin:2mm 0}.icons div{border:.3mm solid #DCE4DF;border-radius:2mm;text-align:center;padding:2mm 0 1mm;font-size:6.2pt;color:#4B5C55}.icons svg{width:7mm;height:7mm;color:#0B6B58;display:block;margin:0 auto 1mm}
.urdu{font-family:'Noto Nastaliq Urdu';direction:rtl;line-height:2}
""" % b64(FONT)
md = markdown.Markdown(extensions=["tables", "fenced_code", "sane_lists", "toc"])
def mdhtml(path, shift=0):
    t = pathlib.Path(path).read_text(encoding="utf-8"); md.reset(); h = md.convert(t)
    return re.sub(r"<h([1-3])", lambda m: f"<h{min(m.group(1) and int(m.group(1))+shift,3)}", h) if shift else h
def conv(s):
    md.reset(); return md.convert(s)
def fix_links(h): return re.sub(r'<a href="[^"]*">(.*?)</a>', r'\1', h)
def svg(p): return "data:image/svg+xml;base64," + b64(p)
def img(p): return f"data:image/png;base64,{b64(p)}"
def cover(title, sub, kind):
    logo = svg(R/"design/brand/svg/campuscore-lockup-horizontal-dark.svg")
    return f'<section class="cover"><div class="ring"></div><img class="logo" src="{logo}"><div><div class="gold"></div><h1>{title}</h1><p>{sub}</p></div><div class="meta"><span>CampusCore v{VER}</span><span>{kind}</span></div></section>'
def sec(h, first=False): return f'<div class="body {"first" if first else ""}">{fix_links(h)}</div>'
def toc_page(items):
    li = "".join(f"<li><b>{a}</b><br><span style='color:#667870'>{b}</span></li>" for a, b in items)
    return f'<div class="body"><h1 class="nobreak">Contents</h1><ol style="font-size:10.5pt;line-height:1.7">{li}</ol></div>'
shots = lambda n, s="desktop": img(R/f"design/prototype/shots/{n}-{s}.png")
cat = list(csv.DictReader(open(R/"docs/spec/FEATURE_CATALOGUE.csv", encoding="utf-8")))
mods = collections.OrderedDict()
for r in cat: mods.setdefault((r["module"], r["module_name"]), []).append(r)
docs = {}
# 1 spec
D = R/"docs"
docs["CampusCore_v9_Product_and_Architecture_Specification"] = ("Product and Architecture Specification", "One decision, one set of names: the product, the architecture and the rules that cannot be broken.", "Specification",
  [D/"spec/PRODUCT_SPEC.md", D/"architecture/ARCHITECTURE.md", D/"architecture/DATA_MODEL.md", D/"architecture/SYNC_PROTOCOL.md", D/"architecture/ID_CREDENTIAL_PROFILE.md", D/"architecture/TRIAL_AND_LICENSING.md", D/"architecture/ROLES_AND_PERMISSIONS.md", D/"architecture/THREAT_MODEL.md"])
# 2 catalogue (built)
cat_html = ""
for (c, n), rs in mods.items():
    rows = "".join(f"<tr><td>{r['id']}</td><td><b>{html.escape(r['name'])}</b><br><span style='color:#4B5C55'>{html.escape(r['description'])}</span></td><td>{r['release']}</td><td>{r['offline_tier']}</td><td>{r['priority']}</td></tr>" for r in rs)
    cat_html += f"<h2>{c} · {html.escape(n)} <span style='font-weight:400;color:#667870;font-size:10pt'>({len(rs)} features)</span></h2><table><thead><tr><th style='width:13mm'>ID</th><th>Feature</th><th style='width:10mm'>Rel</th><th style='width:10mm'>Tier</th><th style='width:10mm'>Pri</th></tr></thead><tbody>{rows}</tbody></table>"
tm = lambda k, v: sum(1 for r in cat if r[k] == v)
cat_intro = f"<h1 class='nobreak'>Feature catalogue</h1><p><b>{len(cat)} features in {len(mods)} modules.</b> Release: R1 {tm('release','R1')}, R2 {tm('release','R2')}, R3 {tm('release','R3')}, R4 {tm('release','R4')}, R5 {tm('release','R5')}. Offline tier: T1 {tm('offline_tier','T1')} (works offline), T2 {tm('offline_tier','T2')} (cached, queued), T3 {tm('offline_tier','T3')} (needs a connection). Day-one (P0): {tm('priority','P0')}. All rows are requirements marked <code>todo</code>.</p><p>The editable source is <code>docs/spec/FEATURE_CATALOGUE.csv</code>; this document is generated from it.</p>"
# 3 acceptance
# 4 design
palette = ""
import json
tk = json.load(open(R/"design/tokens.json"))
for fam in ["emerald", "gold", "neutral", "sapphire", "ruby", "amber", "plum"]:
    palette += f"<h3>{fam}</h3>" + "".join(f"<span class='sw'><i style='background:{v}'></i>{k}<br>{v}</span>" for k, v in tk["palette"][fam].items())
sprite = (R/"design/icons/sprite.svg").read_text(); names = re.findall(r'id="i-([a-z0-9-]+)"', sprite)
icons = "".join(f"<div><svg><use href='#i-{n}'/></svg>{n}</div>" for n in names)
screens = [("console", "Tenants (Super Admin Console)"), ("tenant", "Tenant 360: trial, entitlements, audit"), ("dashboard", "School control tower"), ("students", "Students"), ("fees", "Fee counter"), ("attendance", "Attendance"), ("idstudio", "ID Studio"), ("sync", "Sync centre"), ("branding", "Branding studio"), ("copilot", "AI copilot (governed, scripted demo)"), ("cashier", "Cashier desk and expenses"), ("handover", "One-click daily handover"), ("finance", "Owner private finance (demo PIN)"), ("setup", "Setup and readiness"), ("reports", "Report library"), ("security", "Security policy designer"), ("modules", "Modules explorer (top of page)")]
atlas = "<h1>Prototype screens</h1><p>Captured from <code>design/prototype/index.html</code> at 1440 px. The prototype is responsive, themeable and right-to-left capable; sample data only.</p>"
atlas += "".join(f"<div style='break-inside:avoid'><img class='shot' src='{shots(n)}'><p class='fig-cap'>{c}</p></div>" for n, c in screens)
_ph = [("parent", "Parent app (English)"), ("parent-ur", "Parent app (Urdu, right to left)"), ("teacher", "Teacher app"), ("copilot", "AI copilot"), ("cashier", "Cashier desk"), ("finance", "Owner finance")]
atlas += "<h2>Phone and tablet</h2><div class='grid3' style='break-inside:avoid'>" + "".join(f"<div><img src='{shots(n,'mobile')}' style='width:100%;height:112mm;object-fit:cover;object-position:top;border:.3mm solid #DCE4DF;border-radius:2mm;display:block'><p class='fig-cap'>{c}</p></div>" for n, c in _ph) + "</div>"
design_extra = f"<h1>Palette</h1><p>Generated from <code>design/tokens.json</code>.</p>{palette}<h1>Icon set</h1><p>{len(names)} custom icons on a 24 px grid.</p><div class='icons'>{icons}</div><h2>Contrast report</h2>" + fix_links(mdhtml(R/"docs/design/TOKENS_CONTRAST.md").replace("<h1", "<h3"))
# brand
bs = lambda n: svg(R/f"design/brand/svg/{n}.svg")
box = lambda bg, inner, border="border:.3mm solid #DCE4DF;": f"<div style='background:{bg};{border}border-radius:2mm;padding:6mm;text-align:center;break-inside:avoid'>{inner}</div>"
brand_extra = "<h1>Logo files</h1><div class='grid2'>" + box("#fff", f"<img src='{bs('campuscore-lockup-horizontal-light')}' style='width:100%'>") + box("#06201C", f"<img src='{bs('campuscore-lockup-horizontal-dark')}' style='width:100%'>", "") + "</div><div class='grid2' style='margin-top:4mm'>" + box("#fff", f"<img src='{bs('campuscore-lockup-stacked-light')}' style='height:30mm'>") + box("#06201C", f"<img src='{bs('campuscore-lockup-bilingual-dark')}' style='height:30mm'>", "") + "</div><p class='fig-cap'>Horizontal, stacked and bilingual lockups, light and dark.</p>" + f"<div style='break-inside:avoid'><img class='fig' src='{img(R/'design/brand/png/campuscore-social-card-1200x630.png')}'><p class='fig-cap'>Social card, 1200 by 630.</p></div>"
# dev
dev_docs = [D/"engineering/DEVELOPER_GUIDE.md", D/"engineering/DEFINITION_OF_DONE.md", D/"engineering/VERIFICATION.md", D/"adr/ADR_LOG.md", D/"engineering/STATUS.md", R/"CHANGELOG.md"]
# prompts
pr = (R/"prompts/INDEX.md").read_text(encoding="utf-8")
sample = (R/"prompts/02-console/CON-04.md").read_text(encoding="utf-8")
prompt_rules = (R/"prompts/00_OPERATING_RULES.md").read_text(encoding="utf-8")
hand = [l for l in pr.splitlines()]
# only hand-written phases in the PDF index; slices summarised
idx_lines = []; skip = False
for l in hand:
    if l.startswith("## Feature slices"): skip = True
    if not skip: idx_lines.append(l)
idx_md = "\n".join(idx_lines)
def build(name, title, sub, kind, body_html, toc=None):
    h = f"<!doctype html><html><head><meta charset='utf-8'><style>{CSS}</style></head><body>{sprite}{cover(title, sub, kind)}{toc or ''}{body_html}</body></html>"
    return h
jobs = {}
def mdsec(paths):
    parts = []
    for i, p in enumerate(paths): parts.append(sec(mdhtml(p), first=False))
    return "".join(parts)
jobs["CampusCore_v9_Product_and_Architecture_Specification"] = (docs["CampusCore_v9_Product_and_Architecture_Specification"][:3], mdsec(docs["CampusCore_v9_Product_and_Architecture_Specification"][3]), "Specification")
jobs["CampusCore_v9_Feature_Catalogue"] = (("Feature Catalogue", f"All {len(cat)} features, grouped by module, with release, offline tier and priority.", "Catalogue"), f"<div class='body'>{cat_intro}{cat_html}</div>", "Catalogue")
acc = mdhtml(R/"docs/spec/MODULE_ACCEPTANCE_PACKS.md"); tr = mdhtml(R/"docs/spec/FEATURE_SCREEN_TRACEABILITY.md")
ov = mdhtml(R/"docs/spec/FEATURE_ENHANCEMENT_OVERLAY.md")
jobs["CampusCore_v9_Acceptance_Packs_and_Traceability"] = (("Acceptance, Overlay and Traceability", "Universal controls, module enhancements, Given/When/Then scenarios and the feature-to-screen map.", "Quality"), f"<div class='body'>{fix_links(ov)}</div><div class='body'>{fix_links(acc)}</div><div class='body'>{fix_links(tr)}</div>", "Quality")
jobs["CampusCore_v9_Design_System_and_UX"] = (("Design System and UI/UX", "Tokens, components, behaviour and the responsive prototype screens.", "Design"), mdsec([D/"design/DESIGN_SYSTEM.md", D/"design/UI_UX_BLUEPRINT.md"]) + f"<div class='body'>{design_extra}{atlas}</div>", "Design")
jobs["CampusCore_v9_Brand_Guidelines"] = (("Brand Guidelines", "The mark, the lockups and how to use them.", "Brand"), mdsec([D/"design/BRAND_GUIDELINES.md"]) + f"<div class='body'>{brand_extra}</div>", "Brand")
import ast
def tool_ref():
    rows = ""
    for f in sorted((R/"tools").glob("*.py")):
        try: d = (ast.get_docstring(ast.parse(f.read_text())) or "").splitlines()[0]
        except Exception: d = ""
        rows += f"<tr><td><code>tools/{f.name}</code></td><td>{html.escape(d)}</td></tr>"
    return f"<div class='body'><h1>Tool reference</h1><p>Every generator and checker in <code>tools/</code>. Each is safe to re-run.</p><table><thead><tr><th style='width:55mm'>Script</th><th>Purpose</th></tr></thead><tbody>{rows}</tbody></table></div>"
jobs["CampusCore_v9_Developer_Guide_and_Verification"] = (("Developer Guide and Verification", "How to build, test and prove it. What is verified and what is not.", "Engineering"), mdsec(dev_docs) + tool_ref(), "Engineering")
jobs["CampusCore_v9_Prompt_Playbook"] = (("Prompt Playbook", "198 small build prompts: rules, order and one worked example.", "Prompts"), f"<div class='body'>{fix_links(conv(prompt_rules))}</div><div class='body'>{fix_links(conv(idx_md))}<h2>Feature slices</h2><p>The remaining {len(list((R/"prompts/10-feature-slices").glob("SLC-*.md")))} prompts (<code>SLC-001</code> to <code>SLC-{len(list((R/"prompts/10-feature-slices").glob("SLC-*.md"))):03d}</code>) are generated from the catalogue, five features each. See <code>prompts/INDEX.md</code>.</p></div><div class='body' style='font-size:9pt;line-height:1.42'><h1>Worked example</h1>{fix_links(conv(sample))}</div>", "Prompts")
RES = []
with sync_playwright() as p:
    b = p.chromium.launch()
    for name, (hdr, body, kind) in jobs.items():
        html_s = build(name, hdr[0], hdr[1], kind, body)
        pg = b.new_page(viewport={"width": 794, "height": 1123}); pg.set_content(html_s, wait_until="load"); pg.wait_for_timeout(400)
        # overflow check: any element wider than the page body
        bad = pg.evaluate("""()=>[...document.querySelectorAll('.body *')].filter(e=>{const r=e.getBoundingClientRect();return r.right>794-40*0.5+1&&r.width>0&&!e.closest('svg')}).slice(0,5).map(e=>e.tagName+':'+Math.round(e.getBoundingClientRect().right))""")
        pdf = OUT/f"{name}.pdf"
        pg.pdf(path=str(pdf), prefer_css_page_size=True, print_background=True, display_header_footer=True,
               header_template="<div></div>", footer_template=f"<div style=\"width:100%;font:7.5pt Inter,sans-serif;color:#667870;padding:0 20mm;display:flex;justify-content:space-between\"><span>CampusCore v{VER} · {hdr[0]}</span><span><span class='pageNumber'></span> / <span class='totalPages'></span></span></div>")
        RES.append((name, bad)); pg.close()
    b.close()
print("built", len(RES))
for n, bad in RES: print(n, "OVERFLOW:" + str(bad) if bad else "ok")
