"""Builds web/marketing/index.html from tokens, brand lockups and the catalogue counts. No fake testimonials, prices or logos."""
import pathlib, csv
R = pathlib.Path(__file__).resolve().parents[1]
tok = (R/"design/tokens.css").read_text(); n = sum(1 for _ in csv.DictReader(open(R/"docs/spec/FEATURE_CATALOGUE.csv", encoding="utf-8")))
logo = (R/"design/brand/svg/campuscore-lockup-horizontal-light.svg").read_text()
logo_d = (R/"design/brand/svg/campuscore-lockup-horizontal-dark.svg").read_text().replace('id="','id="d').replace('url(#','url(#d')
sprite = (R/"design/icons/sprite.svg").read_text()
ic = lambda n: f'<svg width="24" height="24" aria-hidden="true"><use href="#i-{n}"/></svg>'
feat = [("cloud-off","Works without internet","Attendance, fee collection, gate and marks keep running when the connection drops, then sync safely."),
 ("coins","Money you can trust","Every rupee is an append-only ledger entry. Mistakes are reversed, never edited."),
 ("id-card","Smart ID cards","Design cards once, print any size. QR codes carry a sealed credential, not personal data."),
 ("globe","English and Urdu","True right-to-left layouts and Urdu typography, for staff and parents."),
 ("shield","Built for school data","Each school is isolated. Support access is time-limited and logged."),
 ("palette","Your school, your identity","Your name, logo and colours, checked for readability before they go live.")]
cards = "".join(f'<div class="c"><span class="i">{ic(i)}</span><h3>{t}</h3><p>{d}</p></div>' for i, t, d in feat)
page = f'''<!doctype html><html lang="en" data-theme="light"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>CampusCore: the school system that keeps working</title>
<meta name="description" content="Offline-first school management for Pakistan-first schools: fees, attendance, ID cards and parent apps in English and Urdu.">
<style>{tok}
*{{box-sizing:border-box}}body{{margin:0;font:400 16px/1.6 var(--cc-font);background:var(--cc-bg-canvas);color:var(--cc-text-primary)}}
a{{color:inherit}}.w{{max-width:1120px;margin:0 auto;padding:0 20px}}
header{{display:flex;align-items:center;justify-content:space-between;padding:16px 0}}header svg{{height:34px;width:auto}}
.btn{{display:inline-flex;align-items:center;min-height:48px;padding:0 22px;border-radius:12px;background:var(--cc-bg-brand);color:#fff;font-weight:600;text-decoration:none}}.btn.o{{background:none;color:var(--cc-text-brand);border:1.5px solid var(--cc-border-strong)}}
.hero{{padding:56px 0 48px;display:grid;grid-template-columns:1.1fr .9fr;gap:40px;align-items:center}}
h1{{font:700 clamp(34px,5vw,54px)/1.08 var(--cc-font-display);letter-spacing:-1.2px;margin:0 0 16px}}.lead{{font-size:19px;color:var(--cc-text-secondary);max-width:52ch}}
.cta{{display:flex;gap:12px;flex-wrap:wrap;margin-top:28px}}
.panel{{background:var(--cc-bg-inverse);border-radius:24px;padding:28px;color:#fff;box-shadow:var(--cc-elev-3)}}
.panel .row{{display:flex;justify-content:space-between;padding:12px 0;border-bottom:1px solid rgba(255,255,255,.12);font-size:15px}}.panel .row:last-child{{border:0}}.panel b{{color:var(--cc-gold-300)}}
.grid{{display:grid;grid-template-columns:repeat(3,1fr);gap:16px;padding:24px 0 8px}}
.c{{background:var(--cc-bg-surface);border:1px solid var(--cc-border-default);border-radius:16px;padding:22px}}.c h3{{margin:12px 0 6px;font:650 18px var(--cc-font-display)}}.c p{{margin:0;color:var(--cc-text-secondary);font-size:15px}}
.i{{width:44px;height:44px;border-radius:12px;background:var(--cc-bg-brand-subtle);color:var(--cc-text-brand);display:grid;place-items:center}}
h2{{font:700 30px/1.2 var(--cc-font-display);letter-spacing:-.5px;margin:48px 0 8px}}
.band{{background:var(--cc-bg-inverse);color:#fff;margin-top:56px;padding:48px 0}}.band p{{color:#C3E6DA;max-width:62ch}}
footer{{padding:28px 0;color:var(--cc-text-muted);font-size:14px}}
@media(max-width:860px){{.hero{{grid-template-columns:1fr;padding-top:24px}}.grid{{grid-template-columns:1fr}}}}
</style></head><body>{sprite}
<div class="w"><header>{logo}<a class="btn o" href="#contact">Request a pilot</a></header>
<section class="hero"><div><h1>The school system that keeps working.</h1><p class="lead">Fees, attendance, ID cards and parent communication in one offline-first platform, in English and Urdu.</p>
<div class="cta"><a class="btn" href="#contact">Request a pilot</a><a class="btn o" href="#features">See what it does</a></div></div>
<div class="panel" aria-label="Product facts"><div class="row"><span>Features planned</span><b>{n}</b></div><div class="row"><span>Works offline</span><b>Core daily work</b></div><div class="row"><span>Languages</span><b>English, اردو</b></div><div class="row"><span>Money model</span><b>Append-only ledger</b></div></div></section>
<h2 id="features">Made for how schools really run</h2><div class="grid">{cards}</div></div>
<section class="band" id="contact"><div class="w"><h2 style="margin-top:0">Start with a pilot</h2><p>CampusCore is in development. Tell us about your school and we will contact you about a pilot. We do not publish prices, customer names or testimonials until they exist.</p><a class="btn" style="background:var(--cc-gold-300);color:var(--cc-gold-900)" href="mailto:hello@example.invalid">Contact us</a></div></section>
<div class="w"><footer>© CampusCore. Sample page; replace the contact address before publishing.</footer></div></body></html>'''
(R/"web/marketing/index.html").write_text(page, encoding="utf-8"); print(len(page)//1024, "KB")
