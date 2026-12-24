#!/usr/bin/env python3
"""Builds assets/id-cards: A4 printer calibration sheet, two-sided proofs per template,
an A4 8-up demo sheet with crop marks, and preflight JSON.
All card content is obvious DEMO sample data.
"""

from __future__ import annotations

import html
import json
import math
import pathlib
import subprocess
import sys
from typing import Any

from playwright.sync_api import sync_playwright

REPO_ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[1]
TEMPLATES_DIR: pathlib.Path = REPO_ROOT / "packages/id_card_engine/templates"
PREFLIGHT_SCRIPT: pathlib.Path = (
    REPO_ROOT / "packages/id_card_engine/src/template-preflight.js"
)
OUT_DIR: pathlib.Path = REPO_ROOT / "assets/id-cards"

SAMPLE_BINDINGS: dict[str, str] = {
    "tenant.identity.name": "SAMPLE SCHOOL",
    "subject.full_name": "Sample Student Name",
    "subject.admission_number": "ADM-000000",
    "subject.employee_number": "EMP-000000",
    "subject.class": "Class 0",
    "subject.section": "Sec A",
    "subject.role": "Sample Role",
    "subject.valid_until": "Valid to: DEMO",
    "subject.credential_reference": "Ref: DEMO-0000",
    "subject.verification_instructions": (
        "DEMO ONLY. This card is not real and its code is not a credential."
    ),
    "subject.issue_date": "Issued: DEMO",
    "subject.signature_label": "Authorised signature",
}

CSS = """@page {
  size: A4;
  margin: 0;
}
* {
  box-sizing: border-box;
}
body {
  margin: 0;
  font-family: Inter, system-ui, -apple-system, sans-serif;
  color: #0D1F1B;
}
.page {
  width: 210mm;
  height: 297mm;
  position: relative;
  page-break-after: always;
  overflow: hidden;
}
.page:last-child {
  page-break-after: auto;
}
.face {
  position: absolute;
  background: #FFFFFF;
  overflow: hidden;
}
.trim {
  position: absolute;
  border: 0.2mm solid #0B6B58;
  pointer-events: none;
}
.safe {
  position: absolute;
  border: 0.2mm dashed #D4A63A;
  pointer-events: none;
}
.f {
  position: absolute;
  display: flex;
  align-items: center;
  overflow: hidden;
  line-height: 1.15;
}
.txt {
  justify-content: inherit;
}
.bold {
  font-weight: 700;
}
.qr {
  background: repeating-linear-gradient(
    45deg,
    #E4EAE7 0 1.2mm,
    #FFFFFF 1.2mm 2.4mm
  );
  border: 0.3mm solid #0D1F1B;
  justify-content: center;
  text-align: center;
  font-weight: 700;
  font-size: 5pt;
}
.photo {
  background: linear-gradient(160deg, #B7E8D6, #82D4BA);
  border-radius: 1mm;
}
.logo {
  background: #0B6B58;
  color: #FFFFFF;
  justify-content: center;
  font-size: 5pt;
  font-weight: 700;
  border-radius: 1.2mm;
}
.demo {
  position: absolute;
  left: 0;
  right: 0;
  text-align: center;
  font: 700 7pt/1.2 Inter, system-ui, sans-serif;
  color: #B3261E;
  letter-spacing: 0.3mm;
}
.cal h1 {
  font: 700 14pt/1.25 Inter, system-ui, sans-serif;
  margin: 0 0 2mm 0;
}
.cal p {
  font-size: 8.5pt;
  line-height: 1.4;
  margin: 1.5mm 0;
}"""


def _fmt_mm(value: float) -> str:
    return f"{round(value * 100) / 100:g}mm"


def _resolve_binding_text(binding: Any) -> str:
    if not isinstance(binding, str) or not binding.strip():
        return "DEMO"
    key = binding.strip()
    if key in SAMPLE_BINDINGS:
        return SAMPLE_BINDINGS[key]
    if key.startswith("custom."):
        suffix = key.removeprefix("custom.").replace("_", " ").strip()
        return suffix.title() if suffix else "Custom Field"
    tail = key.split(".")[-1].replace("_", " ").strip()
    return tail.title() if tail else "DEMO"


def render_face(template: dict[str, Any], side: str) -> str:
    card = template["card"]
    width_mm = float(card["widthMm"])
    height_mm = float(card["heightMm"])
    bleed_mm = float(card.get("bleedMm", template.get("page", {}).get("bleedMm", 3)))
    safe_mm = float(
        template.get("page", {}).get("safeMarginMm", card.get("safeMarginMm", 3))
    )

    bleed_w = width_mm + 2 * bleed_mm
    bleed_h = height_mm + 2 * bleed_mm

    parts: list[str] = [
        f'<div class="face" style="width:{_fmt_mm(bleed_w)};height:{_fmt_mm(bleed_h)}">',
        (
            f'<div class="trim" style="left:{_fmt_mm(bleed_mm)};top:{_fmt_mm(bleed_mm)};'
            f'width:{_fmt_mm(width_mm)};height:{_fmt_mm(height_mm)}"></div>'
        ),
        (
            f'<div class="safe" style="left:{_fmt_mm(bleed_mm + safe_mm)};'
            f'top:{_fmt_mm(bleed_mm + safe_mm)};'
            f'width:{_fmt_mm(max(0.0, width_mm - 2 * safe_mm))};'
            f'height:{_fmt_mm(max(0.0, height_mm - 2 * safe_mm))}"></div>'
        ),
    ]

    for field in template.get("fields", []):
        if field.get("side") != side:
            continue

        left_mm = bleed_mm + float(field["xMm"])
        top_mm = bleed_mm + float(field["yMm"])
        fw_mm = float(field["widthMm"])
        fh_mm = float(field["heightMm"])
        font_pt = float(field.get("fontSizePt", 7))
        align = html.escape(str(field.get("alignment", "left")), quote=True)
        key = str(field.get("key", ""))

        style = (
            f"left:{_fmt_mm(left_mm)};top:{_fmt_mm(top_mm)};"
            f"width:{_fmt_mm(fw_mm)};height:{_fmt_mm(fh_mm)};"
            f"font-size:{font_pt:g}pt;text-align:{align}"
        )

        if key == "qr":
            parts.append(
                f'<div class="f qr" style="{style}"><span>DEMO<br>NOT A<br>CREDENTIAL</span></div>'
            )
        elif key == "photo":
            parts.append(f'<div class="f photo" style="{style}"></div>')
        elif key == "school_logo":
            parts.append(f'<div class="f logo" style="{style}">LOGO</div>')
        else:
            bold_cls = " bold" if key in ("school_name", "full_name") else ""
            label_text = html.escape(_resolve_binding_text(field.get("binding")))
            parts.append(
                f'<div class="f txt{bold_cls}" style="{style}">{label_text}</div>'
            )

    parts.append("</div>")
    return "".join(parts)


def wrap_page(inner_html: str) -> str:
    return f'<div class="page">{inner_html}</div>'


def render_pdf(output_pdf: pathlib.Path, body_html: str, page_obj: Any) -> None:
    document_html = f"<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><style>{CSS}</style></head><body>{body_html}</body></html>"
    page_obj.set_content(document_html)
    page_obj.wait_for_timeout(150)
    page_obj.pdf(
        path=str(output_pdf),
        prefer_css_page_size=True,
        print_background=True,
    )


def build_calibration_page() -> str:
    ruler_parts: list[str] = []
    for tick_mm in range(0, 101, 5):
        is_major = tick_mm % 10 == 0
        tick_h = 6 if is_major else 3
        x_pos = 10 + tick_mm
        ruler_parts.append(
            f'<div style="position:absolute;left:{x_pos}mm;top:60mm;width:0;'
            f'height:{tick_h}mm;border-left:0.2mm solid #000000"></div>'
        )
        if is_major:
            ruler_parts.append(
                f'<div style="position:absolute;left:{x_pos - 3}mm;top:67mm;'
                f'width:6mm;text-align:center;font-size:6pt">{tick_mm}</div>'
            )

    card_box = (
        '<div style="position:absolute;left:10mm;top:100mm;width:85.6mm;height:53.98mm;'
        'border:0.3mm solid #000000">'
        '<div style="padding:2mm;font-size:7pt">CR80 outline 85.60 x 53.98 mm</div>'
        "</div>"
    )

    crosshairs = "".join(
        (
            f'<div style="position:absolute;left:{cx}mm;top:{cy}mm;width:10mm;height:10mm">'
            '<div style="position:absolute;left:5mm;top:0;height:10mm;border-left:0.2mm solid #000000"></div>'
            '<div style="position:absolute;top:5mm;left:0;width:10mm;border-top:0.2mm solid #000000"></div>'
            "</div>"
        )
        for cx, cy in ((5, 5), (195, 5), (5, 282), (195, 282))
    )

    instructions = (
        '<div class="cal" style="position:absolute;left:10mm;top:15mm;width:190mm">'
        "<h1>CampusCore printer calibration sheet (A4)</h1>"
        '<p>1. Print at 100% scale. Turn off "fit to page" and "shrink to fit".</p>'
        "<p>2. Measure the ruler below with a steel rule. The 0 to 100 mark must measure 100.0 mm (tolerance 0.5 mm).</p>"
        "<p>3. Measure the card outline: 85.6 x 53.98 mm. Record any offset between front and back on a duplex test.</p>"
        "<p>4. Corner marks should sit 5 mm from each edge; note any drift for the printer profile.</p>"
        "</div>"
    )

    return wrap_page(instructions + "".join(ruler_parts) + card_box + crosshairs)


def build_a4_sheet_page(
    template: dict[str, Any],
    *,
    margin_mm: float = 8.0,
    gutter_mm: float = 0.0,
) -> tuple[str, int]:
    paper_w_mm = 210.0
    paper_h_mm = 297.0
    card = template["card"]
    bleed_mm = float(card.get("bleedMm", template.get("page", {}).get("bleedMm", 3)))
    bleed_w = float(card["widthMm"]) + 2 * bleed_mm
    bleed_h = float(card["heightMm"]) + 2 * bleed_mm
    step_x = bleed_w + gutter_mm
    step_y = bleed_h + gutter_mm

    usable_w = paper_w_mm - 2 * margin_mm
    usable_h = paper_h_mm - 2 * margin_mm
    cols = math.floor((usable_w + gutter_mm) / step_x)
    rows = math.floor((usable_h + gutter_mm) / step_y)
    if cols < 1 or rows < 1:
        raise ValueError("Card bleed box does not fit on A4 sheet with configured margins")

    grid_w = cols * bleed_w + (cols - 1) * gutter_mm
    grid_h = rows * bleed_h + (rows - 1) * gutter_mm
    origin_x = (paper_w_mm - grid_w) / 2.0
    origin_y = (paper_h_mm - grid_h) / 2.0

    header = (
        f'<div class="demo" style="top:3mm">'
        f"DEMO ONLY: sample data, not credentials. Layout from imposition ({cols} x {rows})."
        f"</div>"
    )

    cards_html: list[str] = [header]
    marks_html: list[str] = []
    front_markup = render_face(template, "front")

    for row in range(rows):
        for col in range(cols):
            x = origin_x + col * step_x
            y = origin_y + row * step_y
            cards_html.append(
                f'<div style="position:absolute;left:{_fmt_mm(x)};top:{_fmt_mm(y)}">{front_markup}</div>'
            )
            trim_corners = (
                (x + bleed_mm, y + bleed_mm),
                (x + bleed_w - bleed_mm, y + bleed_mm),
                (x + bleed_mm, y + bleed_h - bleed_mm),
                (x + bleed_w - bleed_mm, y + bleed_h - bleed_mm),
            )
            center_x = x + bleed_w / 2.0
            center_y = y + bleed_h / 2.0
            for cx, cy in trim_corners:
                sx = -1.0 if cx < center_x else 1.0
                sy = -1.0 if cy < center_y else 1.0
                hx = min(cx, cx + sx * 2.5)
                vy = min(cy, cy + sy * 2.5)
                marks_html.append(
                    f'<div style="position:absolute;left:{_fmt_mm(hx)};top:{_fmt_mm(cy)};'
                    f'width:2.5mm;border-top:0.15mm solid #000000"></div>'
                )
                marks_html.append(
                    f'<div style="position:absolute;left:{_fmt_mm(cx)};top:{_fmt_mm(vy)};'
                    f'height:2.5mm;border-left:0.15mm solid #000000"></div>'
                )

    return wrap_page("".join(cards_html) + "".join(marks_html)), cols * rows


def run_template_preflight(template_path: pathlib.Path) -> str:
    node_snippet = (
        "import fs from 'node:fs';\n"
        "import { validateCardTemplate } from process.argv[1];\n"
        "const raw = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));\n"
        "console.log(JSON.stringify(validateCardTemplate(raw), null, 2));\n"
    )
    proc = subprocess.run(
        [
            "node",
            "--input-type=module",
            "-e",
            node_snippet,
            str(PREFLIGHT_SCRIPT),
            str(template_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"Preflight failed for {template_path.name} (exit {proc.returncode}): {proc.stderr.strip()}"
        )
    return proc.stdout.strip() + "\n"


def _load_json(path: pathlib.Path) -> dict[str, Any]:
    with path.open("r", encoding="utf-8") as handle:
        data = json.load(handle)
    if not isinstance(data, dict):
        raise ValueError(f"Expected JSON object in {path}")
    return data


def main() -> int:
    print_dir = OUT_DIR / "print"
    preflight_dir = OUT_DIR / "preflight"
    print_dir.mkdir(parents=True, exist_ok=True)
    preflight_dir.mkdir(parents=True, exist_ok=True)

    template_files = sorted(TEMPLATES_DIR.glob("*.json"))
    if not template_files:
        raise FileNotFoundError(f"No template JSON files found in {TEMPLATES_DIR}")

    templates: dict[str, dict[str, Any]] = {
        path.stem: _load_json(path) for path in template_files
    }

    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            page = browser.new_page()
            render_pdf(
                print_dir / "printer-calibration-A4.pdf",
                build_calibration_page(),
                page,
            )

            for stem, tpl in templates.items():
                proof_body = wrap_page(
                    f'<div class="demo" style="top:10mm">DEMO PROOF · {html.escape(stem)} · front</div>'
                    f'<div style="position:absolute;left:20mm;top:20mm">{render_face(tpl, "front")}</div>'
                    '<div class="demo" style="top:120mm">back</div>'
                    f'<div style="position:absolute;left:20mm;top:130mm">{render_face(tpl, "back")}</div>'
                    '<div class="demo" style="top:280mm">Green line: trim. Gold dashed line: 3 mm safe area. Bleed lies outside the green line.</div>'
                )
                render_pdf(print_dir / f"{stem}-proof.pdf", proof_body, page)

            sheet_template = templates.get("student-classic-landscape") or next(
                iter(templates.values())
            )
            sheet_html, _ = build_a4_sheet_page(sheet_template)
            render_pdf(
                print_dir / "student-classic-landscape-A4-sheet-demo.pdf",
                sheet_html,
                page,
            )
        finally:
            browser.close()

    for path in template_files:
        preflight_json = run_template_preflight(path)
        (preflight_dir / f"{path.stem}-preflight.json").write_text(
            preflight_json,
            encoding="utf-8",
        )

    readme_content = """# ID card assets (generated)

Built by `python3 tools/build_id_assets.py`. Templates live in `packages/id_card_engine/templates/`.

- `print/printer-calibration-A4.pdf`: 100 mm scale ruler, CR80 outline and corner marks. Print at 100% and measure before any bulk run.
- `print/*-proof.pdf`: front and back proof with trim, 3 mm safe area and bleed.
- `print/student-classic-landscape-A4-sheet-demo.pdf`: A4 sheet laid out like the ID Studio batch imposition, with crop marks.
- `preflight/*.json`: output of the template preflight for each template.

Everything here is **DEMO ONLY**: sample names, a placeholder logo, and a striped box labelled "NOT A CREDENTIAL" in place of a code. Production cards use the credential service in `docs/architecture/ID_CREDENTIAL_PROFILE.md`. Validate scale on the actual printer and stock.
"""
    (OUT_DIR / "README.md").write_text(readme_content, encoding="utf-8")
    print("ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
