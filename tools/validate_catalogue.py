"""Validates docs/spec/FEATURE_CATALOGUE.csv: unique IDs, allowed values, module consistency, required text. Exit 1 on any error."""
import csv, sys, pathlib, collections
R = pathlib.Path(__file__).resolve().parents[1]
rows = list(csv.DictReader(open(R/"docs/spec/FEATURE_CATALOGUE.csv", encoding="utf-8")))
ok = {"release": {"R1","R2","R3","R4","R5"}, "phase": {"Launch","Next","Growth","Future"}, "offline_tier": {"T1","T2","T3"}, "priority": {"P0","P1","P2","P3"}, "status": {"todo","in_progress","done"}}
err = []; ids = collections.Counter(r["id"] for r in rows)
err += [f"duplicate id {i}" for i, c in ids.items() if c > 1]
mods = {}
for r in rows:
    for k, v in ok.items():
        if r[k] not in v: err.append(f"{r['id']}: bad {k} '{r[k]}'")
    for k in ("name", "description", "acceptance", "persona", "surface"):
        if not r[k].strip(): err.append(f"{r['id']}: empty {k}")
    if mods.setdefault(r["module"], r["module_name"]) != r["module_name"]: err.append(f"{r['id']}: module name differs")
    if not r["id"].startswith(r["module"] + "-"): err.append(f"{r['id']}: id does not match module {r['module']}")
    if r["priority"] == "P0" and r["day_one"] != "yes": err.append(f"{r['id']}: P0 must be day_one=yes")
print(f"{len(rows)} features, {len(mods)} modules,", "OK" if not err else f"{len(err)} errors")
for e in err[:30]: print(" ", e)
sys.exit(1 if err else 0)
