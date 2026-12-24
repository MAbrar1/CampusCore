"""Page checks: blank or near-empty pages, big bottom gaps, text clipped at the edges. Exit 1 on failure."""
import subprocess, pathlib, sys, tempfile
from PIL import Image
import numpy as np
R = pathlib.Path(__file__).resolve().parents[1]; bad = 0
for pdf in sorted((R/"docs/pdf").glob("*.pdf")):
    n = int(next(l.split()[-1] for l in subprocess.run(["pdfinfo", str(pdf)], capture_output=True, text=True).stdout.splitlines() if l.startswith("Pages")))
    tmp = pathlib.Path(tempfile.mkdtemp()); subprocess.run(["pdftoppm", "-r", "40", "-png", str(pdf), str(tmp/"p")], check=True)
    issues = []; fills = []
    for i, f in enumerate(sorted(tmp.glob("p-*.png")), 1):
        a = np.asarray(Image.open(f).convert("L")).astype(int); h, w = a.shape
        txt = subprocess.run(["pdftotext", "-f", str(i), "-l", str(i), str(pdf), "-"], capture_output=True, text=True).stdout
        body = a[int(h*0.05):int(h*0.90)]  # exclude footer band
        rows = np.where((body < 235).sum(axis=1) > 1)[0]
        fill = (rows.max()/body.shape[0]) if len(rows) else 0; fills.append(fill)
        dark = (a < 60).mean() > .5  # cover
        if not dark and len(txt.strip()) < 40 and fill < .05: issues.append(f"p{i} blank")
        if not dark and i != n and fill < .55: issues.append(f"p{i} near-empty (fill {fill:.0%})")
        if i == n and not dark and fill < .12: issues.append(f"last page p{i} nearly empty ({fill:.0%})")
        edge = (a[:, :int(w*0.035)] < 200).sum() + (a[:, int(w*0.965):] < 200).sum()
        if not dark and edge > 12 and i != 1: issues.append(f"p{i} ink at page edge ({edge})")
    print(f"{pdf.name}: {n} pages;", "OK" if not issues else issues); bad += bool(issues)
sys.exit(1 if bad else 0)
