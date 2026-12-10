# Developer guide

## Layout
`server/` Go (stdlib only so far). `database/` three migration sets with separate credentials. `apps/` and `packages/` Flutter and Node. `design/` tokens and prototype. `tools/` generators. `prompts/` build prompts.

## Daily commands
| Task | Command |
|---|---|
| Everything | `make verify` |
| Go tests with race detector | `cd server && go test ./... -race` |
| Database tests | `PGHOST=... PGUSER=... database/tests/run.sh` (needs PostgreSQL) |
| Regenerate tokens, icons, brand | `make design` |
| Validate and regenerate catalogue docs | `python3 tools/validate_catalogue.py && make catalogue` |
| Rebuild ID card print assets | `python3 tools/build_id_assets.py` |
| Regenerate prompts | `python3 tools/build_prompts.py` |
| Rebuild prototype and screenshots | `make prototype` |
| Rebuild PDFs | `make pdf` |

## Rules
- Change the source (tokens.json, catalogue CSV, prompt data), then regenerate. Never edit generated files.
- Every change meets `DEFINITION_OF_DONE.md`.
- Money: use `server/internal/money`; never float.
- Time: inject a clock; never call `time.Now()` in business logic.
- Logging: never log request bodies, queries, tokens or personal data.

## Windows (PowerShell)
```powershell
Set-Location C:\Projects\CampusCore_v9
code .                          # open the single root folder, not apps/ or server/
.\scripts\bootstrap.ps1        # reports missing toolchains; -StartInfrastructure starts PostgreSQL via Docker
.\scripts\verify.ps1           # catalogue, design gates, Go, ID engine; reports NOT VERIFIED for missing SDKs
```
Then, with the pinned Flutter SDK: `flutter pub get`, `flutter analyze`, `flutter test --concurrency=1`, `flutter build windows --release`. No release is production-ready until SQLCipher, Windows key storage, Android Keystore, iOS Keychain, cloud RLS, the Edge Node, installer signing, offline recovery and physical print calibration are tested on target hardware.

## First reading order
`AGENTS.md`, then `docs/spec/PRODUCT_SPEC.md`, `FEATURE_CATALOGUE.csv`, `FEATURE_ENHANCEMENT_OVERLAY.md`, `docs/design/UI_UX_BLUEPRINT.md` and `DESIGN_SYSTEM.md`, then `docs/architecture/*`, then `prompts/INDEX.md`. Open `design/prototype/index.html` for the visual reference.

## Toolchain
Intended targets are in `docs/spec/PRODUCT_SPEC.md` section 3.2 and must be re-verified before pinning. Node 22 or newer builds the ID engine. Do not silently install a different major version.

## Change policy
Never create a second feature registry, a duplicate offline-tier file or a module-wise feature copy. Change the source, regenerate derived files, and use catalogue IDs in commits, tests and acceptance reports.

## Local services
`infra/compose.yaml` starts PostgreSQL. Valkey is under the `optional-cache` profile. Copy `.env.example` to `.env`; secrets never go in git.

## Adding a feature
1. Find its row in the catalogue and its prompt in `prompts/FEATURE_TO_PROMPT.csv`.
2. Run that prompt. Add tests first for the module acceptance scenarios.
3. Update the row `status` only with evidence.
