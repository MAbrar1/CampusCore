"""Renders prototype screens to PNG at desktop, tablet and phone widths and reports horizontal overflow. Usage: shots_proto.py screen1,screen2 [desktop,tablet,mobile]"""
import sys, pathlib
from playwright.sync_api import sync_playwright
R = pathlib.Path(__file__).resolve().parents[1]; src = "file://"+str(R/"design/prototype/index.html")
screens = sys.argv[1].split(",") ; sizes = {"desktop":(1440,900),"tablet":(820,1000),"mobile":(390,844)}
sel = sys.argv[2].split(",") if len(sys.argv)>2 else list(sizes)
with sync_playwright() as p:
    b = p.chromium.launch()
    for sz in sel:
        w,h = sizes[sz]; pg = b.new_page(viewport={"width":w,"height":h}, device_scale_factor=1.5 if sz=="desktop" else 2)
        for s in screens:
            pg.goto(src+"#"+s); pg.reload(); pg.wait_for_timeout(150)
            ov = pg.evaluate("document.documentElement.scrollWidth>innerWidth+1")
            pg.screenshot(path=str(R/f"design/prototype/shots/{s}-{sz}.png"), full_page=True)
            if ov: print("HORIZONTAL OVERFLOW", s, sz)
    b.close()
