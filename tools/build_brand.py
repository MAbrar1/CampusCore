#!/usr/bin/env python3
"""Generate the complete CampusCore v9 brand kit (SVG masters + PNG/ICO exports) into design/brand/."""
from pathlib import Path
import subprocess, sys, tempfile
from PIL import Image
sys.path.insert(0, str(Path(__file__).parent))
import brand_lib as b

OUT = Path(__file__).resolve().parents[1] / "design/brand"
(OUT / "svg").mkdir(parents=True, exist_ok=True); (OUT / "png").mkdir(exist_ok=True)
svgs = {
    "mark-tile": b.svg(128, 128, b.mark_tile("t"), title="CampusCore mark"),
    "mark-mono-black": b.mono("#000000"), "mark-mono-white": b.mono("#FFFFFF"), "mark-mono-emerald": b.mono(b.PAL["emerald"]),
    "app-icon": b.app_icon(), "favicon": b.favicon(),
    "lockup-horizontal-light": b.horizontal(False), "lockup-horizontal-dark": b.horizontal(True),
    "lockup-stacked-light": b.stacked(False), "lockup-stacked-dark": b.stacked(True),
    "wordmark-light": b.wordmark_only(False), "wordmark-dark": b.wordmark_only(True),
    "lockup-bilingual-light": b.bilingual(False), "lockup-bilingual-dark": b.bilingual(True),
}
for k, v in svgs.items():
    (OUT / "svg" / f"campuscore-{k}.svg").write_text(v, encoding="utf-8")


def html_page(svg_text, w, h, bg="transparent"):
    return f"<body style='margin:0;background:{bg}'><div style='width:{w}px;height:{h}px;display:flex;align-items:center;justify-content:center'>{svg_text.replace('width=', 'data-w=', 1).replace('<svg ', f'<svg style=\"width:100%;height:100%\" ', 1)}</div></body>"


from playwright.sync_api import sync_playwright
with sync_playwright() as p:
    br = p.chromium.launch(); tmp = Path(tempfile.mkdtemp())

    def png(svg_key, w, h, name, bg=None):
        pg = br.new_page(viewport={"width": w, "height": h}, device_scale_factor=1)
        f = tmp / "x.html"; f.write_text(html_page(svgs[svg_key], w, h, bg or "transparent"))
        pg.goto("file://" + str(f)); pg.screenshot(path=str(OUT / "png" / name), omit_background=bg is None); pg.close()

    for s in (16, 24, 32, 48, 64, 128, 180, 192, 256, 512, 1024):
        png("app-icon" if s >= 180 else "favicon", s, s, f"campuscore-icon-{s}.png")
    png("mark-tile", 1024, 1024, "campuscore-mark-1024.png")
    png("lockup-horizontal-light", 1600, 380, "campuscore-lockup-horizontal-light.png", "#FBF9F4")
    png("lockup-horizontal-dark", 1600, 380, "campuscore-lockup-horizontal-dark.png", "#06201C")
    png("lockup-stacked-light", 900, 900, "campuscore-lockup-stacked-light.png", "#FBF9F4")
    png("lockup-bilingual-dark", 1600, 560, "campuscore-lockup-bilingual-dark.png", "#06201C")
    # social card 1200x630
    soc = (f"<body style='margin:0;width:1200px;height:630px;background:linear-gradient(135deg,#0F8A70,#06201C);display:flex;flex-direction:column;"
           f"align-items:center;justify-content:center;gap:34px;font-family:Inter'><div style='width:760px'>{svgs['lockup-horizontal-dark']}</div>"
           f"<div style='color:#DDF5EC;font:500 30px Inter;letter-spacing:.2px'>The offline-first operating system for schools</div></body>")
    pg = br.new_page(viewport={"width": 1200, "height": 630}); f = tmp / "s.html"; f.write_text(soc)
    pg.goto("file://" + str(f)); pg.screenshot(path=str(OUT / "png" / "campuscore-social-card-1200x630.png")); pg.close(); br.close()

ico = [Image.open(OUT / "png" / f"campuscore-icon-{s}.png").convert("RGBA") for s in (16, 24, 32, 48, 64, 128, 256)] if False else None
base = Image.open(OUT / "png" / "campuscore-icon-256.png").convert("RGBA")
base.save(OUT / "campuscore.ico", sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
print("brand kit:", len(list((OUT / 'svg').glob('*.svg'))), "svg,", len(list((OUT / 'png').glob('*.png'))), "png")
