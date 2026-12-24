"""Generates MODULE_CATALOGUE.md, MODULE_ACCEPTANCE_PACKS.md, FEATURE_SCREEN_TRACEABILITY.{csv,md} from the catalogue + packs."""
import csv, pathlib, collections, sys
R = pathlib.Path(__file__).resolve().parents[1]; sys.path.insert(0, str(R/"tools"))
from acceptance_packs import PACKS
rows = list(csv.DictReader(open(R/"docs/spec/FEATURE_CATALOGUE.csv", encoding="utf-8")))
mods = collections.OrderedDict()
for r in rows: mods.setdefault((r["module"], r["module_name"]), []).append(r)
# module -> (prototype screen, kind). 'mocked' = a high-fidelity screen shows the module; 'pattern' = built from a documented pattern.
SCREEN = {"B":("students","mocked"),"C":("fees","mocked"),"D":("attendance","mocked"),"H":("parent","mocked"),"I":("teacher","mocked"),"IC":("idstudio","mocked"),
 "T":("branding","mocked"),"SA":("console","mocked"),"TR":("tenant","mocked"),"MB":("tenant","mocked"),"CU":("console","mocked"),"W":("sync","mocked"),"OF":("sync","mocked"),
 "DW":("dashboard","mocked"),"P":("dashboard","mocked"),"S":("reports","mocked"),"AA":("branding","mocked"),"V":("parent","pattern"),
 "R":("copilot","mocked"),"CD":("cashier","mocked"),"PF":("finance","mocked"),"AP":("release","mocked"),"AB":("security","mocked"),"Z":("setup","mocked")}
def scr(m): return SCREEN.get(m, ("modules","pattern"))
tm = lambda k, f: sum(1 for r in rows if r[k]==f)
out = ["# Module catalogue\n", f"Generated from `FEATURE_CATALOGUE.csv` by `tools/build_catalogue_docs.py`. Do not edit by hand.\n",
 f"**{len(rows)} features · {len(mods)} modules.** Release R1 {tm('release','R1')} · R2 {tm('release','R2')} · R3 {tm('release','R3')} · R4 {tm('release','R4')} · R5 {tm('release','R5')}. Offline T1 {tm('offline_tier','T1')} · T2 {tm('offline_tier','T2')} · T3 {tm('offline_tier','T3')}. Day-one (P0) {tm('priority','P0')}.\n",
 "| Module | Name | Features | P0 | R1 | R2 | R3 | R4 | R5 | T1 | T2 | T3 |\n|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|"]
for (c, n), fs in mods.items():
    k = lambda a, v: sum(1 for f in fs if f[a]==v)
    out.append(f"| {c} | {n} | {len(fs)} | {k('priority','P0')} | "+" | ".join(str(k('release',x)) for x in ["R1","R2","R3","R4","R5"])+" | "+" | ".join(str(k('offline_tier',x)) for x in ["T1","T2","T3"])+" |")
out += ["", "## Features by module", ""]
for (c, n), fs in mods.items():
    out += [f"### {c} · {n} ({len(fs)})", "", "| ID | Feature | Rel | Tier | Pri | Persona |", "|---|---|---|---|---|---|"]
    out += [f"| {f['id']} | {f['name']} | {f['release']} | {f['offline_tier']} | {f['priority']} | {f['persona']} |" for f in fs] + [""]
(R/"docs/spec/MODULE_CATALOGUE.md").write_text("\n".join(out), encoding="utf-8")
ap = ["# Module acceptance packs\n", "Each module has concrete Given/When/Then scenarios. They apply to every feature in the module, on top of the universal definition of done in `docs/engineering/DEFINITION_OF_DONE.md`. Feature-specific cases are added in the feature's own prompt.\n"]
for (c, n), fs in mods.items():
    ap += [f"## {c} · {n}", ""] + [f"{i}. {t}" for i, t in enumerate(PACKS.get(c, []), 1)] + [""]
(R/"docs/spec/MODULE_ACCEPTANCE_PACKS.md").write_text("\n".join(ap), encoding="utf-8")
with open(R/"docs/spec/FEATURE_SCREEN_TRACEABILITY.csv", "w", newline="", encoding="utf-8") as fh:
    w = csv.writer(fh, lineterminator="\n"); w.writerow(["feature_id","module","name","release","prototype_screen","coverage_kind","surface"])
    for r in rows: s, k = scr(r["module"]); w.writerow([r["id"], r["module"], r["name"], r["release"], s, k, r["surface"]])
cnt = collections.Counter(scr(r["module"])[1] for r in rows)
tr = ["# Feature to screen traceability\n", f"`mocked`: the module is represented by a high-fidelity prototype screen (the screen draws its main flows, not every feature in the module) ({cnt['mocked']} features). `pattern`: no dedicated mockup yet; the feature is built from the list/detail/form/wizard patterns in the UI blueprint and shown in the Modules explorer ({cnt['pattern']} features). Row-level data: `FEATURE_SCREEN_TRACEABILITY.csv`.\n",
 "| Module | Prototype screen | Kind | Features |", "|---|---|---|--:|"]
for (c, n), fs in mods.items(): s, k = scr(c); tr.append(f"| {c} · {n} | `#{s}` | {k} | {len(fs)} |")
(R/"docs/spec/FEATURE_SCREEN_TRACEABILITY.md").write_text("\n".join(tr)+"\n", encoding="utf-8")
print(dict(cnt), sum(len(PACKS.get(c,[])) for c,_ in mods), "pack scenarios; modules without pack:", [c for c,_ in mods if c not in PACKS])
