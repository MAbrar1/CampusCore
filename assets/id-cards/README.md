# ID card assets (generated)

Built by `python3 tools/build_id_assets.py`. Templates live in `packages/id_card_engine/templates/`.

- `print/printer-calibration-A4.pdf`: 100 mm scale ruler, CR80 outline and corner marks. Print at 100% and measure before any bulk run.
- `print/*-proof.pdf`: front and back proof with trim, 3 mm safe area and bleed.
- `print/student-classic-landscape-A4-sheet-demo.pdf`: A4 sheet laid out like the ID Studio batch imposition, with crop marks.
- `preflight/*.json`: output of the template preflight for each template.

Everything here is **DEMO ONLY**: sample names, a placeholder logo, and a striped box labelled "NOT A CREDENTIAL" in place of a code. Production cards use the credential service in `docs/architecture/ID_CREDENTIAL_PROFILE.md`. Validate scale on the actual printer and stock.
