"""Builds assets/id-cards: A4 printer calibration sheet, two-sided proofs per template, an A4 8-up demo sheet with crop marks, and preflight JSON. All card content is obvious DEMO sample data."""
import json, pathlib, subprocess, html
from playwright.sync_api import sync_playwright
R = pathlib.Path(__file__).resolve().parents[1]; T = R/"packages/id_card_engine/templates"; OUT = R/"assets/id-cards"
SAMPLE = {"tenant.identity.name": "SAMPLE SCHOOL", "subject.full_name": "Sample Student Name", "subject.admission_number": "ADM-000000", "subject.employee_number": "EMP-000000", "subject.class": "Class 0", "subject.section": "Sec A",
  "subject.role": "Sample Role", "subject.valid_until": "Valid to: DEMO", "subject.credential_reference": "Ref: DEMO-0000", "subject.verification_instructions": "DEMO ONLY. This card is not real and its code is not a credential.",
  "subject.issue_date": "Issued: DEMO", "subject.signature_label": "Authorised signature"}
def face(t, side, clip=True):
    c = t["card"]; w, h = c["widthMm"], c["heightMm"]; b = c["bleedMm"]
    parts = [f'<div class="face" style="width:{w+2*b}mm;height:{h+2*b}mm"><div class="trim" style="left:{b}mm;top:{b}mm;width:{w}mm;height:{h}mm"></div><div class="safe" style="left:{b+3}mm;top:{b+3}mm;width:{w-6}mm;height:{h-6}mm"></div>']
    for f in t["fields"]:
        if f["side"] != side: continue
        st = f"left:{b+f['xMm']}mm;top:{b+f['yMm']}mm;width:{f['widthMm']}mm;height:{f['heightMm']}mm;font-size:{f['fontSizePt']}pt;text-align:{f['alignment']}"
        k = f["key"]
        if k == "qr": parts.append(f'<div class="f qr" style="{st}"><span>DEMO<br>NOT A<br>CREDENTIAL</span></div>')
        elif k == "photo": parts.append(f'<div class="f photo" style="{st}"></div>')
        elif k == "school_logo": parts.append(f'<div class="f logo" style="{st}">LOGO</div>')
        else: parts.append(f'<div class="f txt {"bold" if k in ("school_name","full_name") else ""}" style="{st}">{html.escape(SAMPLE.get(f["binding"], f["binding"].replace("custom.","").title()))}</div>')
    return "".join(parts) + "</div>"
CSS = """@page{size:A4;margin:0}*{box-sizing:border-box}body{margin:0;font-family:Inter,sans-serif;color:#0D1F1B}
.page{width:210mm;height:297mm;position:relative;page-break-after:always;overflow:hidden}.page:last-child{page-break-after:auto}
.face{position:absolute;background:#fff;overflow:hidden}.trim{position:absolute;border:.2mm solid #0B6B58}.safe{position:absolute;border:.2mm dashed #D4A63A}
.f{position:absolute;display:flex;align-items:center;overflow:hidden;line-height:1.15}.txt{justify-content:inherit}.bold{font-weight:700}
.qr{background:repeating-linear-gradient(45deg,#E4EAE7 0 1.2mm,#fff 1.2mm 2.4mm);border:.3mm solid #0D1F1B;justify-content:center;text-align:center;font-weight:700;font-size:5pt}
.photo{background:linear-gradient(160deg,#B7E8D6,#82D4BA);border-radius:1mm}.logo{background:#0B6B58;color:#fff;justify-content:center;font-size:5pt;font-weight:700;border-radius:1.2mm}
.demo{position:absolute;left:0;right:0;text-align:center;font:700 7pt Inter;color:#B3261E;letter-spacing:.3mm}
.cal h1{font:700 14pt Inter;margin:0}.cal p{font-size:8.5pt;margin:1mm 0}"""
def page(inner): return f'<div class="page">{inner}</div>'
def render(name, body, pg):
    pg.set_content(f"<!doctype html><style>{CSS}</style>{body}"); pg.wait_for_timeout(150)
    pg.pdf(path=str(OUT/"print"/name), prefer_css_page_size=True, print_background=True)
def calibration():
    rul = "".join(f'<div style="position:absolute;left:{10+i}mm;top:60mm;width:0;height:{6 if i%10==0 else 3}mm;border-left:.2mm solid #000"></div>' + (f'<div style="position:absolute;left:{10+i-3}mm;top:67mm;width:6mm;text-align:center;font-size:6pt">{i}</div>' if i % 10 == 0 else "") for i in range(0, 101, 5))
    card = '<div style="position:absolute;left:10mm;top:100mm;width:85.6mm;height:53.98mm;border:.3mm solid #000"><div style="padding:2mm;font-size:7pt">CR80 outline 85.60 x 53.98 mm</div></div>'
    cross = "".join(f'<div style="position:absolute;left:{x}mm;top:{y}mm;width:10mm;height:10mm"><div style="position:absolute;left:5mm;top:0;height:10mm;border-left:.2mm solid #000"></div><div style="position:absolute;top:5mm;left:0;width:10mm;border-top:.2mm solid #000"></div></div>' for x, y in [(5, 5), (195, 5), (5, 282), (195, 282)])
    txt = '<div class="cal" style="position:absolute;left:10mm;top:15mm;width:190mm"><h1>CampusCore printer calibration sheet (A4)</h1><p>1. Print at 100% scale. Turn off "fit to page" and "shrink to fit".</p><p>2. Measure the ruler below with a steel rule. The 0 to 100 mark must measure 100.0 mm (tolerance 0.5 mm).</p><p>3. Measure the card outline: 85.6 x 53.98 mm. Record any offset between front and back on a duplex test.</p><p>4. Corner marks should sit 5 mm from each edge; note any drift for the printer profile.</p></div>'
    return page(txt + rul + card + cross)
def a4_sheet(t):
    c = t["card"]; b = c["bleedMm"]; cw, ch = c["widthMm"] + 2*b, c["heightMm"] + 2*b; m = 8
    cols = int((210 - 2*m) // cw); rows = int((297 - 2*m) // ch); x0 = (210 - cols*cw)/2; y0 = (297 - rows*ch)/2
    out = f'<div class="demo" style="top:3mm">DEMO ONLY: sample data, not credentials. Layout from imposition ({cols} x {rows}).</div>'
    marks = ""
    for r in range(rows):
        for q in range(cols):
            x, y = x0 + q*cw, y0 + r*ch; out += f'<div style="position:absolute;left:{x}mm;top:{y}mm">{face(t, "front")}</div>'
            for cx, cy in [(x+b, y+b), (x+cw-b, y+b), (x+b, y+ch-b), (x+cw-b, y+ch-b)]:
                sx = -1 if cx < x + cw/2 else 1; sy = -1 if cy < y + ch/2 else 1
                marks += f'<div style="position:absolute;left:{min(cx, cx+sx*2.5)}mm;top:{cy}mm;width:2.5mm;border-top:.15mm solid #000"></div><div style="position:absolute;left:{cx}mm;top:{min(cy, cy+sy*2.5)}mm;height:2.5mm;border-left:.15mm solid #000"></div>'
    return page(out + marks), cols * rows
if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True); (OUT/"print").mkdir(exist_ok=True); (OUT/"preflight").mkdir(exist_ok=True)
    with sync_playwright() as p:
        br = p.chromium.launch(); pg = br.new_page()
        render("printer-calibration-A4.pdf", calibration(), pg)
        for f in sorted(T.glob("*.json")):
            t = json.load(open(f)); n = f.stem
            proof = page(f'<div class="demo" style="top:10mm">DEMO PROOF · {n} · front</div><div style="position:absolute;left:20mm;top:20mm">{face(t,"front")}</div><div class="demo" style="top:120mm">back</div><div style="position:absolute;left:20mm;top:130mm">{face(t,"back")}</div><div class="demo" style="top:280mm">Green line: trim. Gold dashed line: 3 mm safe area. Bleed lies outside the green line.</div>')
            render(f"{n}-proof.pdf", proof, pg)
        sheet, cnt = a4_sheet(json.load(open(T/"student-classic-landscape.json"))); render("student-classic-landscape-A4-sheet-demo.pdf", sheet, pg)
        br.close()
    for f in sorted(T.glob("*.json")):
        r = subprocess.run(["node", "--input-type=module", "-e", f"import {{validateCardTemplate as v}} from '{R}/packages/id_card_engine/src/template-preflight.js'; import fs from 'fs'; console.log(JSON.stringify(v(JSON.parse(fs.readFileSync('{f}','utf8'))),null,2))"], capture_output=True, text=True)
        (OUT/"preflight"/f"{f.stem}-preflight.json").write_text(r.stdout)
    (OUT/"README.md").write_text("""# ID card assets (generated)

Built by `python3 tools/build_id_assets.py`. Templates live in `packages/id_card_engine/templates/`.

- `print/printer-calibration-A4.pdf`: 100 mm scale ruler, CR80 outline and corner marks. Print at 100% and measure before any bulk run.
- `print/*-proof.pdf`: front and back proof with trim, 3 mm safe area and bleed.
- `print/student-classic-landscape-A4-sheet-demo.pdf`: A4 sheet laid out like the ID Studio batch imposition, with crop marks.
- `preflight/*.json`: output of the template preflight for each template.

Everything here is **DEMO ONLY**: sample names, a placeholder logo, and a striped box labelled "NOT A CREDENTIAL" in place of a code. Production cards use the credential service in `docs/architecture/ID_CREDENTIAL_PROFILE.md`. Validate scale on the actual printer and stock.
""")
    print("ok")
