"""Render an HTML/SVG file to PNG with Chromium. Usage: shot.py in out [w h scale]"""
import sys
from playwright.sync_api import sync_playwright
src, out = sys.argv[1], sys.argv[2]
w, h = int(sys.argv[3]) if len(sys.argv) > 3 else 1200, int(sys.argv[4]) if len(sys.argv) > 4 else 800
sc = float(sys.argv[5]) if len(sys.argv) > 5 else 2
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={"width": w, "height": h}, device_scale_factor=sc)
    pg.goto("file://" + src); pg.wait_for_timeout(300); pg.screenshot(path=out, full_page=True); b.close()
