# Store listing readiness pack (AP-08)

This folder keeps the store listing inputs ready for review. It is a readiness
pack, not a store submission. Nothing here uploads to Apple or Google.

## Files

- `store_listing.json` — English and Urdu title, short description and full description, plus the white-label note.
- `privacy_data_map.json` — data-map categories with Apple and Google privacy-label inputs.
- `shot_list.json` and `screenshot_shot_list.md` — checked screenshot and preview-video shot list with a synthetic-only demo dataset.
- `release_notes_template.md` — bilingual parent-friendly release-note template.
- `review_checklist.md` — Apple App Store and Google Play review checklist.
- `validate_store_listing.py` — checks text limits, language parity, privacy-label inputs, synthetic shot-list coverage, template placeholders and checklist coverage.

## Commands

```bash
python3 infra/release/store_listing/validate_store_listing.py infra/release/store_listing
python3 infra/release/store_listing/validate_store_listing.py --privacy-summary infra/release/store_listing
python3 -m unittest discover -s infra/release/tests -v
```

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
- A per-tenant listing needs owner approval and its own review notes.

## Still open for AP-08

- Real screenshots and a preview video captured from a signed mobile/desktop build, checked against `screenshot_shot_list.md`.
- Store console entry, privacy-policy URL, support URL and submission.
- Real Apple and Google review results.
- A store-ready mobile build, because Android and iOS runners are not present.

`AP-08` stays `todo` in the catalogue until these items are complete.
