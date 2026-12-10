# FND-06 · Windows packaging skeleton

**Phase:** Foundation · **Depends on:** FND-05 · **Features:** DW-01, SA-06

## Goal
Produce a signed-installer pipeline stub for the desktop app and the Edge Node.

## Read first
- `docs/spec/PRODUCT_SPEC.md`

## Files you may touch
- `infra/windows/**`

## Steps
1. Add MSIX or Inno Setup script with placeholders for the signing certificate.
2. Add Edge Node as a Windows service definition.
3. Document that certificates are an open qualification item.

## Acceptance
- [ ] Unsigned test installer builds
- [ ] No secret in the repo

## Tests to add
- Script lint only; certificate steps are ASSUMED

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
