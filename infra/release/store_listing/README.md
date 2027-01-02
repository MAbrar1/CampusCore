# Store listing readiness pack (AP-08)

This folder keeps the store listing inputs ready for review. It is a readiness
pack, not a store submission. Nothing here uploads to Apple or Google.

## Files

- `store_listing.json` — English and Urdu title, short description and full description, plus the white-label note.
- `version_history.json` — newest-first release history with semantic versions, dates, `planned` or `released` status and short English/Urdu parent-friendly summaries.
- `build_tenant_listing.py` — builds one approved tenant's white-label EN/UR listing from the active `TenantBrandVersion` brand record and an owner approval record; validates tenant ID match, approval, review-note and approver length limits, brand assets (including an https logo URL with a host and no credentials), title limits and placeholders.
- `privacy_data_map.json` — data-map categories with Apple and Google privacy-label inputs.
- `shot_list.json` and `screenshot_shot_list.md` — checked screenshot and preview-video shot list with a synthetic-only demo dataset.
- `release_notes_template.md` — bilingual parent-friendly release-note template.
- `review_checklist.md` — Apple App Store and Google Play review checklist.
- `validate_store_listing.py` — checks text limits, language parity, version history, privacy-label inputs, synthetic shot-list coverage, template placeholders and checklist coverage.

## Commands

```bash
python3 infra/release/store_listing/validate_store_listing.py infra/release/store_listing
python3 infra/release/store_listing/validate_store_listing.py --privacy-summary infra/release/store_listing
python3 -m unittest discover -s infra/release/tests -v
```

Build a per-tenant white-label listing (review input only; no store upload):

```bash
python3 infra/release/store_listing/build_tenant_listing.py \
  --brand path/to/active-brand.json \
  --approval path/to/owner-approval.json \
  --output dist/store-listing-tenant.json
```

The brand JSON uses the active `TenantBrandVersion` fields (`version`,
`tenantId`, `nameLatin`, `nameUrdu`, `logoUrl`, `primaryColor`, `active`).
The approval JSON has `schemaVersion: 1`, the same `tenantId`,
`ownerApproved: true`, `approvedBy`, an ISO-8601 `approvedAt` time with timezone
and non-empty `reviewNotes` for that tenant. The builder fails with exit 1 for
invalid inputs and exit 2 for unreadable or unwritable files. Output uses the
school name as the EN/UR title, prefixes the base description with an official
school-app line, carries the brand logo and primary colour, and enforces the
base title/short/full limits.

`--privacy-summary` prints the Apple and Google label inputs derived from the
collected categories in `privacy_data_map.json`. Review those inputs with the
school privacy owner before entering them in a store console.

## Rules

- Write listing text and release notes for parents and school staff, in simple
  language.
- Never put real student or guardian data in listing text, screenshots, preview
  video or review notes.
- Keep English and Urdu text aligned when either one changes.
- Use only the `demo-school-v1` synthetic dataset in screenshots and preview-video frames. Never add real school, student, guardian or payment data.
- Tick a shot-list item only after a person checks the real capture from the reviewed build.
- Confirm privacy-label inputs against the data map after every new data feature.
- Keep `version_history.json` newest first. Use a semantic version, a valid `YYYY-MM-DD` date, `planned` or `released` status, and English and Urdu summaries with no placeholders. Change a planned entry to released after the real store release.
- A per-tenant listing needs owner approval and its own review notes; `build_tenant_listing.py` refuses a missing or mismatched approval record.

## Still open for AP-08

- Real screenshots and a preview video captured from a signed mobile/desktop build, checked against `screenshot_shot_list.md`.
- Store console entry, privacy-policy URL, support URL and submission.
- Real Apple and Google review results.
- A store-ready mobile build, because Android and iOS runners are not present.

`AP-08` stays `todo` in the catalogue until these items are complete.
