#!/usr/bin/env python3
"""Generate the complete CampusCore v9 brand kit (SVG masters + PNG/ICO exports) into design/brand/."""
from pathlib import Path
import re
from PIL import Image
from playwright.sync_api import sync_playwright
import brand_lib as b

OUT = Path(__file__).resolve().parents[1] / "design/brand"
(OUT / "svg").mkdir(parents=True, exist_ok=True)
(OUT / "png").mkdir(exist_ok=True)

svgs = {
    "mark-tile": b.svg(128, 128, b.mark_tile("t"), title="CampusCore mark"),
    "mark-mono-black": b.mono("#000000"),
    "mark-mono-white": b.mono("#FFFFFF"),
    "mark-mono-emerald": b.mono(b.DEFAULT_PALETTE["emerald"]),
    "app-icon": b.app_icon(),
    "favicon": b.favicon(),
    "lockup-horizontal-light": b.horizontal(False),
    "lockup-horizontal-dark": b.horizontal(True),
    "lockup-stacked-light": b.stacked(False),
    "lockup-stacked-dark": b.stacked(True),
    "wordmark-light": b.wordmark_only(False),
    "wordmark-dark": b.wordmark_only(True),
    "lockup-bilingual-light": b.bilingual(False),
    "lockup-bilingual-dark": b.bilingual(True),
}
for k, v in svgs.items():
    (OUT / "svg" / f"campuscore-{k}.svg").write_text(v, encoding="utf-8")


def svg_body(svg_text):
    """Inner markup of an SVG root and its viewBox size."""
    start = svg_text.index(">") + 1
    end = svg_text.rindex("</svg>")
    width, height = map(float, re.search(r'viewBox="0 0 ([\d.]+) ([\d.]+)"', svg_text).groups())
    return svg_text[start:end], width, height


def html_page(svg_text, w, h, bg="transparent"):
    return (
        f"<body style='margin:0;background:{bg}'>"
        f"<div style='width:{w}px;height:{h}px;display:flex;align-items:center;justify-content:center'>"
        f"{svg_text.replace('width=', 'data-w=', 1).replace('<svg ', '<svg style=\"width:100%;height:100%\" ', 1)}"
        f"</div></body>"
    )


# Social card: pure vector SVG so the render does not depend on system fonts.
primitives = b.BrandPrimitives()
lockup_body, lockup_w, lockup_h = svg_body(svgs["lockup-horizontal-dark"])
lockup_scale = 760.0 / lockup_w
lockup_scaled_h = lockup_h * lockup_scale
caption = "The offline-first operating system for schools"
caption_path, caption_w = primitives.outline(
    caption,
    primitives.fonts.resolve_inter(primitives.fonts.inter_semi_bold),
    30.0,
    letter_spacing=0.2,
)
gap = 34.0
caption_h = 30.0
top = (630.0 - (lockup_scaled_h + gap + caption_h)) / 2.0
social_svg = (
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1200 630" width="1200" height="630">'
    '<defs><linearGradient id="scbg" x1="0" y1="0" x2="1" y2="1">'
    '<stop offset="0" stop-color="#0F8A70"/><stop offset="1" stop-color="#06201C"/>'
    "</linearGradient></defs>"
    '<rect width="1200" height="630" fill="url(#scbg)"/>'
    f'<g transform="translate({(1200.0 - 760.0) / 2.0:.2f} {top:.2f}) scale({lockup_scale:.5f})">{lockup_body}</g>'
    f'<g transform="translate({(1200.0 - caption_w) / 2.0:.2f} {top + lockup_scaled_h + gap + caption_h:.2f})">'
    f'<path d="{caption_path}" fill="#DDF5EC"/></g>'
    "</svg>"
)

with sync_playwright() as p:
    br = p.chromium.launch()

    def png(svg_key, w, h, name, bg=None):
        pg = br.new_page(viewport={"width": w, "height": h}, device_scale_factor=1)
        pg.set_content(html_page(svgs[svg_key], w, h, bg or "transparent"))
        pg.screenshot(path=str(OUT / "png" / name), omit_background=bg is None)
        pg.close()

    for s in (16, 24, 32, 48, 64, 128, 180, 192, 256, 512, 1024):
        png("app-icon" if s >= 180 else "favicon", s, s, f"campuscore-icon-{s}.png")
    png("mark-tile", 1024, 1024, "campuscore-mark-1024.png")
    png("lockup-horizontal-light", 1600, 380, "campuscore-lockup-horizontal-light.png", "#FBF9F4")
    png("lockup-horizontal-dark", 1600, 380, "campuscore-lockup-horizontal-dark.png", "#06201C")
    png("lockup-stacked-light", 900, 900, "campuscore-lockup-stacked-light.png", "#FBF9F4")
    png("lockup-bilingual-dark", 1600, 560, "campuscore-lockup-bilingual-dark.png", "#06201C")
    pg = br.new_page(viewport={"width": 1200, "height": 630}, device_scale_factor=1)
    pg.set_content(f"<body style='margin:0'>{social_svg}</body>")
    pg.screenshot(path=str(OUT / "png" / "campuscore-social-card-1200x630.png"))
    pg.close()
    br.close()

base = Image.open(OUT / "png" / "campuscore-icon-256.png").convert("RGBA")
base.save(OUT / "campuscore.ico", sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
print("brand kit:", len(list((OUT / "svg").glob("*.svg"))), "svg,", len(list((OUT / "png").glob("*.png"))), "png")
