"""Generates prompts/ from tools/prompt_data. One file per prompt, an index, and shared operating rules."""
import sys, pathlib, shutil, re
R = pathlib.Path(__file__).resolve().parents[1]; sys.path.insert(0, str(R/"tools"))
from prompt_data.p7_p9 import P
PH = {"F":("FND","00-foundation","Foundation"),"D":("DAT","01-data-and-tenancy","Data and tenancy"),"C":("CON","02-console","Super Admin Console"),
      "S":("SYN","03-sync","Sync and offline"),"M":("MON","04-money","Money"),"R":("DAY","05-school-day","School day"),
      "I":("IDC","06-id-and-credentials","ID and credentials"),"B":("BRD","07-branding","Branding"),"G":("FAM","08-feature-families","Feature families (R3 and later)"),"H":("HRD","09-hardening","Hardening and release")}
newid = lambda i: f"{PH[i[0]][0]}-{i.split('-')[1]}"
out = R/"prompts"
if out.exists(): shutil.rmtree(out)
out.mkdir()
(out/"00_OPERATING_RULES.md").write_text("""# Operating rules (read once, apply to every prompt)

These rules are short on purpose. Each prompt is a small, single-purpose phase. Do exactly that phase and nothing else.

1. **One prompt, one outcome.** Do not start work from another prompt, even if it looks easy. Note it in your report instead.
2. **Read before you write.** Open every file listed under *Read first*. If a listed file is missing, stop and report.
3. **Stay inside *Files you may touch*.** If the work needs another file, stop and report why. A shared file (tokens, schema, contracts) is changed only by the prompt that owns it.
4. **Catalogue is the registry.** Feature IDs come from `docs/spec/FEATURE_CATALOGUE.csv`. Never invent an ID. Never mark a feature done without evidence.
5. **Security defaults.** Server checks permission, tenant and branch on every command. Money is integer minor units. Money, attendance, marks, roles, consent and identity never use last-write-wins. No PII in logs.
6. **Tenant identity is data.** No school name, logo, colour or phone number in code, tests or fixtures except obviously fake sample data marked as such.
7. **Verify honestly.** Run the tests you wrote. Report each result as VERIFIED (ran and passed), STATIC (read only) or ASSUMED. If you could not run something, say so. Never claim a pass you did not see.
8. **Small diffs.** Prefer the smallest change that meets the acceptance list. No drive-by refactors.
9. **Report format.** End with: what changed (files), how you verified (labels), what you did not do, and any blocker.

## Size guard
A prompt should touch about 12 files or fewer. If yours needs more, stop and propose a split instead of continuing.

## Definition of done
`docs/engineering/DEFINITION_OF_DONE.md` applies to every feature prompt.
""", encoding="utf-8")
rows = []; byphase = {}
for (i, title, goal, deps, feats, read, files, steps, acc, tests) in P:
    nid = newid(i); ph = PH[i[0]]; d = ", ".join(newid(x) for x in deps.split(",") if x) or "none"
    f = ", ".join(feats) or "none (engineering)"
    body = f"""# {nid} · {title}

**Phase:** {ph[2]} · **Depends on:** {d} · **Features:** {f}

## Goal
{goal}

## Read first
{chr(10).join('- `'+x+'`' if '(' not in x else '- '+x for x in read)}

## Files you may touch
{chr(10).join('- `'+x+'`' if '(' not in x else '- '+x for x in files)}

## Steps
{chr(10).join(f'{n}. {s}' for n, s in enumerate(steps, 1))}

## Acceptance
{chr(10).join('- [ ] '+a for a in acc)}

## Tests to add
{chr(10).join('- '+t for t in tests)}

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
"""
    d_ = out/ph[1]; d_.mkdir(exist_ok=True); (d_/f"{nid}.md").write_text(body, encoding="utf-8")
    byphase.setdefault(i[0], []).append((nid, title, d, f, len(files)))

# ---- feature slices: every catalogue feature not named by a hand-written prompt gets a small, grounded prompt
import csv, collections, unicodedata
cat = list(csv.DictReader(open(R/"docs/spec/FEATURE_CATALOGUE.csv", encoding="utf-8")))
covered = {f for p_ in P for f in p_[4]}
slug = lambda s: re.sub(r"[^a-z0-9]+", "_", s.lower()).strip("_")
groups = collections.OrderedDict()
order_rel = {"R1":0,"R2":1,"R3":2,"R4":3,"R5":4}
for r in sorted((r for r in cat if r["id"] not in covered), key=lambda r: (order_rel[r["release"]], r["module"], r["id"])):
    groups.setdefault((r["release"], r["module"], r["module_name"]), []).append(r)
(out/"10-feature-slices").mkdir()
slices = []; n = 0
for (rel, mod, mname), rs in groups.items():
    for k in range(0, len(rs), 5):
        chunk = rs[k:k+5]; n += 1; sid = f"SLC-{n:03d}"
        t1 = any(c["offline_tier"] == "T1" for c in chunk)
        deps = "FND-04, DAT-05" + (", SYN-01" if t1 else "")
        tab = "\n".join(f"| {c['id']} | {c['name']} | {c['offline_tier']} | {c['priority']} | {c['description']} |" for c in chunk)
        enh = "\n".join(f"- **{c['id']}**: {c['enhancement']}" for c in chunk if c["enhancement"])
        d = f"""# {sid} · {mname}: {chunk[0]['id']} to {chunk[-1]['id']}

**Release:** {rel} · **Module:** {mod} · **Depends on:** {deps} · **Features:** {', '.join(c['id'] for c in chunk)}

## Goal
Deliver exactly these {len(chunk)} features end to end, at their catalogue offline tier.

| ID | Feature | Tier | Pri | What it is |
|---|---|---|---|---|
{tab}

## Required enhancements
{enh or '- none recorded'}

## Read first
- `docs/spec/FEATURE_CATALOGUE.csv` (rows above)
- `docs/spec/MODULE_ACCEPTANCE_PACKS.md` (module {mod})
- `docs/design/UI_UX_BLUEPRINT.md` (list, detail, form and wizard patterns)
- `docs/architecture/ROLES_AND_PERMISSIONS.md`
- `docs/spec/FEATURE_ENHANCEMENT_OVERLAY.md` (ten universal controls and the row for module {mod})

## Files you may touch
- `server/internal/{slug(mname)}/**`
- `apps/campuscore/lib/features/{slug(mname)}/**` (or `apps/super_admin/lib/features/{slug(mname)}/**` when the surface is the Console)
- `database/tenant/**` or `database/platform/**` (one new migration file only)

## Steps
1. Write the migration: tenant and branch keys, row-level security, indexes. No new infrastructure.
2. Server: commands with permission, tenant, branch and entitlement checks; audit events for state changes.
3. Client: screens from the UI blueprint patterns with loading, empty, error, offline, denied and conflict states; English and Urdu strings.
4. Offline: T1 features work offline and replay idempotently; sensitive classes use append-only or review conflict handling.
5. Record which overlay controls apply to each feature; mark any that do not with a reason.
6. Update the `status` of these rows only if evidence exists.

## Acceptance
- [ ] Each feature meets `docs/engineering/DEFINITION_OF_DONE.md`
- [ ] The module {mod} acceptance scenarios that apply to these features pass
- [ ] Permission denial is tested for at least one role per feature

## Tests to add
- One test per applicable module scenario; RLS and permission tests; an offline replay test for each T1 feature.

## Stop and report if
- A listed file is missing, a feature overlaps another prompt's feature, or you need more than about 12 files.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
"""
        (out/"10-feature-slices"/f"{sid}.md").write_text(d, encoding="utf-8")
        slices.append((sid, f"{mname}: {chunk[0]['id']} to {chunk[-1]['id']}", deps, ", ".join(c['id'] for c in chunk), rel))
PH["X"] = ("SLC", "10-feature-slices", "Feature slices (every remaining catalogue feature)")
byphase["X"] = [(a, b, c, d_, 0) for a, b, c, d_, _ in slices]
print(len(slices), "slices; features covered:", len(covered) + sum(len(s[3].split(", ")) for s in slices), "of", len(cat))
idx = ["# Prompt index\n", f"{len(P)+len(slices)} prompts in {len(byphase)} phases ({len(P)} hand-written, {len(slices)} generated feature slices). Run in order within a phase; honour *Depends on*. Start with `00_OPERATING_RULES.md`.\n",
       "**How to use:** paste one prompt (and `00_OPERATING_RULES.md`) into your coding assistant. Review the diff and the verification labels. Only then start the next.\n"]
for k, ph in PH.items():
    idx += [f"## {ph[2]}", "", "| Prompt | Title | Depends on | Features |", "|---|---|---|---|"]
    idx += [f"| [{n}]({ph[1]}/{n}.md) | {t} | {d} | {f} |" for n, t, d, f, _ in byphase[k]] + [""]
(out/"INDEX.md").write_text("\n".join(idx), encoding="utf-8")
(out/"README.md").write_text("""# Prompt library

Atomic build prompts for CampusCore. Each prompt is one small phase with its own goal, inputs, file list, steps, acceptance checks and stop conditions. Large phases distract coding assistants, so none of these asks for more than one outcome.

- `INDEX.md`: every prompt, its dependencies and feature IDs.
- `00_OPERATING_RULES.md`: shared rules, applied to every prompt.
- Phase folders `00-` to `09-`: the prompts.

Order: Foundation, Data and tenancy, Console, Sync, Money, School day, ID, Branding, then feature families, then Hardening. Release R1 (the spine) is complete when Foundation, Data, Console, Sync and the credential prompts pass. Feature families are independent of each other once their dependencies pass.

Prompt files are generated from `tools/prompt_data/` by `tools/build_prompts.py`. Edit the data, not the output.
""", encoding="utf-8")
# dependency order sanity
ids = {newid(p[0]): [newid(x) for x in p[3].split(",") if x] for p in P}
# Generated feature slices are part of the run order too. Each depends on
# FND-04, DAT-05 and, for a T1 slice, SYN-01; append them after their deps.
for s in slices:
    ids[s[0]] = [newid(x.strip()) for x in s[2].split(",") if x.strip() and x.strip() != "none"]
seen = set(); order = []
def visit(n, st=()):
    if n in st: raise SystemExit("cycle " + n)
    if n in seen: return
    for d in ids[n]: visit(d, st+(n,))
    seen.add(n); order.append(n)
for n in ids: visit(n)
(out/"RUN_ORDER.txt").write_text("\n".join(order)+"\n")
print("order ok", order[:5])
